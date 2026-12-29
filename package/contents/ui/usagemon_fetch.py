#!/usr/bin/env python3
"""Fetch subscription usage for one service and print it as normalized JSON.

Usage:  usagemon_fetch.py <claude|codex|cline|antigravity|opencode> [options]

Every service is reduced to the same shape, so the widget has one code path:

    {
      "service": "claude",
      "ok": true,
      "error": "",            # human-readable, only when ok is false
      "rateLimited": false,   # the usage endpoint itself said "slow down"
      "retryAfter": 0,        # seconds, from a Retry-After header if any
      "source": "api",        # "api" or "cli"
      "items": [
        {
          "id": "claude",     # matches an id in the widget's item catalog
          "model": "Opus 5.5",
          "plan": "",         # subscription plan, when the service reports one
          "limits": [
            {"label": "Session", "kind": "session", "percent": 2,
             "resetsAt": 1765033199000, "resetsText": "", "severity": "normal",
             "windowMs": 18000000}
          ]
        }
      ]
    }

kind is "session" (5-hour window), "week", "month" or "other". resetsAt is epoch ms
(0 = unknown); resetsText is only set when no timestamp is known (CLI source).
windowMs is how long the limit's window lasts (0 = unknown).

Privacy: access tokens are read from each tool's own local login and sent
only to that tool's own usage endpoint (api.anthropic.com, api.cline.bot,
opencode.ai, chatgpt.com). They stay inside this process: never on a command line, never
printed, never written to disk. The script always prints exactly one JSON
object and exits 0, so the widget never waits on a hung or failed fetch.
"""
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime

HOME = os.path.expanduser("~")
USER_AGENT = "usagemon/1.1"
HTTP_TIMEOUT = 15
CACHE_DIR = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.join(HOME, ".cache"), "usagemon")


class FetchError(Exception):
    def __init__(self, message, rate_limited=False, retry_after=0, fallback_ok=True):
        super().__init__(message)
        self.rate_limited = rate_limited
        self.retry_after = retry_after
        # False when trying another source cannot help, so don't fall back.
        # (A 429 from the OAuth endpoint does NOT count: `claude -p /usage`
        # keeps working while the endpoint is rate limited.)
        self.fallback_ok = fallback_ok


# --------------------------------------------------------------------------
# helpers

def iso_to_ms(value):
    """ISO-8601 -> epoch ms; 0 for missing/invalid/epoch-zero placeholders."""
    if not value or not isinstance(value, str):
        return 0
    try:
        dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return 0
    ms = int(dt.timestamp() * 1000)
    # agy reports 1970-01-01 for windows that have never been used.
    return ms if ms > 86400000 else 0


def num(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) else 0


def pct(value):
    try:
        return max(0, int(round(float(value))))
    except (TypeError, ValueError):
        return None


SESSION_MS = 5 * 3600 * 1000
WEEK_MS = 7 * 24 * 3600 * 1000


def limit(label, kind, percent, resets_at=0, severity="", resets_text="", window_ms=0):
    # Months vary in length, so they stay 0 unless the service says.
    window_ms = window_ms or {"session": SESSION_MS, "week": WEEK_MS}.get(kind, 0)
    return {"label": label, "kind": kind, "percent": percent,
            "resetsAt": resets_at, "resetsText": resets_text, "severity": severity,
            "windowMs": window_ms}


