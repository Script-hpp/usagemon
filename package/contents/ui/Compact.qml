import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "Catalog.js" as Catalog

Item {
    id: compact

    readonly property bool horizontal: root.horizontal
    readonly property bool multi: root.shownItems.length > 1
    readonly property bool windowIcons: plasmoid.configuration.panelWindowIcons

    Layout.preferredWidth: horizontal ? grid.implicitWidth + Kirigami.Units.smallSpacing * 3
                                      : Kirigami.Units.iconSizes.medium
    Layout.preferredHeight: horizontal ? Kirigami.Units.iconSizes.medium
                                       : grid.implicitHeight + Kirigami.Units.smallSpacing * 2
    // Only the panel's own direction is a hard minimum, so thin panels fit.
    Layout.minimumWidth: horizontal ? Layout.preferredWidth : 0
    Layout.minimumHeight: horizontal ? 0 : Layout.preferredHeight

    Rectangle {
        anchors.fill: parent
        radius: Math.min(width, height) / 4
        color: Kirigami.ColorUtils.tintWithAlpha(root.usageColor, Kirigami.Theme.backgroundColor, 0.88)
        border.width: 1
        border.color: Kirigami.ColorUtils.linearInterpolation(root.usageColor, Kirigami.Theme.backgroundColor, 0.55)
    }

    // Background click: toggle the popup (middle-click refreshes).
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: (mouse) => {
            if (mouse.button === Qt.MiddleButton) root.refresh()
            else root.expanded = !root.expanded
        }
    }

    // One cell per item: [logo] [window icon] 12% · [window icon] 34%
    GridLayout {
        id: grid
        anchors.centerIn: parent
        flow: compact.horizontal ? GridLayout.LeftToRight : GridLayout.TopToBottom
        columns: compact.horizontal ? 99 : 1
        rows: compact.horizontal ? 1 : 99
        columnSpacing: Kirigami.Units.largeSpacing
        rowSpacing: Kirigami.Units.smallSpacing

        Repeater {
            model: root.shownItems.length
            delegate: MouseArea {
                id: cell
                required property int index
                readonly property var item: root.shownItems[index]
                // With one item, nothing to tell apart: always "active".
                readonly property bool active: !compact.multi || index === root.activeIndex
                implicitWidth: cellGrid.implicitWidth
                implicitHeight: cellGrid.implicitHeight
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                // Click an item: show it; click the item already shown: close.
                onClicked: (mouse) => {
                    if (mouse.button === Qt.MiddleButton) { root.refresh(); return }
                    if (!compact.multi || (root.expanded && index === root.activeIndex)) {
                        root.expanded = !root.expanded
                    } else {
                        root.activeIndex = index
                        root.expanded = true
                    }
                }

                // Side by side in a horizontal panel, stacked in a vertical one.
                GridLayout {
                    id: cellGrid
                    flow: compact.horizontal ? GridLayout.LeftToRight : GridLayout.TopToBottom
                    columns: compact.horizontal ? 99 : 1
                    rows: compact.horizontal ? 1 : 99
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
                        Layout.rightMargin: compact.horizontal ? Kirigami.Units.smallSpacing / 2 : 0
                    }

                    // No numbers yet: loading / error mark.
                    PlasmaComponents3.Label {
                        visible: !!cell.item && cell.item.panelLimits.length === 0
                        text: cell.item && cell.item.error.length > 0 ? "!" : "…"
                        color: cell.item && cell.item.error.length > 0 ? Kirigami.Theme.negativeTextColor
                                                                       : Kirigami.Theme.disabledTextColor
                        font.bold: true
                        Layout.alignment: Qt.AlignCenter
                    }

                    Repeater {
                        model: cell.item ? cell.item.panelLimits : []
                        delegate: RowLayout {
                            id: glance
                            required property var modelData
                            required property int index
                            readonly property color tint: root.limitColor(modelData.percent, modelData.severity)
                            spacing: Kirigami.Units.smallSpacing / 2
                            Layout.alignment: Qt.AlignCenter

                            PlasmaComponents3.Label {
                                visible: compact.horizontal && glance.index > 0
                                text: "·"
                                opacity: 0.45
                            }
                            Kirigami.Icon {
                                visible: compact.windowIcons && compact.horizontal
                                source: Catalog.KIND_ICONS[glance.modelData.kind] || Catalog.KIND_ICONS.other
                                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                                color: glance.tint
                            }
                            PlasmaComponents3.Label {
                                text: root.shownPercent(glance.modelData.percent) + "%"
                                color: glance.tint
                                font.bold: cell.active
                            }
                        }
                    }
                }
            }
        }
    }
}
