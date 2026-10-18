# Agent-Monitor – Konzept für Plasmoid und Noctalia-Plugin

Arbeitstitel: **Agent-Monitor**
Stand: 09.10.2026
Ziel: Ein Panel-Widget für KDE Plasma 6 und für die Noctalia-Bar (Hyprland/Quickshell). Es zeigt an, welche KI-Agents (Claude Code, Codex) gerade laufen, welchen Status sie haben und wie viel vom Nutzungskontingent verbraucht ist.

---

## 1. Ziele und Abgrenzung

### Muss (MVP)

- Anzahl laufender Agent-Sitzungen in der Leiste anzeigen
- Je Sitzung anzeigen: Agent (Claude/Codex), Projektverzeichnis und Status
  - Status: *arbeitet*, *wartet auf Eingabe/Freigabe*, *fertig*, *Fehler/verwaist*
- Verbrauch anzeigen: 5-Stunden- und Wochenfenster für Claude und Codex, mit Reset-Zeitpunkt
- Klick auf eine Sitzung holt das zugehörige kitty-Fenster nach vorn
- Gleiche Datenbasis für beide Oberflächen

### Nicht im MVP

- Cloud-Agents (Claude Code im Web, Codex Cloud), da es keine lokalen Signale gibt
- Steuerung der Agents aus dem Widget heraus (Prompts senden, abbrechen)
- Exakte Kostenberechnung in Euro

---

## 2. Architektur

Ein gemeinsames Backend sammelt alle Daten. Die beiden Oberflächen sind nur Anzeigen.

```
┌────────────┐  Hooks / Statusline   ┌──────────────────────┐
│ Claude Code│ ────────────────────▶ │                      │
└────────────┘                        │  Statusverzeichnis   │
┌────────────┐  notify / Rollout-Logs│  $XDG_RUNTIME_DIR/   │
│   Codex    │ ────────────────────▶ │  agent-monitor/      │
└────────────┘                        └──────────┬───────────┘
                                                 │ liest
                                      ┌──────────▼───────────┐
                                      │  agent-monitor (CLI) │
                                      │  status --json       │
                                      │  watch  (JSON-Lines) │
                                      │  focus <id>          │
                                      └─────┬──────────┬─────┘
                                            │          │
                                 ┌──────────▼──┐  ┌────▼────────────┐
                                 │  Plasmoid   │  │ Noctalia-Plugin │
                                 │  (Plasma 6) │  │ (Quickshell)    │
                                 └─────────────┘  └─────────────────┘
```

### Warum ein eigenes Backend?

- Die Logik existiert nur einmal. Dazu gehören Codex-Logs parsen, verwaiste Sitzungen erkennen und Fenster einordnen.
- Das Backend ist ohne Desktop testbar (`agent-monitor status --json | jq`).
- Die QML-Teile bleiben klein. Plasma und Quickshell haben unterschiedliche APIs, deshalb soll dort möglichst wenig Logik liegen.
- Weitere Oberflächen sind später leicht möglich, z. B. Waybar, Tray-App oder kitty-Tab.

### Komponenten

| Komponente | Aufgabe | Technik (Vorschlag) |
|---|---|---|
| `agent-hook` | Wird von Claude-Hooks und Codex-`notify` aufgerufen und schreibt eine Statusdatei pro Sitzung | Bash + jq oder Python |
| `statusline.sh` | Claude-Statusline. Spiegelt `rate_limits` in eine Datei | Bash + jq |
| `agent-monitor` | Sammelt Status, Verbrauch und Fensterzuordnung. Liefert JSON und führt Aktionen aus | Python (Standardbibliothek) |
| Plasmoid | Anzeige unter Plasma 6 | QML, `PlasmoidItem` |
| Noctalia-Plugin | Anzeige in der Noctalia-Bar | QML, Quickshell |

---

## 3. Datenquellen

### 3.1 Claude Code – Sitzungsstatus über Hooks

Claude Code ruft bei Ereignissen ein Skript auf und übergibt JSON auf stdin. Das JSON enthält u. a. `session_id`, `cwd`, `hook_event_name` und `transcript_path`.