def http_json(url, headers, method="GET", data=None):
    """Request url and decode JSON. Raises FetchError with a short, token-free message."""
    req = urllib.request.Request(url, data=data, method=method,
                                 headers=dict(headers, **{"User-Agent": USER_AGENT,
                                                          "Accept": "application/json"}))
    try:
        with urllib.request.urlopen(req, timeout=HTTP_TIMEOUT) as resp:
            body = resp.read()
    except urllib.error.HTTPError as e:
        retry_after = 0
        try:
            retry_after = int(e.headers.get("Retry-After") or 0)
        except (TypeError, ValueError):
            pass
        detail = ""
        try:
            err = json.loads(e.read() or b"{}")
            err = err.get("error", err) if isinstance(err, dict) else err
            if isinstance(err, dict):
                raw = err.get("message") or err.get("detail") or err.get("type") or ""
                if isinstance(raw, dict):
                    raw = raw.get("message") or raw.get("code") or ""
                detail = raw if isinstance(raw, str) else ""
            elif isinstance(err, str):
                detail = err
        except Exception:
            pass
        if e.code == 429:
            raise FetchError("Usage endpoint is rate limited; retrying later",
                             rate_limited=True, retry_after=retry_after)
        if e.code in (401, 403):
            raise FetchError("Not authorized (%d)%s" % (e.code, ": " + detail if detail else ""))
        raise FetchError("HTTP %d%s" % (e.code, ": " + detail if detail else ""))
    except (urllib.error.URLError, TimeoutError, ConnectionError, OSError) as e:
        reason = getattr(e, "reason", e)
        raise FetchError("Network error: %s" % reason)
    try:
        return json.loads(body)
    except ValueError:
        raise FetchError("Invalid JSON from usage endpoint")


def find_binary(name, extra=()):
    found = shutil.which(name)
    if found:
        return found
    for cand in (os.path.join(HOME, ".local/bin", name),) + tuple(extra):
        if os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    return None


def read_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except Exception:
        return None


def pretty_model(raw):
    if not raw or not isinstance(raw, str):
        return ""
    m = re.search(r"claude-(opus|sonnet|haiku|fable)-?(\d+)?-?(\d+)?", raw, re.I)
    if m:
        ver = ".".join(x for x in (m.group(2), m.group(3)) if x)
        name = m.group(1).capitalize()
        return name + (" " + ver if ver else "")
    if raw == "default":
        return "Default"
    name = raw.rsplit("/", 1)[-1]
    # OpenAI ids: "gpt-5.5-codex" -> "GPT-5.5-Codex", "o4-mini" -> "o4-mini".
    if re.match(r"^gpt-", name, re.I):
        return "-".join(p.upper() if p.lower() == "gpt" else p[:1].upper() + p[1:] for p in name.split("-"))
    if re.match(r"^o\d", name):  # OpenAI o-series stay lowercase
        return name
    return name[:1].upper() + name[1:]


def codex_model(home):
    """The model set in Codex's config.toml (top-level `model = "..."`)."""
    path = os.path.join(home, "config.toml")
    try:
        import tomllib
        with open(path, "rb") as f:
            model = tomllib.load(f).get("model")
    except ImportError:  # Python < 3.11: read just that one key
        try:
            with open(path) as f:
                m = re.search(r'^\s*model\s*=\s*"([^"]+)"', f.read().split("\n[", 1)[0], re.M)
            model = m.group(1) if m else None
        except OSError:
            model = None
    except Exception:
        model = None
    return pretty_model(model) if isinstance(model, str) else ""


# --------------------------------------------------------------------------
# Claude Code

CLAUDE_LIMIT_LINE = re.compile(
    r"^Current\s+(.+?):\s*(\d+)%\s*used(?:\s*[·;-]\s*resets\s+(.+?))?\s*$")


MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]


def cli_reset_to_ms(text):
    """'Dec 6, 3:59pm (Europe/Berlin)' -> epoch ms (0 if it can't be parsed)."""
    m = re.match(r"^([A-Za-z]{3})[a-z]*\s+(\d{1,2}),?\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*(?:\((.+)\))?",
                 text or "", re.I)
    if not m or m.group(1).lower() not in MONTHS:
        return 0
    try:
        from zoneinfo import ZoneInfo
        tz = ZoneInfo(m.group(6)) if m.group(6) else None
    except Exception:
        tz = None
    hour = int(m.group(3)) % 12 + (12 if m.group(5).lower() == "pm" else 0)
    now = datetime.now(tz) if tz else datetime.now()
    try:
        dt = now.replace(month=MONTHS.index(m.group(1).lower()) + 1, day=int(m.group(2)),
                         hour=hour, minute=int(m.group(4) or 0), second=0, microsecond=0)
    except ValueError:
        return 0
    if (dt - now).days < -1:  # e.g. "Jan 2" seen on Dec 30: next year
        dt = dt.replace(year=dt.year + 1)
    return int(dt.timestamp() * 1000)


