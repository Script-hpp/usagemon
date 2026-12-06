.pragma library

// Every item the widget can list. An "item" is one quota you can watch: a
// whole service (Claude Code, Cline, OpenCode Go) or, for Antigravity, one of
// its quota groups (Gemini models vs. Claude + GPT models), since those are
// limited separately. The user picks any subset in the settings.
//
// service: which fetcher (usagemon_fetch.py <service>) delivers the item.
// icon:    shown next to the item in the panel and popup.
// windows: the limit kinds the service reports, i.e. what can be picked for
//          the panel (the popup always shows every limit).

var ITEMS = [
    { id: "claude", service: "claude", name: "Claude Code", shortName: "Claude",
      icon: "anthropic.svg", modelIcon: "claude.svg", windows: ["session", "week"] },
    { id: "codex", service: "codex", name: "Codex", shortName: "Codex",
      icon: "codex.svg", modelIcon: "codex.svg", windows: ["session", "week"] },
    { id: "cline", service: "cline", name: "Cline", shortName: "Cline",
      icon: "cline.svg", modelIcon: "cline.svg", windows: ["session", "week", "month"] },
    { id: "antigravity:gemini", service: "antigravity", name: "Antigravity · Gemini",
      shortName: "Gemini", icon: "gemini.svg", modelIcon: "gemini.svg", windows: ["session", "week"] },
    { id: "antigravity:3p", service: "antigravity", name: "Antigravity · Claude + GPT",
      shortName: "Claude + GPT", icon: "antigravity.svg", modelIcon: "antigravity.svg",
      windows: ["session", "week"] },
    { id: "opencode", service: "opencode", name: "OpenCode Go", shortName: "OpenCode",
      icon: "opencode.svg", modelIcon: "opencode.svg", windows: ["session", "week", "month"] }
];

var DEFAULT_PANEL_KINDS = ["session", "week"];

var KIND_ICONS = {
    session: "chronometer-symbolic",
    week: "view-calendar-week-symbolic",
    month: "view-calendar-month-symbolic",
    other: "speedometer-symbolic"
};

// The panelLimits setting is a list of "itemId=kind,kind" strings, e.g.
// ["claude=session,week", "antigravity:gemini=week"]. Items without an
// entry show DEFAULT_PANEL_KINDS.
function parsePanelLimits(stored) {
    var map = {};
    for (var i = 0; stored && i < stored.length; i++) {
        var entry = String(stored[i]);
        var eq = entry.lastIndexOf("=");
        if (eq <= 0) continue;
        var kinds = entry.slice(eq + 1).split(",").filter(function (k) { return k.length > 0; });
        if (kinds.length > 0) map[entry.slice(0, eq)] = kinds;
    }
    return map;
}

function panelKinds(map, id) {
    return map[id] || DEFAULT_PANEL_KINDS;
}

function serializePanelLimits(map) {
    return Object.keys(map).map(function (id) { return id + "=" + map[id].join(","); });
}

function item(id) {
    for (var i = 0; i < ITEMS.length; i++) {
        if (ITEMS[i].id === id) return ITEMS[i];
    }
    return null;
}

// The selection as stored, in catalog order, unknown ids dropped. Before
// 1.1 the widget stored a single agentService int instead (0 = Claude Code,
// 1 = Cline, 2 = All, 3 = Antigravity); an empty list means "not migrated
// yet", so derive the selection from it.
function enabledIds(stored, legacyAgentService) {
    var list = [];
    for (var i = 0; stored && i < stored.length; i++) list.push(String(stored[i]));
    if (list.length === 0) {
        switch (legacyAgentService) {
        case 1: list = ["cline"]; break;
        case 2: list = ["claude", "cline", "antigravity:gemini", "antigravity:3p"]; break;
        case 3: list = ["antigravity:gemini", "antigravity:3p"]; break;
        default: list = ["claude"];
        }
    }
    var ids = ITEMS.filter(function (it) { return list.indexOf(it.id) !== -1; })
                   .map(function (it) { return it.id; });
    return ids.length > 0 ? ids : ["claude"];
}

function servicesFor(ids) {
    var out = [];
    ids.forEach(function (id) {
        var it = item(id);
        if (it && out.indexOf(it.service) === -1) out.push(it.service);
    });
    return out;
}

function formatReset(ms) {
    if (!ms) return "";
    var d = new Date(ms);
    if (isNaN(d.getTime())) return "";
    var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                  "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
    var h = d.getHours();
    var m = d.getMinutes();
    var ap = h < 12 ? "am" : "pm";
    var h12 = h % 12;
    if (h12 === 0) h12 = 12;
    var time = m === 0 ? ("" + h12 + ap) : (h12 + ":" + (m < 10 ? "0" : "") + m + ap);
    return months[d.getMonth()] + " " + d.getDate() + ", " + time;
}

// POSIX single-quote a string for the executable engine's /bin/sh.
function shellQuote(s) {
    return "'" + String(s).replace(/'/g, "'\\''") + "'";
}