| Hook | Status im Monitor |
|---|---|
| `SessionStart` | `idle` (Sitzung offen) |
| `UserPromptSubmit` | `working` |
| `PreToolUse` / `PostToolUse` | `working` (+ letztes Tool) |
| `Notification` | `waiting` (Freigabe oder Eingabe nötig) |
| `Stop` | `done` |
| `SubagentStop` | optional: Zähler für Subagents |
| `SessionEnd` | Datei löschen |

Beispiel für `~/.claude/settings.json` (Skizze):

```json
{
  "hooks": {
    "SessionStart":     [{ "hooks": [{ "type": "command", "command": "agent-hook claude idle" }] }],
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "agent-hook claude working" }] }],
    "PreToolUse":       [{ "matcher": "*", "hooks": [{ "type": "command", "command": "agent-hook claude working" }] }],
    "Notification":     [{ "hooks": [{ "type": "command", "command": "agent-hook claude waiting" }] }],
    "Stop":             [{ "hooks": [{ "type": "command", "command": "agent-hook claude done" }] }],
    "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "agent-hook claude end" }] }]
  },
  "statusLine": { "type": "command", "command": "~/.claude/statusline.sh" }
}
```

### 3.2 Claude Code – Verbrauch über die Statusline

Bei Pro/Max-Abos bekommt das Statusline-Skript `rate_limits.five_hour` und `rate_limits.seven_day`, jeweils mit `used_percentage` und `resets_at` (Epoch-Sekunden). Diese Daten gibt es nur dort. Das Skript schreibt sie deshalb zusätzlich nach `~/.cache/agent-monitor/claude-usage.json`.

Optional für den Kontext pro Sitzung: `context_window.used_percentage` und `cost` aus derselben Eingabe.

### 3.3 Codex – Sitzungsstatus

- **`notify`** in `~/.codex/config.toml` ruft ein Programm auf, sobald ein Durchlauf fertig ist. Übergeben wird JSON mit u. a. `type: "agent-turn-complete"` und `cwd`. Das ergibt den Status `done`.
- **Prozesserkennung**: Läuft ein `codex`-Prozess, gilt die Sitzung als offen. Arbeitsverzeichnis per `/proc/<pid>/cwd`.
- **Rollout-Logs**: Wächst die jüngste Datei unter `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` gerade, gilt das als `working`.
- Neuere Codex-Versionen haben eventuell eigene Hooks. Das ist zu prüfen (siehe Abschnitt 7).

### 3.4 Codex – Verbrauch

Jeder API-Durchlauf schreibt ein `token_count`-Ereignis mit `rate_limits` ins Rollout-Log:

```json
{"type":"event_msg","payload":{"type":"token_count",
  "rate_limits":{
    "primary":  {"used_percent":14.0,"window_minutes":300,  "resets_at":1778786097},
    "secondary":{"used_percent":19.0,"window_minutes":10080,"resets_at":1779197553}}}}
```

Die Fenster werden über `window_minutes` zugeordnet (300 = 5 h, 10080 = Woche), nicht über `primary`/`secondary`. Gelesen wird nur das Ende der jüngsten Datei.

### 3.5 Fensterzuordnung (kitty)

Der Hook schreibt aus seiner Umgebung `KITTY_WINDOW_ID` und `KITTY_LISTEN_ON` mit. Damit kann das Backend das Fenster fokussieren:

```bash
kitten @ --to "$KITTY_LISTEN_ON" focus-window --match id:$KITTY_WINDOW_ID
```

Voraussetzung in `kitty.conf`:

```
allow_remote_control socket-only
listen_on unix:/tmp/kitty
```

Unter Hyprland zusätzlich, falls das Fenster auf einem anderen Workspace liegt:
`hyprctl dispatch focuswindow pid:<kitty-pid>`.

---

## 4. Datenmodell

### 4.1 Statusdatei pro Sitzung

Pfad: `$XDG_RUNTIME_DIR/agent-monitor/sessions/<agent>-<session_id>.json`
(tmpfs, wird beim Abmelden automatisch geleert)

```json
{
  "agent": "claude",
  "session_id": "3f2a…",
  "status": "waiting",
  "cwd": "/home/user/dev/notizblock",
  "project": "notizblock",
  "last_tool": "Bash",
  "pid": 12345,
  "kitty_window_id": 7,
  "kitty_listen_on": "unix:/tmp/kitty-4321",
  "started_at": 1791550000,
  "updated_at": 1791551234
}
```