def claude_model():
    cfg = read_json(os.path.join(HOME, ".claude/settings.json"))
    return pretty_model(cfg.get("model") or "") if isinstance(cfg, dict) else ""


# The OAuth usage endpoint is rate limited hard (and Claude Code itself calls
# it too), so every widget instance shares one cache + backoff state file:
# a fresh answer is reused for API_MIN_INTERVAL, and after a 429 the API is
# left alone for 5, 10, 20... (max 60) minutes while the CLI fills in.
API_MIN_INTERVAL = 55 * 1000
API_BACKOFF_BASE = 5 * 60 * 1000
API_BACKOFF_MAX = 60 * 60 * 1000


def load_state(name):
    st = read_json(os.path.join(CACHE_DIR, name))
    return st if isinstance(st, dict) else {}


def save_state(name, state):
    try:
        os.makedirs(CACHE_DIR, mode=0o700, exist_ok=True)
        tmp = os.path.join(CACHE_DIR, "%s.%d.tmp" % (name, os.getpid()))
        with open(tmp, "w") as f:
            json.dump(state, f)
        os.replace(tmp, os.path.join(CACHE_DIR, name))
    except OSError:
        pass


def claude_api():
    now = time.time() * 1000
    state = load_state("claude-api.json")
    if state.get("limits") and now - num(state.get("okAt")) < API_MIN_INTERVAL:
        return state["limits"]
    blocked = num(state.get("blockedUntil"))
    if now < blocked:
        raise FetchError("Usage endpoint is rate limited; retrying later", rate_limited=True,
                         retry_after=int((blocked - now) / 1000) + 1)
    try:
        limits = claude_api_request()
    except FetchError as e:
        if e.rate_limited:
            fails = int(num(state.get("failures"))) + 1
            wait = max(e.retry_after * 1000, min(API_BACKOFF_MAX, API_BACKOFF_BASE * 2 ** (fails - 1)))
            state.update(failures=fails, blockedUntil=now + wait)
            save_state("claude-api.json", state)
        raise
    save_state("claude-api.json", {"okAt": now, "limits": limits, "failures": 0, "blockedUntil": 0})
    return limits


