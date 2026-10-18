import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PlasmaExtras.Representation {
    id: full
    required property var monitor

    Layout.preferredWidth: Kirigami.Units.gridUnit * 22
    Layout.minimumHeight: content.implicitHeight

    ColumnLayout {
        id: content
        anchors.fill: parent
        spacing: Kirigami.Units.smallSpacing

        Kirigami.Heading {
            level: 4
            text: i18n("Sessions")
        }
        PlasmaComponents.Label {
            visible: !monitor.error && monitor.sessions.length === 0
            text: i18n("No running agent sessions")
            opacity: 0.7
        }
        PlasmaComponents.Label {
            visible: text !== ""
            text: monitor.error || monitor.focusError
            color: Kirigami.Theme.negativeTextColor
            wrapMode: Text.Wrap
            Layout.fillWidth: true
        }

        Repeater {
            model: monitor.sessions
            PlasmaComponents.ItemDelegate {
                Layout.fillWidth: true
                onClicked: monitor.focusSession(modelData.session_id)
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                QQC2.ToolTip.text: modelData.cwd + "\n"
                                   + i18n("Session started %1 ago", monitor.duration(monitor.now - modelData.started_at))

                contentItem: RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Rectangle {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small / 2
                        Layout.preferredHeight: width
                        radius: width / 2
                        color: monitor.statusColor(modelData.status)
                    }
                    ColumnLayout {
                        spacing: 0
                        Layout.fillWidth: true
                        PlasmaComponents.Label {
                            text: modelData.project
                            font.bold: true
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        PlasmaComponents.Label {
                            text: (monitor.agentNames[modelData.agent] || modelData.agent) + " · " + monitor.statusText(modelData)
                            font: Kirigami.Theme.smallFont
                            opacity: 0.7
                        }
                    }
                    PlasmaComponents.Label {
                        text: monitor.duration(monitor.now - modelData.started_at)
                        font: Kirigami.Theme.smallFont
                        opacity: 0.7
                    }
                }
            }
        }

        Kirigami.Heading {
            level: 4
            text: i18n("Usage")
            Layout.topMargin: Kirigami.Units.largeSpacing
        }

        Repeater {
            model: ["claude", "codex"]
            ColumnLayout {
                id: agentBox
                readonly property var u: monitor.usage[modelData]
                Layout.fillWidth: true
                spacing: 0

                RowLayout {
                    PlasmaComponents.Label {
                        text: monitor.agentNames[modelData]
                        font.bold: true
                        Layout.fillWidth: true
                    }
                    PlasmaComponents.Label {
                        text: !agentBox.u ? i18n("no data")
                                 : agentBox.u.updated_at ? i18n("as of %1 ago", monitor.duration(monitor.now - agentBox.u.updated_at)) : ""
                        font: Kirigami.Theme.smallFont
                        opacity: 0.7
                    }
                }

                Repeater {
                    model: agentBox.u ? [["five_hour", i18n("5 h")], ["seven_day", i18n("Week")]].filter(w => agentBox.u[w[0]]) : []
                    RowLayout {
                        readonly property var w: agentBox.u[modelData[0]]
                        spacing: Kirigami.Units.smallSpacing
                        PlasmaComponents.Label {
                            text: modelData[1]
                            Layout.preferredWidth: Kirigami.Units.gridUnit * 3
                        }
                        PlasmaComponents.ProgressBar {
                            from: 0
                            to: 100
                            value: w.used
                            Layout.fillWidth: true
                        }
                        PlasmaComponents.Label {
                            text: monitor.percent(w)
                            horizontalAlignment: Text.AlignRight
                            Layout.preferredWidth: Kirigami.Units.gridUnit * 2.5
                        }
                        PlasmaComponents.Label {
                            text: w.resets_at ? i18n("resets in %1", monitor.duration(w.resets_at - monitor.now)) : ""
                            font: Kirigami.Theme.smallFont
                            opacity: 0.7
                            Layout.preferredWidth: Kirigami.Units.gridUnit * 7
                        }
                    }
                }
            }
        }

        Item { Layout.fillHeight: true }
    }
}
