import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import "../Catalog.js" as Catalog

Kirigami.FormLayout {
    id: page

    property var cfg_enabledItems: []
    property int cfg_agentService: 0   // legacy, only used to migrate
    property alias cfg_claudeCommand: claudeCommandField.text
    property alias cfg_pollIntervalSeconds: pollIntervalSpin.value
    property alias cfg_warnThreshold: warnThresholdSpin.value
    property alias cfg_criticalThreshold: criticalThresholdSpin.value
    property alias cfg_widePopup: widePopupCheck.checked
    property alias cfg_showPanelIcon: showPanelIconCheck.checked
    property alias cfg_showPopupIcon: showPopupIconCheck.checked
    property alias cfg_dataSourceMode: sourceCombo.currentIndex
    property alias cfg_notificationsEnabled: notifyCheck.checked
    property alias cfg_notifyThreshold: notifyThresholdSpin.value

    readonly property var selected: Catalog.enabledIds(cfg_enabledItems, cfg_agentService)
    readonly property bool claudeSelected: selected.indexOf("claude") !== -1

    function toggle(id, on) {
        let next = selected.filter(x => x !== id)
        if (on) next.push(id)
        // Store in catalog order, so the panel order is predictable.
        cfg_enabledItems = Catalog.ITEMS.map(it => it.id).filter(x => next.indexOf(x) !== -1)
    }

    ColumnLayout {
        Kirigami.FormData.label: i18n("Show usage for:")
        Kirigami.FormData.buddyFor: itemRepeater.count > 0 ? itemRepeater.itemAt(0) : null
        spacing: 0

        Repeater {
            id: itemRepeater
            model: Catalog.ITEMS
            delegate: QQC2.CheckBox {
                required property var modelData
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
    }

    QQC2.Label {
        Kirigami.FormData.label: ""
        Layout.maximumWidth: Kirigami.Units.gridUnit * 20
        wrapMode: Text.WordWrap
        opacity: 0.7
        font: Kirigami.Theme.smallFont
        text: i18n("Each tool's existing local login is reused; tokens are read locally and sent only to that tool's own usage endpoint (api.anthropic.com, api.cline.bot, opencode.ai). Antigravity is read with \"agy usage\". OpenCode needs an OpenCode Go key with the usage:read permission, connected in opencode or set in OPENCODE_GO_API_KEY. With several items, click one in the panel to show its details.")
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

    QQC2.CheckBox {
        id: widePopupCheck
        Kirigami.FormData.label: i18n("Popup:")
        text: i18n("Wider layout (show full reset time)")
    }

    QQC2.CheckBox {
        id: showPanelIconCheck
        Kirigami.FormData.label: i18n("Vendor logo:")
        text: i18n("Show in panel")
    }

    QQC2.CheckBox {
        id: showPopupIconCheck
        text: i18n("Show in popup")
    }

    QQC2.SpinBox {
        id: pollIntervalSpin
        Kirigami.FormData.label: i18n("Poll interval (seconds):")
        from: 60
        to: 3600
        stepSize: 30
    }

    QQC2.SpinBox {
        id: warnThresholdSpin
        Kirigami.FormData.label: i18n("Warn threshold (%):")
        from: 1
        to: 100
    }

    QQC2.SpinBox {
        id: criticalThresholdSpin
        Kirigami.FormData.label: i18n("Critical threshold (%):")
        from: 1
        to: 100
    }

    QQC2.CheckBox {
        id: notifyCheck
        Kirigami.FormData.label: i18n("Notifications:")
        text: i18n("Notify when a limit is high")
    }

    QQC2.SpinBox {
        id: notifyThresholdSpin
        Kirigami.FormData.label: i18n("Notify threshold (%):")
        enabled: notifyCheck.checked
        from: 1
        to: 100
    }
}