def claude_api_request():
    cred_path = os.environ.get("CLAUDE_CREDENTIALS") or os.path.join(HOME, ".claude/.credentials.json")
    cred = read_json(cred_path)
    if not isinstance(cred, dict):
        raise FetchError("No Claude Code login found (~/.claude/.credentials.json)")
    oauth = cred.get("claudeAiOauth") or {}
    token = oauth.get("accessToken")
    if not token:
        raise FetchError("No Claude Code OAuth token found; log in with claude")
    expires = num(oauth.get("expiresAt"))
    if expires and expires <= time.time() * 1000:
        # The claude CLI refreshes the token the next time it runs.
        raise FetchError("Claude Code OAuth token expired")
    data = http_json("https://api.anthropic.com/api/oauth/usage",
                     {"Authorization": "Bearer " + token,
                      "anthropic-beta": "oauth-2025-04-20"})
    if isinstance(data, dict) and data.get("error"):
        err = data["error"]
        msg = str(err.get("message") or "") if isinstance(err, dict) else str(err)
        typ = str(err.get("type") or "") if isinstance(err, dict) else ""
        if "rate" in typ or "rate limit" in msg.lower():
            raise FetchError("Usage endpoint is rate limited; retrying later", rate_limited=True)
        raise FetchError(msg or "Claude usage API error")

    limits = []
    for l in (data.get("limits") or []) if isinstance(data, dict) else []:
        if not isinstance(l, dict):
            continue
        p = pct(l.get("percent"))
        if p is None:
            continue
        sev = l.get("severity") if isinstance(l.get("severity"), str) else ""
        at = iso_to_ms(l.get("resets_at"))
        kind = l.get("kind")
        if kind == "session":
            limits.append(limit("Session", "session", p, at, sev))
        elif kind == "weekly_all":
            limits.append(limit("Week", "week", p, at, sev))
        else:
            scope = l.get("scope") or {}
            model = (scope.get("model") or {}) if isinstance(scope, dict) else {}
            name = model.get("display_name") if isinstance(model, dict) else None
            limits.append(limit("Week (%s)" % (name or kind or "scoped"), "other", p, at, sev,
                                window_ms=WEEK_MS))
    if not limits and isinstance(data, dict):
        # Older/alternative shape: top-level windows with "utilization".
        for key, label, kind in (("five_hour", "Session", "session"), ("seven_day", "Week", "week"),
                                 ("seven_day_opus", "Week (Opus)", "other"),
                                 ("seven_day_sonnet", "Week (Sonnet)", "other")):
            w = data.get(key)
            p = pct(w.get("utilization")) if isinstance(w, dict) else None
            if p is not None:
                limits.append(limit(label, kind, p, iso_to_ms(w.get("resets_at")),
                                    window_ms=SESSION_MS if key == "five_hour" else WEEK_MS))
    if not limits:
        raise FetchError("No usable limits in Claude usage API response")
    return limits


def claude_cli(command):
    # Every `claude -p` run is saved as a session of its working directory's
    # project. Run it from a folder of our own and remove the sessions it
    # leaves there, so they never show up in the user's `claude --resume`.
    workdir = os.path.join(CACHE_DIR, "claude-cli")
    try:
        os.makedirs(workdir, mode=0o700, exist_ok=True)
    except OSError:
        workdir = HOME
    projdir = os.path.join(HOME, ".claude/projects", re.sub(r"[^A-Za-z0-9]", "-", workdir))
    before = set(os.listdir(projdir)) if os.path.isdir(projdir) else set()

    # The command is passed as $1, never spliced into the script, so a path
    # with spaces works and nothing in it is run as shell code.
    script = 'export PATH="$HOME/.local/bin:$PATH"; exec "$1" -p /usage'
    try:
        proc = subprocess.run(["bash", "-lc", script, "usagemon", os.path.expanduser(command)],
                              capture_output=True, text=True,
                              timeout=90, stdin=subprocess.DEVNULL, cwd=workdir)
    except subprocess.TimeoutExpired:
        raise FetchError("claude -p /usage timed out")
    finally:
        if workdir != HOME and os.path.isdir(projdir):
            for name in set(os.listdir(projdir)) - before:
                if name.endswith(".jsonl"):
                    try:
                        os.remove(os.path.join(projdir, name))
                    except OSError:
                        pass
    limits = []
    for line in proc.stdout.splitlines():
        m = CLAUDE_LIMIT_LINE.match(line.strip())
        if not m:
            continue
        label, p, resets = m.group(1).strip(), int(m.group(2)), (m.group(3) or "").strip()
        at = cli_reset_to_ms(resets)
        text = "" if at else resets
        if label == "session":
            limits.append(limit("Session", "session", p, at, resets_text=text))
        elif label in ("week (all models)", "week"):
            limits.append(limit("Week", "week", p, at, resets_text=text))
        else:
            limits.append(limit(label[:1].upper() + label[1:], "other", p, at, resets_text=text,
                                window_ms=WEEK_MS if label.startswith("week") else 0))
    if not limits:
        out = (proc.stdout.strip() or proc.stderr.strip()).splitlines()
        if re.search(r"rate.?limit|too many requests", proc.stdout + proc.stderr, re.I):
            raise FetchError("Usage endpoint is rate limited; retrying later", rate_limited=True)
        raise FetchError(out[0][:200] if out else "claude exited with code %d" % proc.returncode)
    return limits