Geschrieben wird atomar: erst in eine temporäre Datei, dann `mv`.

### 4.2 Ausgabe von `agent-monitor status --json`

```json
{
  "generated_at": 1791551240,
  "sessions": [ { "...": "wie oben, plus 'stale': false, 'age_s': 6" } ],
  "counts": { "total": 3, "working": 1, "waiting": 1, "done": 1 },
  "usage": {
    "claude": {
      "five_hour": { "used": 42.0, "resets_at": 1791560000 },
      "seven_day": { "used": 61.5, "resets_at": 1791900000 },
      "updated_at": 1791551100
    },
    "codex": {
      "five_hour": { "used": 14.0, "resets_at": 1791555000 },
      "seven_day": { "used": 19.0, "resets_at": 1791990000 },
      "updated_at": 1791549000
    }
  }
}
```

`agent-monitor watch` gibt bei jeder Änderung eine solche Zeile aus (JSON-Lines). So entfällt das Polling in der Oberfläche.

---

## 5. Plasmoid (KDE Plasma 6)

### Struktur

```
io.cbaier.agentmonitor/
├── metadata.json
└── contents/
    ├── config/
    │   ├── main.xml          # Konfigurationsschlüssel
    │   └── config.qml        # Seiten im Einstellungsdialog
    └── ui/
        ├── main.qml          # PlasmoidItem
        ├── CompactView.qml   # Darstellung im Panel
        ├── FullView.qml      # Popup mit Liste
        ├── SessionDelegate.qml
        ├── UsageBar.qml
        └── ConfigGeneral.qml
```


### Datenanbindung

- `Plasma5Support.DataSource` mit `engine: "executable"` ruft `agent-monitor status --json` auf (Intervall einstellbar, Standard 2 s).
- Alternative: dauerhafter Prozess mit `watch`. Unter Plasma ist das umständlicher, weil QML keinen direkten Prozess-Stream hat. Das wird erst nach dem MVP geprüft.
- Aktionen (`focus`, `open-cwd`) laufen ebenfalls über die `executable`-Engine.

### Darstellung

- **Kompakt (Panel):** Icon und Zahl der Sitzungen. Die Farbe richtet sich nach dem dringendsten Status (wartet > arbeitet > fertig). Darunter zwei dünne Verbrauchsbalken (Claude/Codex, 5 h).
- **Voll (Popup):**
  - Liste der Sitzungen: Agent-Icon, Projekt, Status-Chip, Laufzeit, letztes Tool
  - Abschnitt „Verbrauch": je Agent zwei Balken mit Reset-Countdown und Alter der Daten
  - Klick auf eine Zeile fokussiert das Fenster, Kontextmenü öffnet den Ordner
