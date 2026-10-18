# Agent-Monitor – Todo

Stand: 18.10.2026 · Grundlage: [agent-monitor-konzept.md](agent-monitor-konzept.md)

## Entscheidungen

| Thema | Entscheidung |
|---|---|
| Agents | Nur Claude Code und Codex. Erweiterbar über das JSON-Format (`agent`-Feld), keine Adapter-Klassen |
| Leiste | Ein Punkt pro Sitzung, sortiert nach `started_at`. Keine Gesamtzahl, kein Verbrauch |
| Farben | 🟢 `idle`/`done` · 🟡 `waiting` · 🔴 `working` (einstellbar) |
| Verwaiste Sitzungen | Nie anzeigen. Das Backend löscht die Statusdatei, sobald der Agent-Prozess fehlt |
| Beendete Sitzungen | Verschwinden sofort (`SessionEnd` löscht die Datei) |
| Popup pro Sitzung | Agent-Icon, Projektname, Laufzeit, „wartet/fertig seit …“. Voller Pfad nur im Tooltip |
| Verbrauch | Nur im Popup bzw. Tooltip: 5 h + Woche je Agent, Reset-Zeit, Alter der Daten |
| Sprache | Hook: Bash + jq. Backend: Python 3, nur Standardbibliothek |
| Datenanbindung | Polling alle 2 s per `agent-monitor status --json`, in beiden Oberflächen. Kein Dienst, kein `watch` |
| Terminal | Nur kitty, ohne tmux. Fokus per `kitten @ focus-window` |
| Codex-Status | Über die eigenen Codex-Hooks (inkl. `PermissionRequest`), nicht über `notify` oder Logs |
| Codex-Verbrauch | `rate_limits` aus dem Ende des jüngsten Rollout-Logs, Zuordnung über `window_minutes` |
| Claude-Verbrauch | Wrapper um `ccstatusline`: zweigt `rate_limits` in eine Cache-Datei ab, Anzeige unverändert |
| Konten / Pläne | Je ein Konto: Claude Pro, ChatGPT Plus |
| Kostenverlauf | Nicht im MVP |
| Noctalia | Phase 3, Zielversion v5 (natives Shell, Plugins in **Luau** statt QML), Test auf einem anderen Rechner (Annahme: dort ebenfalls kitty) |
| Verteilung | Privates Git-Repo mit `install.sh` |
| Lizenz | MIT |
| UI-Sprache | Deutsch + Englisch nach Systemsprache. Texte im Code auf Englisch |

## Phase 0 – Prüfen und einrichten

