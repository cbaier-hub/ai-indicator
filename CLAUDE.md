# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Status

Backend done (Phase 1), plasmoid done (Phase 2), Noctalia plugin built (Phase 3, live test with real sessions pending). Concept (German): `.docs/agent-monitor-konzept.md`.
Decisions (they override the concept where they differ), the hook→status table and the task list live in
`.docs/todo.md`.

## What this is

**Agent-Monitor**: a panel widget for KDE Plasma 6 (plasmoid) and the Noctalia v5 bar showing running
local AI agent sessions (Claude Code, Codex) as one colored dot each (`idle`/`done` green, `waiting` yellow,
`working` red) plus rate-limit usage (5-hour and weekly windows) in the popup.

## Architecture

All logic lives in `backend/`; both UIs only poll `agent-monitor status` every 2 s and render the JSON.

- `backend/agent-hook <claude|codex>` — registered for every relevant hook event of both agents; maps
  `hook_event_name` to a status and writes `$XDG_RUNTIME_DIR/agent-monitor/sessions/<agent>-<id>.json`
  atomically. Runs synchronously on every tool call: Bash + one jq, silent, always exit 0.
- `backend/agent-monitor-statusline <cmd…>` — wraps the user's real Claude statusline; mirrors
  `rate_limits` (only available there) to `~/.cache/agent-monitor/claude-usage.json`.
- `backend/agent_monitor.py` (stdlib only) — `status` / `focus <id>` (kitten, then a KWin script raises the
  OS window: Wayland denies kitty's own activation). Deletes files of dead sessions
  instead of reporting them. Reads Codex usage from the tail of the newest rollout logs.
- **Codex hooks run in a shared `codex app-server` daemon**, not in the TUI: `$PPID` and the kitty env in the
  hook are wrong, and `SessionEnd` never fires when the TUI quits. The backend therefore matches Codex
  sessions to TUI processes (comm `codex` with a tty) by `cwd` and takes pid/kitty data from
  `/proc/<pid>/environ`. Claude hooks are fine (`CLAUDE_PID`, kitty env).
- Plasmoid `io.cbaier.agentmonitor/` — `Plasma5Support.DataSource`, `executable` engine; `main.qml` (polling,
  compact dots, tooltip), `FullRepresentation.qml` (popup). German strings in `translate/de.po`.
- Noctalia v5 plugin `noctalia/agentmonitor/` (id `cbaier/agentmonitor`) — **Luau, not QML**. `service.luau` polls
  and publishes via `noctalia.state`; `bar.luau` (dots) and `panel.luau` watch it; shared text in `lib/format.luau`,
  strings in `translations/*.json`. Reference API: `noctalia.d.luau` in github.com/noctalia-dev/official-plugins.
- `focus` raises the kitty OS window via a KWin script on KDE and `hyprctl dispatch 'hl.dsp.focus(…)'` on Hyprland
  (Lua config syntax since 0.55; old `focuswindow` as fallback).

## Gotchas

- Codex rate-limit windows: map by `window_minutes` (300 = 5h, 10080 = week), never by `primary`/`secondary`.
- Claude `rate_limits` can be missing (API keys, some versions): show last known value with its age.
- Rollout logs, hook and statusline JSON are unofficial formats. Fixtures in `tests/fixtures/` are real
  captures (prompts and tool I/O stripped); recapture them when a format changes.

## Commands

```bash
python3 -m unittest discover -s tests                         # all tests
python3 -m unittest tests.test_backend.HookTest               # one class (run from repo root)
./install.sh                     # symlink backend/ into ~/.local/bin, register hooks (idempotent)
agent-monitor status | jq        # backend check without a desktop
plasmawindowed io.cbaier.agentmonitor   # run the popup in a window (plasmoidviewer needs plasma-sdk)
systemctl --user restart plasma-plasmashell  # reload after QML changes (not `plasmashell --replace` from an agent: apps launched from the panel inherit its env)
noctalia plugins lint noctalia/agentmonitor        # check plugin settings vs. code
noctalia msg panel-toggle cbaier/agentmonitor:panel  # open the panel (.luau edits hot-reload)
```

After changing the Codex hook command line, Codex skips the hooks until they are re-approved via `/hooks`.
