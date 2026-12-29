import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "Catalog.js" as Catalog

// One item's readout in the panel: [logo] [window icon] 12% · [window icon] 34%
// Side by side in a horizontal panel, stacked in a vertical one.
GridLayout {
    id: cell

    property var item: null
    property bool active: false
    property bool horizontal: true
    readonly property var limits: !item ? [] : active ? item.panelLimits : item.inactiveLimits
    readonly property bool windowIcons: plasmoid.configuration.panelWindowIcons

    flow: cell.horizontal ? GridLayout.LeftToRight : GridLayout.TopToBottom
    columns: cell.horizontal ? 99 : 1
    rows: cell.horizontal ? 1 : 99
    columnSpacing: Kirigami.Units.smallSpacing / 2
    rowSpacing: 0

    // Brand icons from the Lobe Icons project (MIT, github.com/lobehub/lobe-icons).
    Image {
        visible: plasmoid.configuration.showPanelIcon
        source: cell.item ? Qt.resolvedUrl("../icons/" + cell.item.icon) : ""
        sourceSize.width: Kirigami.Units.iconSizes.small
        sourceSize.height: Kirigami.Units.iconSizes.small
        opacity: cell.active ? 1 : 0.6
        Layout.alignment: Qt.AlignCenter
        Layout.rightMargin: cell.horizontal ? Kirigami.Units.smallSpacing / 2 : 0
    }

    // No numbers yet: loading / error mark.
    PlasmaComponents3.Label {
        visible: !!cell.item && cell.limits.length === 0
        text: cell.item && cell.item.error.length > 0 ? "!" : "…"
        color: cell.item && cell.item.error.length > 0 ? Kirigami.Theme.negativeTextColor
                                                       : Kirigami.Theme.disabledTextColor
        font.bold: true
        Layout.alignment: Qt.AlignCenter
    }

    Repeater {
        model: cell.limits
        delegate: RowLayout {
            id: glance
            required property var modelData
            required property int index
            readonly property color tint: root.limitColor(modelData.percent, modelData.severity)
            spacing: Kirigami.Units.smallSpacing / 2
            Layout.alignment: Qt.AlignCenter

            PlasmaComponents3.Label {
                visible: cell.horizontal && glance.index > 0
                text: "·"
                opacity: 0.45
            }
            Kirigami.Icon {
                visible: cell.windowIcons && cell.horizontal
                source: Catalog.KIND_ICONS[glance.modelData.kind] || Catalog.KIND_ICONS.other
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                color: glance.tint
            }
            PlasmaComponents3.Label {
                text: root.shownPercent(glance.modelData.percent) + "%"
                color: glance.tint
                font.bold: cell.active
                horizontalAlignment: Text.AlignHCenter
                // Always as wide as the bold text, so that switching the
                // active item doesn't resize the panel.
                Layout.preferredWidth: boldSizer.implicitWidth

                PlasmaComponents3.Label {
                    id: boldSizer
                    visible: false
                    text: parent.text
                    font.bold: true
                }
            }
        }
    }
}
