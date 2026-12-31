import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami

Item {
    id: compact

    readonly property bool horizontal: root.horizontal
    readonly property bool multi: root.shownItems.length > 1

    // Length of the readout along the panel. In auto compact mode the active
    // item is longer than the others, and by a different amount per item, so
    // reserve room for the longest case: switching must not resize the widget.
    readonly property real contentLength: {
        const current = horizontal ? grid.implicitWidth : grid.implicitHeight
        if (!sizers.active || !sizers.item) return current
        const spacing = horizontal ? grid.columnSpacing : grid.rowSpacing
        let total = 0, extra = 0
        for (let i = 0; i < sizers.item.count; i++) {
            const s = sizers.item.itemAt(i)
            if (!s) return current
            total += s.inactiveLength + (i > 0 ? spacing : 0)
            extra = Math.max(extra, s.activeLength - s.inactiveLength)
        }
        return total + extra
    }

    Layout.preferredWidth: horizontal ? contentLength + Kirigami.Units.smallSpacing * 3
                                      : Kirigami.Units.iconSizes.medium
    Layout.preferredHeight: horizontal ? Kirigami.Units.iconSizes.medium
                                       : contentLength + Kirigami.Units.smallSpacing * 2
    // Only the panel's own direction is a hard minimum, so thin panels fit.
    Layout.minimumWidth: horizontal ? Layout.preferredWidth : 0
    Layout.minimumHeight: horizontal ? 0 : Layout.preferredHeight

    // Invisible copies of every item in both states, only there to be measured.
    Loader {
        id: sizers
        active: root.autoCompact && compact.multi
        opacity: 0
        enabled: false
        sourceComponent: Item {
            property alias count: sizerRepeater.count
            function itemAt(i) { return sizerRepeater.itemAt(i) }

            Repeater {
                id: sizerRepeater
                model: root.shownItems.length
                delegate: Item {
                    id: sizer
                    required property int index
                    readonly property real activeLength: compact.horizontal ? on.implicitWidth : on.implicitHeight
                    readonly property real inactiveLength: compact.horizontal ? off.implicitWidth : off.implicitHeight
                    PanelItem { id: on; item: root.shownItems[sizer.index]; active: true; horizontal: compact.horizontal }
                    PanelItem { id: off; item: root.shownItems[sizer.index]; active: false; horizontal: compact.horizontal }
                }
            }
        }
    }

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
                implicitWidth: readout.implicitWidth
                implicitHeight: readout.implicitHeight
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

                PanelItem {
                    id: readout
                    item: cell.item
                    active: cell.active
                    horizontal: compact.horizontal
                }
            }
        }
    }
}
