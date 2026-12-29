import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import "../Catalog.js" as Catalog

// SimpleKCM gives the page a scroll view, so it never needs a taller window.
KCM.SimpleKCM {
    id: page

    property var cfg_enabledItems: []
    property var cfg_panelLimits: []
    property int cfg_agentService: 0   // legacy, only used to migrate
    property alias cfg_autoCompact: autoCompactCheck.checked
    property alias cfg_claudeCommand: claudeCommandField.text
    property alias cfg_pollIntervalSeconds: pollIntervalSpin.value
    property alias cfg_dataSourceMode: sourceCombo.currentIndex

    readonly property var selected: Catalog.enabledIds(cfg_enabledItems, cfg_agentService)
    readonly property bool claudeSelected: selected.indexOf("claude") !== -1

    function toggle(id, on) {
        let next = selected.filter(x => x !== id)
        if (on) next.push(id)
        // Store in catalog order, so the panel order is predictable.
        cfg_enabledItems = Catalog.ITEMS.map(it => it.id).filter(x => next.indexOf(x) !== -1)
    }

    readonly property var panelMap: Catalog.parsePanelLimits(cfg_panelLimits)

    // Show or hide one window (session/week/month) of an item in the panel.
    function togglePanelKind(id, kind, on) {
        const item = Catalog.item(id)
        let kinds = Catalog.panelKinds(panelMap, id).filter(k => k !== kind)
        if (on) kinds.push(kind)
        // Keep the catalog's order (session, week, month).
        kinds = item.windows.filter(k => kinds.indexOf(k) !== -1)
        let map = Object.assign({}, panelMap)
        map[id] = kinds
        cfg_panelLimits = Catalog.serializePanelLimits(map)
    }

    readonly property var windowNames: ({ session: i18n("5-hour"), week: i18n("Week"), month: i18n("Month") })

    Kirigami.FormLayout {
        GridLayout {
            Kirigami.FormData.label: i18n("Show usage for:")
            Kirigami.FormData.buddyFor: itemRepeater.count > 0 ? itemRepeater.itemAt(0) : null
            columns: 2
            rowSpacing: 0
            columnSpacing: Kirigami.Units.largeSpacing

            Repeater {
                id: itemRepeater
                model: Catalog.ITEMS
                delegate: QQC2.CheckBox {
                    required property var modelData
                    required property int index
                    Layout.row: index
                    Layout.column: 0
                    text: modelData.name
                    icon.source: Qt.resolvedUrl("../../icons/" + modelData.icon)
                    checked: page.selected.indexOf(modelData.id) !== -1
                    // At least one item has to stay selected.
                    enabled: !(checked && page.selected.length === 1)
                    onToggled: {
                        page.toggle(modelData.id, checked)
                        // Clicking overwrote the binding; restore it so Defaults etc. stay in sync.
                        checked = Qt.binding(() => page.selected.indexOf(modelData.id) !== -1)
                    }
                }
            }

            // Which of the item's windows the panel shows (the popup shows all).
            Repeater {
                model: Catalog.ITEMS
                delegate: RowLayout {
                    id: windowRow
                    required property var modelData
                    required property int index
                    readonly property var kinds: Catalog.panelKinds(page.panelMap, modelData.id)
                    Layout.row: index
                    Layout.column: 1
                    visible: page.selected.indexOf(modelData.id) !== -1
                    // Auto compact picks the limits itself.
                    enabled: !autoCompactCheck.checked
                    spacing: Kirigami.Units.smallSpacing

                    Repeater {
                        model: windowRow.modelData.windows
                        delegate: QQC2.CheckBox {
                            required property string modelData
                            readonly property bool on: windowRow.kinds.indexOf(modelData) !== -1
                            text: page.windowNames[modelData] || modelData
                            checked: on
                            // At least one window per item stays in the panel.
                            enabled: !(on && windowRow.kinds.length === 1)
                            onToggled: {
                                page.togglePanelKind(windowRow.modelData.id, modelData, checked)
                                checked = Qt.binding(() => on)
                            }
                            QQC2.ToolTip.text: i18n("Show the %1 limit in the panel", text)
                            QQC2.ToolTip.visible: hovered
                            QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        }
                    }
                }
            }
        }

        QQC2.CheckBox {
            id: autoCompactCheck
            Kirigami.FormData.label: i18n("Auto compact:")
            text: i18n("Only show the 5-hour limit of the active item")
            QQC2.ToolTip.text: i18n("The panel shows the 5-hour and week limits of the active (bold) item, and only the week limit of all others")
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
        }

        QQC2.Label {
            Kirigami.FormData.label: ""
            Layout.maximumWidth: Kirigami.Units.gridUnit * 20
            wrapMode: Text.WordWrap
            opacity: 0.7
            font: Kirigami.Theme.smallFont
            text: i18n("The ticks on the right pick which limits the panel shows for that item (not used with auto compact); the popup always shows all of them. Each tool's existing login is reused, and its token is sent only to that tool's own usage endpoint. Codex must be signed in with ChatGPT; OpenCode needs an OpenCode Go key with usage:read (connected in opencode, or OPENCODE_GO_API_KEY).")
        }

        Item { Kirigami.FormData.isSection: true }

        QQC2.ComboBox {
            id: sourceCombo
            Kirigami.FormData.label: i18n("Claude Code source:")
            visible: page.claudeSelected
            model: [
                i18n("Automatic (OAuth API, then CLI)"),
                i18n("OAuth API only"),
                i18n("Terminal / CLI only (claude -p /usage)")
            ]
        }

        QQC2.TextField {
            id: claudeCommandField
            visible: page.claudeSelected && sourceCombo.currentIndex !== 1
            Kirigami.FormData.label: i18n("Claude command:")
            placeholderText: "claude"
        }

        QQC2.SpinBox {
            id: pollIntervalSpin
            Kirigami.FormData.label: i18n("Poll interval (seconds):")
            from: 60
            to: 3600
            stepSize: 30
        }
    }
}
