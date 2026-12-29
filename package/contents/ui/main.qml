import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support
import org.kde.notification
import "Catalog.js" as Catalog

PlasmoidItem {
    id: root

    readonly property bool horizontal: Plasmoid.formFactor !== PlasmaCore.Types.Vertical

    // ---- configuration ---------------------------------------------------

    // Ids of the items to list, in catalog order (see Catalog.js).
    readonly property var enabledIds: Catalog.enabledIds(plasmoid.configuration.enabledItems,
                                                         plasmoid.configuration.agentService)
    readonly property var services: Catalog.servicesFor(enabledIds)
    readonly property int pollMs: Math.max(60, plasmoid.configuration.pollIntervalSeconds) * 1000
    readonly property int sourceMode: plasmoid.configuration.dataSourceMode   // 0 auto, 1 api, 2 cli
    readonly property string claudeCommand: plasmoid.configuration.claudeCommand || "claude"
    readonly property int warnThreshold: plasmoid.configuration.warnThreshold
    readonly property int criticalThreshold: plasmoid.configuration.criticalThreshold
    readonly property bool showRemaining: plasmoid.configuration.showRemaining
    readonly property bool autoCompact: plasmoid.configuration.autoCompact

    readonly property string fetchScript: decodeURIComponent(
        Qt.resolvedUrl("usagemon_fetch.py").toString().replace(/^file:\/\//, ""))

    // ---- state -----------------------------------------------------------

    // Per service: { busy, startedMs, nextDueMs, failures, error, rateLimited,
    //                source, updatedMs }
    property var svcState: ({})
    // Per item id: { model, limits: [...], updatedMs }. Kept across refreshes
    // and errors, so a failed poll shows the last known numbers, not a blank.
    property var itemData: ({})
    // Commands in flight: source name -> service.
    property var pending: ({})
    property int requestSeq: 0
    // The executable engine is shared by every widget in plasmashell, so
    // command names carry an id unique to this instance.
    readonly property string instanceId: Math.random().toString(36).slice(2, 10)
    // Notification bookkeeping: "itemId|label" -> true while over threshold.
    property var notified: ({})

    // Which item the popup shows.
    property int activeIndex: 0
    // Live clock so reset countdowns tick without a data refresh.
    property double nowMs: Date.now()

    function svc(name) { return root.svcState[name] || {} }

    function patchSvc(name, patch) {
        let next = Object.assign({}, root.svcState)
        next[name] = Object.assign({}, root.svcState[name] || {}, patch)
        root.svcState = next
    }

    // Everything the views need, one entry per enabled item.
    // Per item: which limit kinds the panel shows (see Catalog.parsePanelLimits).
    readonly property var panelLimitMap: Catalog.parsePanelLimits(plasmoid.configuration.panelLimits)

    readonly property var shownItems: {
        let out = []
        root.enabledIds.forEach(id => {
            const meta = Catalog.item(id)
            const data = root.itemData[id] || null
            const st = root.svcState[meta.service] || {}
            const limits = data ? data.limits : []
            // The panel shows the picked kinds in the picked order; if the
            // service reports none of them (e.g. a plan with only a weekly
            // window), it falls back to the most useful one there is.
            const pick = kinds => {
                let panel = []
                kinds.forEach(k => { const l = limits.find(x => x.kind === k); if (l) panel.push(l) })
                if (panel.length === 0 && limits.length > 0) panel = [root.glanceLimit({ limits: limits })]
                return panel
            }
            const panel = pick(root.autoCompact ? ["session", "week"]
                                                : Catalog.panelKinds(root.panelLimitMap, id))
            out.push({
                panelLimits: panel,
                // What the panel shows while another item is the active one.
                inactiveLimits: root.autoCompact ? pick(["week"]) : panel,
                id: id,
                name: meta.name,
                shortName: meta.shortName,
                icon: meta.icon,
                modelIcon: meta.modelIcon,
                model: data ? (data.model || "") : "",
                plan: data ? (data.plan || "") : "",
                limits: data ? data.limits : [],
                hasData: !!data && data.limits.length > 0,
                busy: !!st.busy,
                error: st.error || "",
                // The service answered, but without this item (e.g. an
                // Antigravity group that no longer exists).
                missing: !data && !!st.updatedMs && !st.error,
                source: st.source || "",
                updatedMs: data ? data.updatedMs : 0
            })
        })
        return out
    }
    readonly property var activeItem: shownItems.length > 0
        ? shownItems[Math.min(activeIndex, shownItems.length - 1)] : null
    readonly property bool anyBusy: shownItems.some(it => it.busy)

    onEnabledIdsChanged: {
        if (root.activeIndex >= root.enabledIds.length) root.activeIndex = 0
        root.notified = ({})
        Qt.callLater(root.tick)   // newly enabled services fetch right away
    }
    onSourceModeChanged: root.resetService("claude")
    onClaudeCommandChanged: root.resetService("claude")
    onPollMsChanged: {
        // Pull already-scheduled polls in to the new interval.
        root.services.forEach(s => {
            const st = root.svc(s)
            if (!st.error && st.updatedMs && st.nextDueMs > st.updatedMs + root.pollMs)
                root.patchSvc(s, { nextDueMs: st.updatedMs + root.pollMs })
        })
    }

    // ---- colours -----------------------------------------------------------

    // 0 = ok/green, 1 = warn/yellow, 2 = critical/red. The API's own severity
    // wins when there is one; otherwise the configured thresholds decide.
    function limitLevel(percent, severity) {
        if (severity && severity.length > 0) {
            if (severity === "normal" || severity === "ok") return 0
            if (severity === "warning" || severity === "warn" || severity === "approaching") return 1
            return 2
        }
        if (percent >= criticalThreshold) return 2
        if (percent >= warnThreshold) return 1
        return 0
    }
    function levelColor(level) {
        if (level >= 2) return Kirigami.Theme.negativeTextColor
        if (level === 1) return Kirigami.Theme.neutralTextColor
        return Kirigami.Theme.positiveTextColor
    }
    // The number to display for a limit's used percent: used, or what is left.
    function shownPercent(percent) {
        return root.showRemaining ? Math.max(0, 100 - percent) : percent
    }
    function limitColor(percent, severity) {
        return levelColor(limitLevel(percent, severity))
    }
    function itemLevel(item) {
        let worst = 0
        item.limits.forEach(l => { worst = Math.max(worst, limitLevel(l.percent, l.severity)) })
        return worst
    }
    // The limit shown for an item at a glance: session first (it moves the
    // fastest), then week, then whatever else there is.
    function glanceLimit(item) {
        if (!item || item.limits.length === 0) return null
        return item.limits.find(l => l.kind === "session")
            || item.limits.find(l => l.kind === "week")
            || item.limits[0]
    }

    // Panel tint = worst level over every listed item.
    readonly property color usageColor: {
        const withData = shownItems.filter(it => it.hasData)
        if (withData.length === 0) return Kirigami.Theme.disabledTextColor
        let worst = 0
        withData.forEach(it => { worst = Math.max(worst, itemLevel(it)) })
        return levelColor(worst)
    }

    // ---- fetching ----------------------------------------------------------

    P5Support.DataSource {
        id: executable
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            disconnectSource(sourceName)
            root.handleResult(sourceName, (data["stdout"] || "").toString(),
                              (data["stderr"] || "").toString())
        }
    }

    function fetchCommand(service, seq) {
        let cmd = "python3 " + Catalog.shellQuote(root.fetchScript) + " " + service
        if (service === "claude") {
            cmd += " --mode " + (["auto", "api", "cli"][root.sourceMode] || "auto")
            cmd += " --claude-cmd " + Catalog.shellQuote(root.claudeCommand)
        }
        // Unique per request: the executable engine ignores a connect for a
        // source name that is already running, and this tells answers apart.
        return cmd + " --req " + root.instanceId + "-" + seq
    }

    function startFetch(service) {
        root.requestSeq += 1
        const cmd = fetchCommand(service, root.requestSeq)
        let p = Object.assign({}, root.pending)
        p[cmd] = service
        root.pending = p
        root.patchSvc(service, { busy: true, startedMs: Date.now(), command: cmd })
        executable.connectSource(cmd)
    }

    function handleResult(sourceName, stdout, stderr) {
        const service = root.pending[sourceName]
        if (!service) return   // timed out earlier, or not ours
        let p = Object.assign({}, root.pending)
        delete p[sourceName]
        root.pending = p

        let res
        try {
            res = JSON.parse(stdout)
        } catch (e) {
            const line = (stderr.trim().split("\n").pop() || "").trim()
            res = { ok: false, error: line.length > 0 ? line : i18n("Fetch script produced no output") }
        }
        const now = Date.now()
        const st = root.svc(service)

        if (res.ok) {
            let next = Object.assign({}, root.itemData)
            Catalog.ITEMS.forEach(it => { if (it.service === service) delete next[it.id] })
            ;(res.items || []).forEach(it => {
                next[it.id] = { model: it.model || "", plan: it.plan || "",
                                limits: it.limits || [], updatedMs: now }
            })
            root.itemData = next
            root.patchSvc(service, {
                busy: false, error: "", rateLimited: false, failures: 0,
                source: res.source || "", updatedMs: now, nextDueMs: now + root.pollMs
            })
            root.checkNotifications()
            return
        }

        // Failure: keep the last numbers and back off. A rate limit waits at
        // least a full poll interval (doubling up to an hour); anything else
        // retries sooner (1, 2, 4... min), but never more often than polling would.
        const failures = (st.failures || 0) + 1
        let delay
        if (res.rateLimited) {
            delay = Math.max(root.pollMs, (res.retryAfter || 0) * 1000,
                             Math.min(3600000, 300000 * Math.pow(2, failures - 1)))
        } else {
            delay = Math.min(root.pollMs, 60000 * Math.pow(2, failures - 1))
        }
        root.patchSvc(service, {
            busy: false, error: res.error || i18n("Usage unavailable"),
            rateLimited: !!res.rateLimited, failures: failures, nextDueMs: now + delay
        })
    }

    // Runs every few seconds: starts each due fetch, and gives up on one
    // that has hung (the script has its own timeouts; this is the backstop).
    function tick() {
        const now = Date.now()
        root.services.forEach(s => {
            const st = root.svc(s)
            if (st.busy) {
                if (now - st.startedMs > 180000) {
                    executable.disconnectSource(st.command)
                    let p = Object.assign({}, root.pending)
                    delete p[st.command]
                    root.pending = p
                    root.patchSvc(s, { busy: false, error: i18n("Fetch timed out"),
                                       failures: (st.failures || 0) + 1,
                                       nextDueMs: now + 60000 })
                }
                return
            }
            if (now >= (st.nextDueMs || 0)) root.startFetch(s)
        })
    }

    function refreshService(service) {
        if (root.services.indexOf(service) === -1) return
        const st = root.svc(service)
        // A rate limit is respected even on manual refresh: asking again is
        // exactly what keeps the endpoint locked.
        if (st.busy || st.rateLimited) return
        root.patchSvc(service, { nextDueMs: 0 })
        Qt.callLater(root.tick)
    }

    // After a settings change that affects how a service is fetched: forget
    // its backoff (the new settings may fix it) and fetch again. An answer
    // still in flight was made with the old settings, so drop it.
    function resetService(service) {
        if (root.services.indexOf(service) === -1) return
        const st = root.svc(service)
        if (st.busy) {
            executable.disconnectSource(st.command)
            let p = Object.assign({}, root.pending)
            delete p[st.command]
            root.pending = p
        }
        root.patchSvc(service, { busy: false, rateLimited: false, failures: 0, error: "", nextDueMs: 0 })
        Qt.callLater(root.tick)
    }

    function refresh() {
        root.services.forEach(s => root.refreshService(s))
    }

    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.tick()
    }

    // Advances the reset countdowns between data refreshes.
    Timer {
        interval: 30000
        running: true
        repeat: true
        onTriggered: root.nowMs = Date.now()
    }

    // ---- notifications -----------------------------------------------------

    function checkNotifications() {
        const threshold = plasmoid.configuration.notifyThreshold
        let seen = {}
        let fresh = []
        root.shownItems.forEach(it => {
            it.limits.forEach(l => {
                const key = it.id + "|" + l.label
                if (l.percent < threshold) return
                seen[key] = true
                if (!root.notified[key]) fresh.push(i18n("%1 %2: %3%", it.shortName, l.label, l.percent))
            })
        })
        // Keys that dropped back under the threshold may notify again later.
        root.notified = seen
        if (fresh.length === 0 || !plasmoid.configuration.notificationsEnabled) return
        usageNotification.text = i18n("Usage at or above %1%: %2", threshold, fresh.join(", "))
        usageNotification.sendEvent()
    }

    Notification {
        id: usageNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        title: i18n("Usage high")
        iconName: "utilities-system-monitor"
        urgency: Notification.NormalUrgency
    }

    // ---- presentation ------------------------------------------------------

    function updatedText(ms) {
        return ms ? Qt.formatDateTime(new Date(ms), "hh:mm") : ""
    }

    Plasmoid.status: PlasmaCore.Types.ActiveStatus
    toolTipMainText: i18n("usagemon")
    toolTipTextFormat: Text.PlainText
    toolTipSubText: {
        void root.nowMs
        let lines = []
        root.shownItems.forEach(it => {
            if (!it.hasData) {
                lines.push(i18n("%1: %2", it.name, it.error.length > 0 ? it.error : "…"))
                return
            }
            const parts = it.limits.map(l => root.showRemaining
                ? i18n("%1 %2% left", l.label, root.shownPercent(l.percent))
                : i18n("%1 %2%", l.label, l.percent))
            lines.push(i18n("%1: %2", it.name, parts.join(" · ")))
        })
        return lines.join("\n")
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Refresh Now")
            icon.name: "view-refresh"
            onTriggered: root.refresh()
        }
    ]

    compactRepresentation: Compact {}
    fullRepresentation: Full {}

    Component.onCompleted: {
        // One-time migration of the pre-1.1 single-choice setting.
        if (!plasmoid.configuration.enabledItems || plasmoid.configuration.enabledItems.length === 0)
            plasmoid.configuration.enabledItems = root.enabledIds
    }
}