def fetch_claude(args):
    mode = args.get("mode", "auto")
    command = args.get("claude-cmd") or "claude"
    source = "api"
    if mode == "cli":
        limits, source = claude_cli(command), "cli"
    else:
        try:
            limits = claude_api()
        except FetchError as e:
            if mode != "auto" or not e.fallback_ok:
                raise
            try:
                limits, source = claude_cli(command), "cli"
            except FetchError as cli_err:
                if cli_err.rate_limited:
                    raise
                # Keep the API's rate-limit state so the widget still backs off.
                raise FetchError("%s; CLI fallback: %s" % (e, cli_err),
                                 rate_limited=e.rate_limited, retry_after=e.retry_after)
    return source, [{"id": "claude", "model": claude_model(), "limits": limits}]


# --------------------------------------------------------------------------
# Cline

def fetch_cline(args):
    path = os.environ.get("CLINE_PROVIDERS") or os.path.join(HOME, ".cline/data/settings/providers.json")
    cfg = read_json(path)
    if not isinstance(cfg, dict):
        raise FetchError("No Cline account found in ~/.cline; log in with cline first")
    provs = cfg.get("providers") or {}
    if not isinstance(provs, dict) or not provs:
        raise FetchError("No Cline providers configured; log in with cline first")
    # Only Cline's own account providers ("cline", "cline-pass", ...) hold a
    # token meant for api.cline.bot. Other providers can hold OAuth tokens
    # of other companies, which must never be sent there.
    names = [n for n in provs if str(n).lower().startswith("cline")]
    last = cfg.get("lastUsedProvider")
    if last in names:
        names.remove(last)
        names.insert(0, last)

    now = time.time() * 1000
    token, model = None, ""
    for name in names:
        settings = (provs.get(name) or {}).get("settings") or {}
        auth = settings.get("auth") or {} if isinstance(settings, dict) else {}
        tok = auth.get("accessToken") if isinstance(auth, dict) else None
        exp = num(auth.get("expiresAt")) if isinstance(auth, dict) else 0
        if isinstance(tok, str) and tok and not (exp and exp <= now):
            token, model = tok, pretty_model(settings.get("model") or "")
            break
    if not token:
        raise FetchError("No valid Cline account token found; log in again with cline")

    data = http_json("https://api.cline.bot/api/v1/users/me/plan/usage-limits",
                     {"Authorization": "Bearer " + token})
    if isinstance(data, dict) and data.get("error"):
        err = data["error"]
        raise FetchError(err if isinstance(err, str)
                         else str(err.get("message") or "Cline API error") if isinstance(err, dict)
                         else "Cline API error")
    if isinstance(data, dict) and data.get("success") is False:
        raise FetchError("Cline API reported failure")
    payload = data.get("data", data) if isinstance(data, dict) else {}
    limits = []
    for l in (payload.get("limits") or []) if isinstance(payload, dict) else []:
        if not isinstance(l, dict):
            continue
        p = pct(l.get("percentUsed", l.get("percent")))
        if p is None:
            continue
        at = iso_to_ms(l.get("resetsAt"))
        t = str(l.get("type") or l.get("kind") or "")
        if t in ("five_hour", "session"):
            limits.append(limit("Session", "session", p, at))
        elif t in ("weekly", "weekly_all", "week"):
            limits.append(limit("Week", "week", p, at))
        elif t in ("monthly", "month"):
            limits.append(limit("Month", "month", p, at))
        else:
            limits.append(limit(t.replace("_", " ").capitalize() or "Limit", "other", p, at))
    if not limits:
        raise FetchError("No usable limits in Cline usage API response")
    return "api", [{"id": "cline", "model": model, "limits": limits}]


