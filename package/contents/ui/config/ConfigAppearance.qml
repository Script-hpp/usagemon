import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_widePopup: widePopupCheck.checked
    property alias cfg_showRemaining: showRemainingCombo.remaining
    property alias cfg_showTimeMarker: showTimeMarkerCheck.checked
    property alias cfg_showPanelIcon: showPanelIconCheck.checked
    property alias cfg_showPopupIcon: showPopupIconCheck.checked
    property alias cfg_panelWindowIcons: panelWindowIconsCheck.checked
    property alias cfg_warnThreshold: warnThresholdSpin.value
    property alias cfg_criticalThreshold: criticalThresholdSpin.value
    property alias cfg_notificationsEnabled: notifyCheck.checked
    property alias cfg_notifyThreshold: notifyThresholdSpin.value

    Kirigami.FormLayout {
        QQC2.ComboBox {
            id: showRemainingCombo
            // Stored as a bool; the combo just names both choices.
            property bool remaining: false
            Kirigami.FormData.label: i18n("Show percentages as:")
            model: [i18n("Used"), i18n("Remaining")]
            currentIndex: remaining ? 1 : 0
            onActivated: index => { remaining = index === 1 }
        }

        QQC2.Label {
            text: i18n("Colors, thresholds and notifications always refer to the used share.")
            font: Kirigami.Theme.smallFont
            color: Kirigami.Theme.disabledTextColor
            wrapMode: Text.WordWrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 20
        }

        QQC2.CheckBox {
            id: widePopupCheck
            Kirigami.FormData.label: i18n("Popup:")
            text: i18n("Wider layout (show full reset time)")
        }

        QQC2.CheckBox {
            id: showTimeMarkerCheck
            text: i18n("Mark the time until reset on the bars")
            QQC2.ToolTip.text: i18n("A line on each bar shows how much of the limit's time window has passed (or is left, when showing remaining percentages), to compare with your usage")
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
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

        QQC2.CheckBox {
            id: panelWindowIconsCheck
            Kirigami.FormData.label: i18n("Panel:")
            text: i18n("Show a 5-hour / week icon before each number")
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
}
