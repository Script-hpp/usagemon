import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

Item {
    id: compact

    readonly property bool horizontal: root.horizontal
    readonly property bool multi: root.shownItems.length > 1
    readonly property var single: root.shownItems.length === 1 ? root.shownItems[0] : null

    // Single item: session · week (or whichever two limits exist).
    readonly property var singleSession: single ? single.limits.find(l => l.kind === "session") || null : null
    readonly property var singleWeek: single ? single.limits.find(l => l.kind === "week") || null : null
    readonly property var singleFallback: single && !singleSession && !singleWeek && single.limits.length > 0
                                          ? single.limits[0] : null

    readonly property Item content: multi ? multiGrid : singleGrid

    Layout.preferredWidth: horizontal ? content.implicitWidth + Kirigami.Units.smallSpacing * 3
                                      : Kirigami.Units.iconSizes.medium
    Layout.preferredHeight: horizontal ? Kirigami.Units.iconSizes.medium
                                       : content.implicitHeight + Kirigami.Units.smallSpacing * 2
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

    // ---- several items: one icon + glance % each ----------------------------
    GridLayout {
        id: multiGrid
        visible: compact.multi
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
                readonly property var glance: item ? root.glanceLimit(item) : null
                readonly property bool active: index === root.activeIndex
                implicitWidth: cellRow.implicitWidth
                implicitHeight: cellRow.implicitHeight
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                // Click an item: show it; click the item already shown: close.
                onClicked: (mouse) => {
                    if (mouse.button === Qt.MiddleButton) { root.refresh(); return }
                    if (root.expanded && active) {
                        root.expanded = false
                    } else {
                        root.activeIndex = index
                        root.expanded = true
                    }
                }

                // Icon beside the number in a horizontal panel, above it in a vertical one.
                GridLayout {
                    id: cellRow
                    columns: compact.horizontal ? 2 : 1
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
                    }
                    PlasmaComponents3.Label {
                        text: cell.glance ? cell.glance.percent + "%"
                              : (cell.item && cell.item.error.length > 0 ? "!" : "…")
                        color: cell.glance ? root.limitColor(cell.glance.percent, cell.glance.severity)
                                           : Kirigami.Theme.disabledTextColor
                        font.bold: cell.active
                        Layout.alignment: Qt.AlignCenter
                    }
                }
            }
        }
    }

    // ---- one item: session · week -------------------------------------------
    GridLayout {
        id: singleGrid
        visible: !compact.multi
        anchors.centerIn: parent
        flow: compact.horizontal ? GridLayout.LeftToRight : GridLayout.TopToBottom
        columns: compact.horizontal ? 99 : 1
        rows: compact.horizontal ? 1 : 99
        columnSpacing: Kirigami.Units.smallSpacing
        rowSpacing: Kirigami.Units.smallSpacing / 2

        Image {
            visible: plasmoid.configuration.showPanelIcon && !!compact.single
            source: compact.single ? Qt.resolvedUrl("../icons/" + compact.single.icon) : ""
            sourceSize.width: Kirigami.Units.iconSizes.small
            sourceSize.height: Kirigami.Units.iconSizes.small
            Layout.alignment: Qt.AlignCenter
        }

        // Loading / error placeholder, only while there are no numbers yet.
        RowLayout {
            visible: !compact.single || !compact.single.hasData
            spacing: Kirigami.Units.smallSpacing / 2
            Layout.alignment: Qt.AlignCenter
            Kirigami.Icon {
                source: compact.single && compact.single.error.length > 0 ? "data-warning-symbolic" : "speedometer-symbolic"
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                color: root.usageColor
            }
            PlasmaComponents3.Label {
                visible: compact.horizontal
                text: compact.single && compact.single.error.length > 0 ? "!" : "…"
                color: root.usageColor
                font.bold: true
            }
        }

        LimitGlance {
            limitData: compact.singleSession || compact.singleFallback
            iconName: compact.singleSession ? "chronometer-symbolic" : "speedometer-symbolic"
        }

        PlasmaComponents3.Label {
            visible: compact.horizontal && !!compact.singleSession && !!compact.singleWeek
            text: "·"
            opacity: 0.45
        }

        LimitGlance {
            limitData: compact.singleWeek
            iconName: "view-calendar-week-symbolic"
        }
    }

    component LimitGlance: RowLayout {
        id: glance
        property var limitData: null
        property string iconName: ""
        property bool showIcon: compact.horizontal
        visible: !!limitData
        spacing: Kirigami.Units.smallSpacing / 2
        Layout.alignment: Qt.AlignCenter
        readonly property color tint: limitData ? root.limitColor(limitData.percent, limitData.severity)
                                                : Kirigami.Theme.disabledTextColor
        Kirigami.Icon {
            visible: glance.showIcon
            source: glance.iconName
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Kirigami.Units.iconSizes.small
            color: glance.tint
        }
        PlasmaComponents3.Label {
            text: (glance.limitData ? glance.limitData.percent : 0) + "%"
            color: glance.tint
            font.bold: true
        }
    }
}