- **Tooltip:** Kurzfassung (z. B. „2 aktiv · 1 wartet · Claude 5h 42 %")

### Einstellungen

- Pfad zum Backend
- Abfrageintervall
- Warnschwellen in %
- Sichtbare Agents
- Kompaktmodus (Zahl / Balken / beides)
- Benachrichtigungen an/aus

### Installation

```bash
kpackagetool6 --type Plasma/Applet --install io.cbaier.agentmonitor
# Update:
kpackagetool6 --type Plasma/Applet --upgrade io.cbaier.agentmonitor
```

---

## 6. Noctalia-Plugin (Noctalia v5, Hyprland)

Noctalia v5 ist ein natives Shell ohne Quickshell. Plugins bestehen aus einem Manifest und **Luau**-Skripten, nicht aus QML
([Doku](https://docs.noctalia.dev/noctalia/plugins/development/)).

### Struktur

```
noctalia/agentmonitor/        # Plugin-ID cbaier/agentmonitor, Ordnername = Teil nach dem /
├── plugin.toml               # Metadaten, Einträge, Einstellungen (plugin_api = 32, ab Noctalia 5.2)
├── service.luau              # [[service]] poll: fragt das Backend ab
├── bar.luau                  # [[widget]] dots: Punkte in der Leiste
├── panel.luau                # [[panel]] panel: Sitzungen + Verbrauch
├── lib/format.luau           # gemeinsame Texte (Dauer, Status, Tooltip)
└── translations/{de,en}.json
```

Installationsort: `~/.local/share/noctalia/plugins/agentmonitor` (Symlink per `install.sh`). Dieser Ordner hat Vorrang
vor allen Plugin-Quellen, Änderungen an `.luau`-Dateien werden sofort neu geladen.

### Datenanbindung

- Der Service ruft alle `interval` Sekunden `noctalia.runAsync({backend, "status", "--json"}, cb)` auf und
  veröffentlicht das Ergebnis per `noctalia.state.set("agentmonitor.state", …)`. So gibt es nur einen Abfrageprozess,
  auch bei mehreren Leisten.
- Widget und Panel lesen den Zustand über `noctalia.state.watch`.
- Einstellungen (Backend-Pfad, Intervall, drei Farben) sind Plugin-Einstellungen in `plugin.toml` und werden unter
  **Einstellungen → Plugins** bearbeitet.

### Darstellung

- **Bar:** eine Reihe `ui.box`-Punkte (`ui.column` bei senkrechter Leiste), ohne Sitzung ein Hohlpunkt (rot bei
  Backend-Fehler). Klick → `noctalia.togglePanel("cbaier/agentmonitor:panel")`. Tooltip per `barWidget.setTooltip`.
- **Panel:** Sitzungsliste (Klick → `agent-monitor focus <id>`, Fehler im Panel, Pfad als Tooltip) und je Agent zwei
  `ui.progress`-Balken mit Reset-Zeit und Datenalter.
- **Fokus unter Hyprland:** `agent-monitor focus` ruft nach `kitten @ focus-window` noch
  `hyprctl dispatch 'hl.dsp.focus({ window = "pid:<kitty>" })'` auf (Lua-Konfiguration ab 0.55, sonst
  `focuswindow pid:<kitty>`).

### IPC (für Tastenkürzel)

```bash
noctalia msg panel-toggle cbaier/agentmonitor:panel
```

Ein „zum nächsten wartenden Agent springen“ folgt in Phase 4 (über `onIpc` oder einen Shortcut-Eintrag).

---

## 7. Zu klärende Fragen

### Umfang und Bedienung

1. Welche Agents sollen unterstützt werden: nur Claude Code und Codex oder von Anfang an erweiterbar (Gemini CLI, opencode, aider)?
2. Was gilt als „aktiv": nur *arbeitet* oder jede offene Sitzung?
3. Was zeigt die Bar mindestens: nur die Zahl, Zahl und Statusfarbe oder zusätzlich die Verbrauchsbalken?
4. Sollen beendete Sitzungen noch eine Weile sichtbar bleiben (z. B. 10 min als „fertig")?
5. Sollen Projektpfade und Tool-Namen im Panel erscheinen? Das ist relevant bei Bildschirmfreigabe.

### Technik

6. Welche Sprache für das Backend: Python (Standardbibliothek, keine Abhängigkeiten), Go (eine Binärdatei) oder Bash + jq?
7. Polling oder inotify (`watch`-Modus)? Für das Plasmoid zunächst Polling, für Noctalia direkt `watch`?
8. Läuft das Backend als dauerhafter systemd-User-Dienst oder wird es pro Abfrage gestartet?
9. Wird nur kitty unterstützt oder auch andere Terminals (Konsole, ghostty, foot)? Davon hängt die Fokus-Funktion ab.
10. Welche Noctalia-Version ist das Ziel? Die Doku hat einen v4- und einen Legacy-Zweig, die Plugin-API kann sich unterscheiden.
11. Welche Plasma-Version ist das Ziel (6.x)? Wird X11 noch unterstützt oder nur Wayland?
12. Hat die installierte Codex-Version eigene Hooks über `notify` hinaus? Das würde die Statuserkennung deutlich verbessern.

### Verbrauch

13. Welche Pläne sind im Einsatz (Claude Pro/Max, ChatGPT Plus/Pro)? Mit API-Keys gibt es keine Rate-Limit-Fenster.
14. Gibt es mehrere Konten pro Tool, die getrennt angezeigt werden sollen?
15. Soll zusätzlich ein Token-/Kostenverlauf aus den Transkripten berechnet werden (wie `ccusage`) oder reichen die Prozentwerte?

### Verteilung

16. Wo werden die Pakete veröffentlicht: eigenes Git-Repo, KDE Store, Noctalia-Plugin-Registry?
17. Unter welcher Lizenz (MIT, GPL)?
18. Welche Sprachen: nur Deutsch oder Deutsch + Englisch?

---

## 8. Mögliche Probleme und Risiken

| Problem | Auswirkung | Gegenmaßnahme |
|---|---|---|
| **Verwaiste Sitzungen**: Absturz, `kill -9` oder geschlossenes Fenster ohne `SessionEnd` | Geister-Einträge im Widget | PID prüfen (`/proc/<pid>`), Alter von `updated_at` und Transkript-Datei prüfen. Danach Markierung als „verwaist" und automatisches Aufräumen |
| **Falsche PID**: Hooks laufen über eine Zwischen-Shell, `$PPID` ist nicht der Agent-Prozess | Verwaist-Erkennung schlägt fehl | Prozessbaum aufwärts nach `claude`/`codex` durchsuchen und Ergebnis pro Sitzung zwischenspeichern |
| **Hook-Latenz**: Hooks laufen synchron, ein langsames Skript bremst den Agent | Spürbar trägere Agents | Hook minimal halten (eine Datei schreiben, kein Python-Start bei jedem `PreToolUse`), notfalls im Hintergrund ausführen |
| **Gleichzeitige Schreibzugriffe** | Kaputtes JSON | Atomar schreiben (temp + `mv`), Leser toleriert Fehler und versucht es erneut |
| **`rate_limits` fehlt** | Kein Claude-Verbrauch sichtbar | Feld war in v2.1.96 zeitweise weg, bei API-Keys gibt es es gar nicht. Letzten bekannten Wert mit Altersangabe zeigen, sonst „unbekannt" |
| **Veraltete Verbrauchsdaten**: Werte stammen aus der letzten aktiven Sitzung | Anzeige wirkt aktuell, ist es aber nicht | Alter immer anzeigen, nach Ablauf von `resets_at` auf 0 % setzen und als „geschätzt" markieren |
| **Codex-Fenster wechseln Slots** | Werte vertauscht | Zuordnung nur über `window_minutes` |
| **Große Rollout-Dateien** | Langsames Parsen | Nur das Dateiende lesen (`seek` von hinten) |
| **Codex-Status grob**: `notify` meldet nur „fertig" | *wartet auf Freigabe* nicht erkennbar | Heuristik über Log-Ereignisse (Freigabe-Anfrage im Rollout?), später Codex-Hooks nutzen |
| **Plasma-QML liest keine lokalen Dateien per XHR** (ohne `QML_XHR_ALLOW_FILE_READ`) | Direktes Einlesen scheitert | Daten nur über das Backend und die `executable`-Engine holen |
| **Noctalia-API ändert sich** | Plugin bricht nach Update | Logik im Backend, QML minimal, Mindestversion im Manifest festlegen |
| **kitty-Fokus scheitert**: Remote-Control aus oder falscher Socket | Klick ohne Wirkung | `KITTY_LISTEN_ON` pro Sitzung speichern, Fallback per `hyprctl`/KWin-Skript, Fehlermeldung im Widget |
| **Fokus unter Plasma Wayland**: Fremdprogramme dürfen nicht einfach Fenster aktivieren | Fenster blinkt nur in der Taskleiste | `kitten @ focus-window` läuft innerhalb von kitty und ist meist erlaubt. Sonst KWin-Skript per D-Bus |
| **Agents in tmux/SSH/Containern** | `KITTY_WINDOW_ID` fehlt oder ist falsch, Statusdateien liegen woanders | tmux-Pane-ID zusätzlich speichern. Remote-Sitzungen erst nach dem MVP (siehe 9.4) |
| **Datenschutz**: Pfade und Projektnamen im Panel | Sichtbar bei Bildschirmfreigabe | Option „Projektnamen ausblenden", bei Freigabe automatisch (Noctalia hat einen Privacy-Indikator als Beispiel-Plugin) |
| **Datenformate sind inoffiziell**: Rollout-Logs und Statusline-JSON sind keine stabile API | Bricht bei Updates | Adapter pro Datenquelle, Versionsprüfung, Tests mit Beispieldateien |

---

## 9. Zusätzliche Funktionen (Ideen)

### 9.1 Status und Benachrichtigung

- Desktop-Benachrichtigung, wenn ein Agent auf Freigabe wartet oder fertig ist (nur wenn sein Fenster nicht fokussiert ist)
- Optionaler Ton pro Ereignis
- „Nicht stören"-Modus: nur zählen, nicht benachrichtigen
- Warnung bei langen Tool-Läufen (z. B. `Bash` seit über 10 min)
- Erinnerung, wenn eine Sitzung lange auf Eingabe wartet

### 9.2 Navigation

- Tastenkürzel „zum nächsten wartenden Agent springen"
- Neue Agent-Sitzung im gewählten Projektordner starten (kitty-Tab oder -Fenster)
- Projektordner im Dateimanager oder Editor öffnen
- Zuletzt verwendete Projekte als Schnellstart-Liste
- Noctalia: Launcher-Provider `>agent`, der laufende Sitzungen und Projekte durchsuchbar macht

### 9.3 Verbrauch

- **Tempo-Anzeige**: Verbrauch im Verhältnis zur verstrichenen Zeit im Fenster („42 % bei 30 % Zeit → zu schnell")
- Prognose, wann das Limit erreicht wird
- Verlauf als Sparkline (letzte 7 Tage)
- Token- und Kostenschätzung pro Sitzung und Projekt aus den Transkripten
- Kontextfüllstand pro Claude-Sitzung (`context_window.used_percentage`)
- Benachrichtigung bei 80 % / 95 % und beim Reset („Claude wieder frei")
- Wochenbericht: Nutzung pro Projekt und Agent

### 9.4 Erweiterungen

- Weitere Agents über Adapter (Gemini CLI, opencode, aider)
- Subagents von Claude als Unterpunkte anzeigen
- Git-Branch und Anzahl geänderter Dateien je Projekt
- Mehrere Rechner zusammenführen: Statusdateien per SSH/HTTP an einen zentralen Server melden, Widget zeigt alle Rechner
- Desktop-Widget-Variante (Noctalia `DesktopWidget.qml`, Plasma-Desktop-Applet)
- Control-Center-Button in Noctalia
- kitty-Integration: Tab-Titel oder Fenster-Logo je Status setzen (`kitten @ set-tab-title`, `set-window-logo`)
- Export der Statusdaten für Waybar oder andere Bars (gleiche JSON-Schnittstelle)
- D-Bus-Schnittstelle des Backends für andere Programme

---

## 10. Umsetzungsplan

| Phase | Inhalt | Ergebnis |
|---|---|---|
| **0 – Prüfen** | Offene Fragen klären, Hook-JSON und Rollout-Format mit den installierten Versionen ansehen | Beispieldateien für Tests |
| **1 – Backend** | `agent-hook`, `statusline.sh`, `agent-monitor status/watch/focus`, Verwaist-Erkennung | Funktioniert im Terminal mit `jq` |
| **2 – Plasmoid MVP** | Kompaktansicht, Popup mit Liste und Verbrauch, Fokus per Klick | Nutzbar unter Kubuntu |
| **3 – Noctalia MVP** | BarWidget, Panel, Main mit `watch`, Einstellungen | Nutzbar unter Hyprland |
| **4 – Komfort** | Benachrichtigungen, Tempo-Anzeige, IPC-Tastenkürzel, Einstellungen ausbauen | — |
| **5 – Erweiterungen** | Weitere Agents, Verlauf, mehrere Rechner | — |

### Tests

- Backend: Unit-Tests mit Beispiel-JSON (Hook-Eingaben, Rollout-Ausschnitte, Statusline-Eingabe ohne `rate_limits`)
- Plasmoid: `plasmoidviewer -a io.cbaier.agentmonitor`
- Noctalia: Plugin in der Entwicklungsumgebung laden, Logs über `Logger` prüfen

---

## 11. Quellen

- Noctalia Plugin-Übersicht: https://docs.noctalia.dev/v4/development/plugins/overview/
- Claude-Code-Statusline mit `rate_limits`: https://wmedia.es/en/tips/claude-code-usage-limit-status-line
- Fehlendes `rate_limits` in v2.1.96: https://github.com/anthropics/claude-code/issues/45133
- Codex-Rollout-Logs und Fensterzuordnung: https://github.com/m4fn3/Codex-Usage-Tracker