- [x] `git init`, MIT-`LICENSE`, `.gitignore`
- [x] Hook-Eingaben mitschneiden: `tools/hook-dump.sh` ist für alle Ereignisse eingetragen und schreibt nach `.capture/` (gitignored). Bereinigte Beispiele (ohne Prompts und Tool-Ein-/Ausgaben) liegen in `tests/fixtures/`
  - [x] Claude: Felder in `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `Notification`, `PermissionRequest`, `Stop`, `SessionEnd`
  - [x] Claude: Wann kommt `Notification` und wann `PermissionRequest`? → s. Statuszuordnung
  - [x] Codex: Format laut Doku geklärt (s. Erkenntnisse), Dump-Hooks in `~/.codex/hooks.json` eingetragen
  - [x] Codex: Hooks freigegeben, Testsitzung mitgeschnitten (`SessionStart`, `UserPromptSubmit`, `Pre/PostToolUse`, `Stop`)
  - [x] Codex: `PermissionRequest` mitgeschnitten. `SessionEnd` kommt beim Beenden der TUI **nicht** (der Thread lebt im Daemon weiter)
- [x] Statusline-Eingabe mit `rate_limits` mitschneiden (Claude Pro)
- [x] Rollout-Ausschnitt mit `token_count` als Fixture gesichert (`tests/fixtures/rollout-tail.jsonl`)
- [x] Prozessbaum Claude: Hook → `sh` → `claude`. Zusätzlich ist `CLAUDE_PID` gesetzt
- [x] Prozessbaum Codex geprüft: Hooks laufen im App-Server-Daemon (s. Erkenntnisse)
- [x] Codex-Zuordnung Sitzung → TUI-Prozess: über `cwd`. Zwei Codex-Sitzungen im selben Ordner sind nicht unterscheidbar (bekannte Grenze)
- [x] kitty: `allow_remote_control socket-only` und `listen_on unix:/tmp/kitty` in `kitty.conf` eingetragen (Backup: `kitty.conf.bak-agent-monitor`)
- [x] kitty neu gestartet: `KITTY_LISTEN_ON=unix:/tmp/kitty-<pid>` (eine Instanz pro OS-Fenster), `kitten @ focus-window --match id:<n>` funktioniert
- [x] Noctalia v5: Plugin-API geprüft (s. Erkenntnisse)
- [x] Konzept §6 auf Noctalia v5 (Luau) umschreiben

### Statuszuordnung (aus den Mitschnitten)

| Ereignis | Claude | Codex |
|---|---|---|
| `SessionStart` | `idle` (`source`: `startup`/`resume`, bei `resume` gleiche `session_id`) | `idle` |
| `UserPromptSubmit`, `PreToolUse`, `PostToolUse` | `working` | `working` |
| `PermissionRequest` | `waiting` (kommt sofort, `Notification` mit `permission_prompt` folgt ~6 s später) | `waiting` |
| `PreToolUse` mit `AskUserQuestion` | `waiting` | – |
| `Notification` | ignorieren (doppelt zu `PermissionRequest`; `idle_prompt` nach 60 s soll `done` nicht gelb färben) | – |
| `Stop` | `done` | `done` |
| `Interrupt` | – | `done` |
| `SubagentStop` | ignorieren (kommt auch ~2 s *nach* `Stop` der Hauptsitzung) | – |
| `SessionEnd` | Datei löschen (`reason`: `prompt_input_exit`, `other` z. B. beim Schließen von kitty) | kommt nicht → Ende = TUI-Prozess weg |

Nach einer Freigabe gibt es kein eigenes Ereignis. Erst das nächste `PostToolUse` setzt den Status wieder auf `working`.

### Erkenntnisse

- **Claude:** Hooks erhalten `session_id`, `cwd`, `transcript_path`, `permission_mode`, `hook_event_name`. In der Hook-Umgebung stehen `CLAUDE_PID`, `KITTY_WINDOW_ID` und `KITTY_PID`. `KITTY_LISTEN_ON` fehlt, bis kitty mit `listen_on` neu gestartet ist.
- **Claude-Statusline:** `rate_limits.five_hour` / `seven_day` mit `used_percentage` und `resets_at`, dazu `context_window.used_percentage`. Original-Konfiguration gesichert: `~/.claude/settings.json.bak-agent-monitor`.
- **Codex-Hooks** ([Doku](https://learn.chatgpt.com/docs/hooks.md)): Format wie bei Claude, in `~/.codex/hooks.json` oder als `[hooks]` in `config.toml`. Ereignisse: `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `Stop`, `Interrupt`, `SessionEnd`, Subagent- und Compact-Ereignisse. Kein `Notification`. „Wartet“ = `PermissionRequest`. `SessionEnd` hat ein Timeout von 1–3 s. Hooks laufen erst nach Freigabe per `/hooks`, die an den Hash der Definition gebunden ist. Jede Änderung an den Hooks erfordert also eine neue Freigabe.
- **Codex-Prozessmodell (wichtig):** Ab 0.163 startet die TUI einen gemeinsamen Daemon `codex app-server --managed-daemon` (Elternprozess: systemd). **Hooks laufen in diesem Daemon**, `$PPID` ist also der Daemon und nicht die Sitzung. Seine Umgebung (`KITTY_WINDOW_ID`, `KITTY_LISTEN_ON`) stammt aus dem Terminal, das ihn *zuerst* gestartet hat, und ist für alle späteren Sitzungen falsch. Der Daemon überlebt geschlossene Fenster. Folge: Bei Codex sind PID und kitty-Daten aus dem Hook unbrauchbar. Das Backend muss den TUI-Prozess selbst finden (`/proc/*/exe` = `…/vendor/…/bin/codex`, mit tty, `cwd` = Hook-`cwd`), aus dessen `/proc/<pid>/environ` die kitty-Variablen lesen und dessen Lebenszeichen prüfen. Die TUI-Hierarchie ist `nu → node …/bin/codex → codex (native)`.
- **Codex-`SessionStart` kommt erst mit dem ersten Prompt** (der Thread wird erst dann angelegt). Das Backend meldet eine laufende TUI ohne Sitzungsdatei deshalb als `idle`-Platzhalter (`session_id` = `pid-<pid>`).
- **Codex-Verbrauch:** Das Rollout-Log enthält `rate_limits.primary/secondary` mit `used_percent`, `window_minutes` und `resets_at` (Plan `plus`).
- **Noctalia v5** ([Doku](https://docs.noctalia.dev/noctalia/plugins/development/)): kein Quickshell/QML mehr. Ein Plugin besteht aus `plugin.toml` und Luau-Skripten. Verfügbar sind `noctalia.runAsync({argv}, cb)` (stdout), `noctalia.json.decode`, `noctalia.setUpdateInterval(ms)` für Polling, `barWidget.render(ui.row{…})` für die Punkte (`ui.box` mit `fill`), `[[panel]]` + `panel.render` für das Popup, `noctalia.tr()` mit `translations/<lang>.json`. Polling über `agent-monitor status --json` passt direkt.

## Phase 1 – Backend

Code in `backend/`, Installation per `./install.sh` (Symlinks nach `~/.local/bin`, Hooks in `~/.claude/settings.json` und `~/.codex/hooks.json`, idempotent, Backups als `*.bak`).

- [x] `agent-hook <claude|codex>` (Bash + jq): Status aus `hook_event_name` laut Statuszuordnung, eine Datei pro Sitzung, atomar, ~10 ms, immer Exit 0 ohne Ausgabe
  - [x] `started_at` beim ersten Schreiben, `status_since` nur bei Statuswechsel, `SessionEnd` löscht
  - [x] Claude: `pid` aus `CLAUDE_PID`, kitty-Daten aus der Umgebung. Codex: `null` (Daemon), das Backend löst sie auf
- [x] `agent-monitor-statusline <Befehl…>`: spiegelt `rate_limits` nach `~/.cache/agent-monitor/claude-usage.json`, reicht stdin an den Befehl weiter (`install.sh` setzt ihn vor die bestehende Statusline)
- [x] `agent-monitor` (`backend/agent_monitor.py`, ~30 ms pro Aufruf)
  - [x] `status [--json]`, Sitzungen sortiert nach `started_at`, defekte Dateien werden übersprungen
  - [x] Claude tot (`/proc/<pid>/comm` ≠ `claude`) → Datei löschen
  - [x] Codex: TUI-Prozesse (comm `codex` mit tty) per `cwd` zuordnen (neueste Sitzung ↔ neueste TUI), übrige Sitzungen löschen, kitty-Daten aus `/proc/<pid>/environ`
  - [x] Verbrauch Claude aus dem Cache, Codex aus den letzten 1 MiB der jüngsten Rollout-Logs (Zuordnung über `window_minutes`). Nach `resets_at`: 0 %, `estimated: true`
  - [x] `focus <session_id>`: `kitten @ focus-window`, bei Fehler Exit 1 + Meldung
- [x] Tests: `python3 -m unittest discover -s tests` (Hook-Lebenszyklus, `status_since`, Codex-Daemon-Umgebung, Statusline, tote PID, Codex-Zuordnung, vertauschte Fenster, Reset)
- [x] `install.sh`, installiert und live geprüft (Claude-Sitzung + Verbrauch, Fokus-Klick)
- [x] Live-Test Codex: Hooks per `/hooks` neu freigeben, Sitzung erscheint mit richtigem kitty-Fenster, verschwindet nach `/quit`
- [x] Live-Test Claude: zwei Sitzungen in verschiedenen kitty-Fenstern, Fokus wechselt korrekt; Fenster schließen → Sitzung verschwindet

## Phase 2 – Plasmoid (Plasma 6.6, Wayland)

- [x] Paket `io.cbaier.agentmonitor` mit `metadata.json` (Lizenz MIT)
- [x] `Plasma5Support.DataSource` (`executable`) ruft alle 2 s `agent-monitor status --json` auf
- [x] Kompaktansicht: eine Reihe farbiger Punkte, auch für vertikale Panels, ohne Sitzung ausgeblendet (`HiddenStatus` im Systemabschnitt, im Panel Breite 0), bei Backend-Fehler roter Hohlpunkt
- [x] Popup: Sitzungsliste (Agent-Name statt Icon, Projekt, Laufzeit, „seit …“), Tooltip mit Pfad, Verbrauchsabschnitt (4 Balken, Reset, Alter)
- [x] Klick auf eine Sitzung → `agent-monitor focus <id>`, Fehler im Popup anzeigen
- [x] Panel-Tooltip: Kurzfassung inkl. Verbrauch
- [x] Einstellungen: Backend-Befehl, Intervall, Farben
- [x] i18n: `i18n()` im QML, `translate/de.po`, `install.sh` kompiliert per `msgfmt` (Paket `gettext`)
- [x] Installation: `install.sh` verlinkt das Paket nach `~/.local/share/plasma/plasmoids/` (statt `kpackagetool6`)
- [x] Popup geprüft mit `plasmawindowed io.cbaier.agentmonitor` (`plasmoidviewer` fehlt, Paket `plasma-sdk`)
- [x] Im Panel geprüft: Punkte, Klick → Fokus, Tooltip, Einstellungen, Deutsch (vertikales Panel nicht getestet)
- [x] Fokus unter Wayland: `agent-monitor focus` aktiviert das kitty-Fenster zusätzlich per KWin-Skript (`qdbus6`), sonst nur „verlangt Aufmerksamkeit“

## Phase 3 – Noctalia-Plugin (v5)

Code in `noctalia/agentmonitor/` (ID `cbaier/agentmonitor`, `plugin_api = 32`, ab Noctalia 5.2). Test auf Hyprland 0.56 + Noctalia 5.2.0.

- [x] `plugin.toml` mit `[[service]]`, `[[widget]]` und `[[panel]]`, Plugin-Einstellungen (Backend, Intervall, Farben). `noctalia plugins lint` ohne Befund
- [x] Polling im Service: `setUpdateInterval` + `runAsync({backend, "status", "--json"})` + `json.decode`, Verteilung per `noctalia.state`
- [x] BarWidget: Reihe farbiger `ui.box`-Punkte (vertikal: `ui.column`), ohne Sitzung ausgeblendet (`barWidget.setVisible`), bei Backend-Fehler roter Hohlpunkt, Tooltip, Klick öffnet das Panel
- [x] Panel: Sitzungsliste (Klick → `agent-monitor focus`, Fehler im Panel) + `ui.progress` für den Verbrauch
- [x] i18n: `translations/de.json`, `translations/en.json`
- [x] `install.sh`: Symlink nach `~/.local/share/noctalia/plugins/agentmonitor`, falls `noctalia` installiert ist
- [x] Backend: Fokus unter Hyprland per `hyprctl dispatch 'hl.dsp.focus({ window = "pid:<kitty>" })'`, Fallback auf die alte Syntax `focuswindow pid:<kitty>` (nicht getestet)
- [x] Geprüft mit Testsitzungen: Punkte in der Leiste, Panel (Deutsch), leerer Zustand, Backend-Fehler, `hyprctl`-Fokus
- [ ] Live-Test mit echten Sitzungen: `install.sh` und kitty-Remote-Control (`allow_remote_control socket-only`, `listen_on unix:/tmp/kitty`) auf dem Hyprland-Rechner einrichten
- [ ] Klick auf Leisten-Punkte und Sitzungszeile von Hand prüfen, senkrechte Leiste nicht getestet

## Phase 4 – Komfort

- [ ] Desktop-Benachrichtigung, wenn eine Sitzung wartet und ihr Fenster nicht fokussiert ist
- [ ] Warnschwellen für den Verbrauch (80 % / 95 %)
- [ ] Tempo-Anzeige: Verbrauch im Verhältnis zur verstrichenen Fensterzeit
- [ ] Tastenkürzel „zum nächsten wartenden Agent springen“ (Noctalia: Shortcut-Entry)
- [ ] Option „Projektnamen ausblenden“ (Bildschirmfreigabe)

## Phase 5 – Später

- [ ] `watch`-Modus, falls 2 s Verzögerung stören
- [ ] Weitere Agents (Gemini CLI, opencode, aider)
- [ ] Verbrauchsverlauf, Token- und Kostenschätzung
- [ ] Veröffentlichung im KDE Store bzw. in der Noctalia-Registry
