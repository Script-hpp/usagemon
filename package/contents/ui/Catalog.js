.pragma library

// Every item the widget can list. An "item" is one quota you can watch: a
// whole service (Claude Code, Cline, OpenCode Go) or, for Antigravity, one of
// its quota groups (Gemini models vs. Claude + GPT models), since those are
// limited separately. The user picks any subset in the settings.
//
// service: which fetcher (usagemon_fetch.py <service>) delivers the item.
// icon:    shown next to the item in the panel and popup.

var ITEMS = [
    { id: "claude", service: "claude", name: "Claude Code", shortName: "Claude",
      icon: "anthropic.svg", modelIcon: "claude.svg" },
    { id: "cline", service: "cline", name: "Cline", shortName: "Cline",
      icon: "cline.svg", modelIcon: "cline.svg" },
    { id: "antigravity:gemini", service: "antigravity", name: "Antigravity · Gemini",
      shortName: "Gemini", icon: "gemini.svg", modelIcon: "gemini.svg" },
    { id: "antigravity:3p", service: "antigravity", name: "Antigravity · Claude + GPT",
      shortName: "Claude + GPT", icon: "antigravity.svg", modelIcon: "antigravity.svg" },
    { id: "opencode", service: "opencode", name: "OpenCode Go", shortName: "OpenCode",
      icon: "opencode.svg", modelIcon: "opencode.svg" }
];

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
