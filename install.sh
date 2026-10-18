#!/bin/bash
# Install the agent-monitor backend for the current user and register the hooks.
# Idempotent: re-running replaces earlier agent-monitor hook entries. Configs are backed up as *.bak.
set -euo pipefail
src="$(cd "$(dirname "$0")/backend" && pwd)"
bin="$HOME/.local/bin"
mkdir -p "$bin"
ln -sf "$src/agent-hook" "$bin/agent-hook"
ln -sf "$src/agent-monitor-statusline" "$bin/agent-monitor-statusline"
ln -sf "$src/agent_monitor.py" "$bin/agent-monitor"

# Drop earlier agent-hook / hook-dump entries for an event, then append ours.
merge='
  def ours: {matcher: "*", hooks: [{type: "command", command: "\($cmd)"}]};
  reduce $events[] as $e (.;
    .hooks[$e] = (((.hooks[$e] // []) | map(select(any(.hooks[]?; .command | test("agent-hook|hook-dump")) | not)))
                  + [ours]))'

claude="$HOME/.claude/settings.json"
[ -f "$claude" ] || echo '{}' > "$claude"
cp "$claude" "$claude.bak"
jq --arg cmd "$bin/agent-hook claude" --arg wrap "$bin/agent-monitor-statusline" \
   --argjson events '["SessionStart","UserPromptSubmit","PreToolUse","PostToolUse","PermissionRequest","Stop","SessionEnd"]' \
   "$merge"' | if (.statusLine.command // "") | startswith($wrap) then .
              elif .statusLine.command then .statusLine.command = "\($wrap) \(.statusLine.command)"
              else .statusLine = {type: "command", command: $wrap} end' \
   "$claude.bak" > "$claude"

codex="${CODEX_HOME:-$HOME/.codex}/hooks.json"
[ -f "$codex" ] || echo '{}' > "$codex"
cp "$codex" "$codex.bak"
jq --arg cmd "$bin/agent-hook codex" \
   --argjson events '["SessionStart","UserPromptSubmit","PreToolUse","PostToolUse","PermissionRequest","Stop","Interrupt","SessionEnd"]' \
   "$merge" "$codex.bak" > "$codex"

echo "Installed. Codex: approve the changed hooks once with /hooks in a codex session."
