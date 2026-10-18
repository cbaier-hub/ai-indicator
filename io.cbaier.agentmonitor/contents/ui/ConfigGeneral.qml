import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.kquickcontrols as KQuickControls

KCM.SimpleKCM {
    property alias cfg_backend: backend.text
    property alias cfg_interval: interval.value
    property alias cfg_colorIdle: colorIdle.color
    property alias cfg_colorWaiting: colorWaiting.color
    property alias cfg_colorWorking: colorWorking.color

    Kirigami.FormLayout {
        QQC2.TextField {
            id: backend
            Kirigami.FormData.label: i18n("Backend command:")
        }
        QQC2.SpinBox {
            id: interval
            Kirigami.FormData.label: i18n("Update interval (s):")
            from: 1
            to: 60
        }
        KQuickControls.ColorButton {
            id: colorIdle
            Kirigami.FormData.label: i18n("Idle / done:")
        }
        KQuickControls.ColorButton {
            id: colorWaiting
            Kirigami.FormData.label: i18n("Waiting:")
        }
        KQuickControls.ColorButton {
            id: colorWorking
            Kirigami.FormData.label: i18n("Working:")
        }
    }
}
