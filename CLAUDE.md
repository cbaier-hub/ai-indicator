# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Status

No code yet. The only content is the concept (German): `.docs/agent-monitor-konzept.md`. Read it before
building anything. Decisions (they override the concept where they differ) and the task list live in
`.docs/todo.md`. `tools/hook-dump.sh` is a temporary Phase-0 capture hook writing to `.capture/`.

## What this is

**Agent-Monitor**: a panel widget for KDE Plasma 6 (plasmoid) and the Noctalia bar (Hyprland/Quickshell)
showing running local AI agent sessions (Claude Code, Codex), their status
(`idle`/`working`/`waiting`/`done`/stale) and rate-limit usage (5-hour and weekly windows).

## Architecture (planned)

All logic lives in one backend; both UIs are thin QML views over the same JSON.

- `agent-hook` — called by Claude Code hooks and Codex `notify`; writes one status file per session
  atomically (temp file + `mv`) to `$XDG_RUNTIME_DIR/agent-monitor/sessions/<agent>-<session_id>.json`.
  Runs synchronously on every `PreToolUse`, so it must stay fast (no Python startup per call).
  Records `KITTY_WINDOW_ID`/`KITTY_LISTEN_ON` for window focusing.
- `statusline.sh` — Claude statusline; mirrors `rate_limits` (only available there) to
  `~/.cache/agent-monitor/claude-usage.json`.
- `agent-monitor` CLI (Python stdlib proposed) — `status --json`, `watch` (JSON-Lines on change),
  `focus <id>`. Detects stale sessions (dead PID, old `updated_at`), reads Codex usage from the tail of
  the newest `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`. Output schema: concept §4.2.
- Plasmoid `de.metarow.agentmonitor/` — polls `status --json` via `Plasma5Support.DataSource`
  (`executable` engine); Plasma QML cannot read local files via XHR, so all data goes through the backend.
- Noctalia v5 plugin — **Luau, not QML** (the concept's §6 describes the obsolete Quickshell/v4 API).
  Polls `status --json` via `noctalia.runAsync` + `setUpdateInterval`. Decisions and API notes:
  `.docs/todo.md`.

## Gotchas

- Codex rate-limit windows: map by `window_minutes` (300 = 5h, 10080 = week), never by `primary`/`secondary`.
- Claude `rate_limits` can be missing (API keys, some versions): show last known value with its age.
- Rollout logs and statusline JSON are unofficial formats; keep one adapter per source, test with sample files.

## Commands (planned, from the concept)

```bash
agent-monitor status --json | jq                              # backend check without a desktop
plasmoidviewer -a de.metarow.agentmonitor                     # run plasmoid
kpackagetool6 --type Plasma/Applet --install de.metarow.agentmonitor   # --upgrade to update
```