# --------------------------------------------------------------------------
# Antigravity (agy)

AGY_GROUP_IDS = {"gemini": "antigravity:gemini", "3p": "antigravity:3p"}


def agy_group_key(group, buckets):
    for b in buckets:
        bid = str(b.get("id") or b.get("bucketId") or "")
        m = re.match(r"^(.+?)-(weekly|5h)$", bid)
        if m:
            return m.group(1)
    name = str(group.get("name") or group.get("displayName") or "")
    if "gemini" in name.lower():
        return "gemini"
    if "claude" in name.lower() or "gpt" in name.lower():
        return "3p"
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") or "group"


def fetch_antigravity(args):
    binary = os.environ.get("ANTIGRAVITY_CLI_PATH") or find_binary("agy", ("/usr/local/bin/agy",))
    if not binary:
        raise FetchError("agy CLI not found; install Antigravity's agy CLI")
    try:
        proc = subprocess.run([binary, "usage", "--json"], capture_output=True, text=True,
                              timeout=60, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        raise FetchError("agy usage timed out")
    try:
        data = json.loads(proc.stdout)
    except ValueError:
        msg = (proc.stderr.strip() or proc.stdout.strip()).splitlines()
        # agy releases from before the `usage` subcommand reject it as an argument.
        if msg and "unexpected argument" in msg[0] and "usage" in msg[0]:
            raise FetchError("agy is too old for usage reporting; update the Antigravity CLI (agy)")
        raise FetchError("agy usage failed: %s" % (msg[0][:200] if msg else "exit %d" % proc.returncode))
    if not isinstance(data, dict):
        raise FetchError("Unexpected agy usage output")
    if data.get("status") not in (None, "SUCCESS"):
        raise FetchError("agy usage failed: %s" % (data.get("response") or data.get("status")))
    groups = (((data.get("command") or {}).get("data") or {}).get("groups")) or []

    items = []
    for g in groups:
        if not isinstance(g, dict):
            continue
        buckets = [b for b in (g.get("buckets") or []) if isinstance(b, dict)]
        key = agy_group_key(g, buckets)
        limits = []
        for b in buckets:
            frac = b.get("remaining_fraction", b.get("remainingFraction"))
            if not isinstance(frac, (int, float)):
                continue
            window = str(b.get("window") or "")
            p = max(0, min(100, int(round((1 - frac) * 100))))
            at = iso_to_ms(b.get("reset_time") or b.get("resetTime"))
            if window == "5h":
                limits.append(limit("Session", "session", p, at))
            elif window == "weekly":
                limits.append(limit("Week", "week", p, at))
            else:
                limits.append(limit(b.get("name") or window or "Limit", "other", p, at))
        if limits:
            # The group itself is the "model" here; the widget names it.
            items.append({"id": AGY_GROUP_IDS.get(key, "antigravity:" + key),
                          "model": "", "limits": limits})
    if not items:
        raise FetchError("No quota groups in agy usage output")
    return "cli", items


# --------------------------------------------------------------------------
# OpenCode (OpenCode Go subscription)

def opencode_key():
    key = os.environ.get("OPENCODE_GO_API_KEY")
    if key:
        return key
    data_dir = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "opencode")

    def from_entry(entry):
        if isinstance(entry, str):
            try:
                entry = json.loads(entry)
            except ValueError:
                return entry.strip() or None
        if isinstance(entry, dict):
            return entry.get("key") or entry.get("apiKey") or entry.get("access")
        return None

    auth = read_json(os.path.join(data_dir, "auth.json"))
    if isinstance(auth, dict):
        for name in ("opencode-go", "opencode"):
            k = from_entry(auth.get(name))
            if k:
                return k

    db = os.path.join(data_dir, "opencode.db")
    if os.path.isfile(db):
        try:
            con = sqlite3.connect("file:%s?mode=ro" % urllib.parse.quote(db), uri=True, timeout=2)
            try:
                rows = con.execute(
                    "SELECT integration_id, label, value, active FROM credential").fetchall()
            finally:
                con.close()
        except sqlite3.Error:
            rows = []
        # Active credentials first, then by name.
        for want_active in (True, False):
            for want in ("opencode-go", "opencode"):
                for integ, label, value, active in rows:
                    if bool(active) != want_active or want not in (str(integ or ""), str(label or "")):
                        continue
                    k = from_entry(value)
                    if k:
                        return k
    return None


