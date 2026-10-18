import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    property var sessions: []
    property var usage: ({})
    property string error: ""       // backend failed or returned garbage
    property string focusError: ""
    property real now: Date.now() / 1000

    readonly property string statusCmd: Plasmoid.configuration.backend + " status --json"
    readonly property var agentNames: ({ claude: "Claude", codex: "Codex" })
    // No sessions: hide the widget (system tray: hidden section). A backend error stays visible as a red dot.
    readonly property bool empty: sessions.length === 0 && !error

    Plasmoid.status: empty ? PlasmaCore.Types.HiddenStatus : PlasmaCore.Types.ActiveStatus

    function statusColor(status) {
        if (status === "waiting") return Plasmoid.configuration.colorWaiting
        if (status === "working") return Plasmoid.configuration.colorWorking
        return Plasmoid.configuration.colorIdle
    }

    function duration(sec) {
        sec = Math.max(0, Math.round(sec))
        if (sec < 60) return i18n("%1 s", sec)
        const m = Math.floor(sec / 60)
        if (m < 60) return i18n("%1 min", m)
        const h = Math.floor(m / 60)
        if (h < 24) return i18n("%1 h %2 min", h, m % 60)
        return i18n("%1 d %2 h", Math.floor(h / 24), h % 24)
    }

    function statusText(s) {
        const d = duration(now - s.status_since)
        if (s.status === "working") return i18n("working for %1", d)
        if (s.status === "waiting") return i18n("waiting for %1", d)
        if (s.status === "done") return i18n("done %1 ago", d)
        return i18n("idle for %1", d)
    }

    function percent(w) {
        return (w.estimated ? "≈" : "") + i18n("%1 %", Math.round(w.used))
    }

    function focusSession(id) {
        focusError = ""
        exec.connectSource(Plasmoid.configuration.backend + " focus '" + id.replace(/'/g, "") + "'")
    }

    function summary() {
        if (error) return error
        const lines = []
        const waiting = sessions.filter(s => s.status === "waiting").length
        const working = sessions.filter(s => s.status === "working").length
        lines.push(sessions.length === 0 ? i18n("No sessions")
                   : [i18np("1 session", "%1 sessions", sessions.length),
                      waiting ? i18n("%1 waiting", waiting) : "",
                      working ? i18n("%1 working", working) : ""].filter(x => x).join(" · "))
        for (const agent of ["claude", "codex"]) {
            const u = usage[agent]
            if (u && u.five_hour && u.seven_day)
                lines.push(i18n("%1: 5 h %2 · week %3", agentNames[agent], percent(u.five_hour), percent(u.seven_day)))
        }
        return lines.join("\n")
    }

    toolTipMainText: i18n("Agent Monitor")
    toolTipSubText: summary()
    toolTipTextFormat: Text.PlainText

    P5Support.DataSource {
        id: exec
        engine: "executable"
        onNewData: (source, data) => {
            disconnectSource(source)
            const out = data["stdout"], err = (data["stderr"] || "").trim()
            if (source !== root.statusCmd) {  // focus
                if (data["exit code"] === 0) root.expanded = false
                else root.focusError = err || i18n("Focusing the window failed")
                return
            }
            try {
                const state = JSON.parse(out)
                root.sessions = state.sessions
                root.usage = state.usage
                root.error = ""
            } catch (e) {
                root.error = err || i18n("Backend failed: %1", root.statusCmd)
            }
            root.now = Date.now() / 1000
        }
    }

    Timer {
        interval: Plasmoid.configuration.interval * 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: exec.connectSource(root.statusCmd)
    }

    onExpandedChanged: if (root.expanded) focusError = ""

    compactRepresentation: MouseArea {
        readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
        readonly property int dot: Math.max(6, Math.round((vertical ? width : height) * 0.35))

        Layout.minimumWidth: root.empty ? 0 : vertical ? -1 : dots.implicitWidth + dot
        Layout.minimumHeight: root.empty ? 0 : vertical ? dots.implicitHeight + dot : -1
        // ponytail: a panel ignores HiddenStatus, so collapse to zero size; the empty widget is then only reachable in edit mode via the panel's widget list
        Layout.maximumWidth: root.empty && !vertical ? 0 : Infinity
        Layout.maximumHeight: root.empty && vertical ? 0 : Infinity
        visible: !root.empty
        onClicked: root.expanded = !root.expanded

        Grid {
            id: dots
            anchors.centerIn: parent
            rows: parent.vertical ? 0 : 1
            columns: parent.vertical ? 1 : 0
            spacing: Math.round(parent.dot / 2)

            Repeater {
                // Backend error without sessions: one hollow red dot keeps the widget clickable.
                model: root.sessions.length ? root.sessions : [null]
                Rectangle {
                    width: dots.parent.dot
                    height: width
                    radius: width / 2
                    color: modelData ? root.statusColor(modelData.status) : "transparent"
                    border.width: modelData ? 0 : 1
                    border.color: Kirigami.Theme.negativeTextColor
                }
            }
        }
    }

    fullRepresentation: FullRepresentation {
        monitor: root
    }
}
