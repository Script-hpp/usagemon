import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "Catalog.js" as Catalog

ColumnLayout {
    id: full

    readonly property bool wide: plasmoid.configuration.widePopup
    readonly property var item: root.activeItem

    Layout.minimumWidth: Kirigami.Units.gridUnit * (wide ? 16 : 12)
    Layout.preferredWidth: Kirigami.Units.gridUnit * (wide ? 20 : 13)
    Layout.maximumWidth: Kirigami.Units.gridUnit * (wide ? 26 : 16)
    spacing: Kirigami.Units.smallSpacing

    RowLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Kirigami.Heading {
                level: 5
                text: full.item ? full.item.name : i18n("usagemon")
                Layout.fillWidth: true
                elide: Text.ElideRight
            }

            RowLayout {
                visible: !!full.item && (full.item.model.length > 0 || full.item.plan.length > 0)
                spacing: Kirigami.Units.smallSpacing / 2
                Layout.fillWidth: true

                Image {
                    visible: plasmoid.configuration.showPopupIcon
                    source: full.item ? Qt.resolvedUrl("../icons/" + full.item.modelIcon) : ""
                    sourceSize.width: Kirigami.Units.iconSizes.small
                    sourceSize.height: Kirigami.Units.iconSizes.small
                }
                PlasmaComponents3.Label {
                    text: {
                        if (!full.item) return ""
                        let parts = []
                        if (full.item.model.length > 0) parts.push(i18n("Model: %1", full.item.model))
                        if (full.item.plan.length > 0) parts.push(i18n("Plan: %1", full.item.plan))
                        return parts.join(" · ")
                    }
                    opacity: 0.7
                    font: Kirigami.Theme.smallFont
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                }
            }
        }

        PlasmaComponents3.BusyIndicator {
            visible: root.anyBusy
            running: visible
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Kirigami.Units.iconSizes.small
        }

        PlasmaComponents3.ToolButton {
            icon.name: "view-refresh"
            display: PlasmaComponents3.AbstractButton.IconOnly
            onClicked: root.refresh()
            PlasmaComponents3.ToolTip.text: i18n("Refresh now")
            PlasmaComponents3.ToolTip.visible: hovered
        }
    }

    // Item switcher, when more than one item is listed.
    Flow {
        visible: root.shownItems.length > 1
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        Repeater {
            model: root.shownItems.length
            delegate: PlasmaComponents3.ToolButton {
                required property int index
                readonly property var entry: root.shownItems[index]
                // Not checkable: a click must not overwrite the binding.
                checked: index === root.activeIndex
                text: entry ? entry.shortName : ""
                icon.source: entry && plasmoid.configuration.showPopupIcon
                             ? Qt.resolvedUrl("../icons/" + entry.icon) : ""
                font: Kirigami.Theme.smallFont
                onClicked: root.activeIndex = index
            }
        }
    }

    Kirigami.Separator { Layout.fillWidth: true }

    // Errors stay visible even over stale numbers, so an expired login or a
    // rate limit doesn't hide behind hours-old values.
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: !!full.item && full.item.error.length > 0
        type: full.item && full.item.hasData ? Kirigami.MessageType.Warning : Kirigami.MessageType.Error
        text: full.item ? (full.item.hasData ? i18n("%1 (showing last known values)", full.item.error)
                                             : full.item.error) : ""
    }

    PlasmaComponents3.Label {
        visible: !!full.item && !full.item.hasData && full.item.error.length === 0
        text: full.item && full.item.missing ? i18n("No usage reported for this item.")
                                             : i18n("Fetching usage…")
        opacity: 0.7
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
    }

    Repeater {
        model: full.item ? full.item.limits : []

        delegate: UsageBar {
            required property var modelData
            required property int index
            Layout.fillWidth: true
            Layout.topMargin: index > 0 ? Kirigami.Units.smallSpacing : 0
            label: modelData.label
            percent: root.shownPercent(modelData.percent)
            percentSuffix: root.showRemaining ? i18n(" left") : ""
            resets: modelData.resetsAt ? Catalog.formatReset(modelData.resetsAt) : (modelData.resetsText || "")
            resetsAt: modelData.resetsAt || 0
            nowMs: root.nowMs
            windowMs: plasmoid.configuration.showTimeMarker ? (modelData.windowMs || 0) : 0
            markRemaining: root.showRemaining
            fullResets: full.wide
            accentColor: root.limitColor(modelData.percent, modelData.severity)
        }
    }

    PlasmaComponents3.Label {
        Layout.alignment: Qt.AlignRight
        Layout.topMargin: Kirigami.Units.smallSpacing
        visible: !!full.item && full.item.updatedMs > 0
        text: {
            if (!full.item) return ""
            const t = root.updatedText(full.item.updatedMs)
            return full.item.source === "cli" && full.item.id === "claude"
                ? i18n("Updated %1 · via claude CLI", t) : i18n("Updated %1", t)
        }
        opacity: 0.6
        font: Kirigami.Theme.smallFont
    }
}