def fetch_opencode(args):
    key = opencode_key()
    if not key:
        raise FetchError("No OpenCode Go API key found; connect OpenCode Go in opencode "
                         "(/connect) or set OPENCODE_GO_API_KEY")
    try:
        data = http_json("https://opencode.ai/zen/go/v1/usage", {"Authorization": "Bearer " + key})
    except FetchError as e:
        if str(e).startswith("Not authorized"):
            raise FetchError("OpenCode Go rejected the key; it needs the usage:read permission "
                             "(opencode.ai console, API keys)")
        raise
    usage = data.get("usage") if isinstance(data, dict) else None
    if not isinstance(usage, dict):
        raise FetchError("No usage in OpenCode Go response")
    limits = []
    for name, label, kind in (("rolling", "Session", "session"), ("weekly", "Week", "week"),
                              ("monthly", "Month", "month")):
        w = usage.get(name)
        if not isinstance(w, dict):
            continue
        p = pct(w.get("percent", w.get("usagePercent")))
        if p is None:
            continue
        at = iso_to_ms(w.get("resetsAt"))
        if not at and isinstance(w.get("resetInSec"), (int, float)):
            at = int((time.time() + w["resetInSec"]) * 1000)
        status = str(w.get("status") or "")
        limits.append(limit(label, kind, p, at, "" if status in ("", "ok") else status))
    if not limits:
        raise FetchError("No usable limits in OpenCode Go response")
    return "api", [{"id": "opencode", "model": "", "limits": limits}]


# --------------------------------------------------------------------------

# --------------------------------------------------------------------------
# Codex (ChatGPT plan limits)
#
# Codex CLI signed in with ChatGPT stores its login in $CODEX_HOME/auth.json
# (default ~/.codex): tokens.access_token (a JWT) and tokens.account_id. The
# CLI itself reads plan limits from GET chatgpt.com/backend-api/wham/usage
# (see openai/codex, codex-rs/backend-client): rate_limit.primary_window and
# .secondary_window, each {used_percent, limit_window_seconds,
# reset_after_seconds, reset_at}, plus optional additional_rate_limits[]
# (per-model limits). Undocumented, so it may change.

def jwt_exp_ms(token):
    import base64
    try:
        payload = token.split(".")[1]
        payload += "=" * (-len(payload) % 4)
        exp = json.loads(base64.urlsafe_b64decode(payload)).get("exp")
        return int(exp) * 1000 if isinstance(exp, (int, float)) else 0
    except Exception:
        return 0


def codex_window_kind(seconds):
    if not seconds:
        return "other", "Limit"
    hours = seconds / 3600.0
    if hours <= 6:
        return "session", "Session"
    if 6 * 24 <= hours <= 8 * 24:
        return "week", "Week"
    if 27 * 24 <= hours <= 32 * 24:
        return "month", "Month"
    return "other", ("%dh" % round(hours)) if hours < 48 else ("%dd" % round(hours / 24))


def codex_limits(rate_limit, prefix=""):
    out = []
    if not isinstance(rate_limit, dict):
        return out
    for key in ("primary_window", "secondary_window"):
        w = rate_limit.get(key)
        if not isinstance(w, dict):
            continue
        p = pct(w.get("used_percent"))
        if p is None:
            continue
        secs = num(w.get("limit_window_seconds"))
        kind, label = codex_window_kind(secs)
        reset_at, after = num(w.get("reset_at")), num(w.get("reset_after_seconds"))
        at = int(reset_at * 1000) if reset_at > 0 else int((time.time() + after) * 1000) if after > 0 else 0
        if prefix:
            kind, label = "other", "%s %s" % (prefix, label.lower())
        out.append(limit(label, kind, p, at, window_ms=int(secs * 1000)))
    return out


def fetch_codex(args):
    home = os.path.expanduser(os.environ.get("CODEX_HOME") or os.path.join(HOME, ".codex"))
    auth = read_json(os.path.join(home, "auth.json"))
    if not isinstance(auth, dict):
        raise FetchError("No Codex login found (~/.codex/auth.json); sign in with codex")
    tokens = auth.get("tokens") if isinstance(auth.get("tokens"), dict) else {}
    token = tokens.get("access_token")
    if not isinstance(token, str) or not token:
        if auth.get("OPENAI_API_KEY"):
            raise FetchError("Codex uses an API key; plan limits exist only when signed in with ChatGPT")
        raise FetchError("No Codex ChatGPT token found; sign in with codex")
    exp = jwt_exp_ms(token)
    if exp and exp <= time.time() * 1000:
        # Codex refreshes it on its next run; we never write its login file.
        raise FetchError("Codex login token expired; run codex once to refresh it")
    headers = {"Authorization": "Bearer " + token}
    account = tokens.get("account_id") or auth.get("account_id")
    if isinstance(account, str) and account:
        headers["ChatGPT-Account-Id"] = account
    data = http_json("https://chatgpt.com/backend-api/wham/usage", headers)
    if not isinstance(data, dict):
        raise FetchError("Unexpected Codex usage response")

    limits = codex_limits(data.get("rate_limit"))
    for extra in data.get("additional_rate_limits") or []:
        if isinstance(extra, dict):
            name = str(extra.get("limit_name") or extra.get("metered_feature") or "Model")
            limits += codex_limits(extra.get("rate_limit"), prefix=name)
    if not limits:
        raise FetchError("No usable limits in Codex usage response")
    # The usage endpoint only knows the plan; the model comes from Codex's config.
    plan = data.get("plan_type").strip() if isinstance(data.get("plan_type"), str) else ""
    plan = plan.replace("_", " ").title() if plan and plan != "unknown" else ""
    return "api", [{"id": "codex", "model": codex_model(home), "plan": plan, "limits": limits}]


FETCHERS = {"codex": fetch_codex, "claude": fetch_claude, "cline": fetch_cline,
            "antigravity": fetch_antigravity, "opencode": fetch_opencode}


def parse_args(argv):
    args, i = {}, 0
    while i < len(argv):
        if argv[i].startswith("--") and i + 1 < len(argv):
            args[argv[i][2:]] = argv[i + 1]
            i += 2
        else:
            i += 1
    return args


def main():
    service = sys.argv[1] if len(sys.argv) > 1 else ""
    out = {"service": service, "ok": False, "error": "", "rateLimited": False,
           "retryAfter": 0, "source": "", "items": []}
    fetcher = FETCHERS.get(service)
    if not fetcher:
        out["error"] = "Unknown service %r" % service
    else:
        try:
            out["source"], out["items"] = fetcher(parse_args(sys.argv[2:]))
            order = {"session": 0, "week": 1, "month": 2}
            for item in out["items"]:  # stable: session, week, then the rest as given
                item["limits"].sort(key=lambda l: order.get(l["kind"], 3))
            out["ok"] = True
        except FetchError as e:
            out.update(error=str(e), rateLimited=e.rate_limited, retryAfter=e.retry_after)
        except Exception as e:  # never let a crash leave the widget without an answer
            out["error"] = "%s fetch failed: %s" % (service, e.__class__.__name__)
    print(json.dumps(out))


if __name__ == "__main__":
    main()
