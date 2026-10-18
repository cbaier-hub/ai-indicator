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

# Plasma widget: symlinked like the backend, so edits are live after a plasmashell restart.
pkg="$(cd "$(dirname "$0")/io.cbaier.agentmonitor" && pwd)"
if command -v msgfmt >/dev/null; then
  mkdir -p "$pkg/contents/locale/de/LC_MESSAGES"
  msgfmt -o "$pkg/contents/locale/de/LC_MESSAGES/plasma_applet_io.cbaier.agentmonitor.mo" "$pkg/translate/de.po"
else
  echo "msgfmt not found (package gettext): plasmoid stays English."
fi
mkdir -p "$HOME/.local/share/plasma/plasmoids"
ln -sfn "$pkg" "$HOME/.local/share/plasma/plasmoids/io.cbaier.agentmonitor"

# Noctalia plugin: the data-dir drop-in outranks every plugin source. The directory name must match the id.
if command -v noctalia >/dev/null; then
  plugins="${XDG_DATA_HOME:-$HOME/.local/share}/noctalia/plugins"
  mkdir -p "$plugins"
  ln -sfn "$(cd "$(dirname "$0")/noctalia/agentmonitor" && pwd)" "$plugins/agentmonitor"
  echo "Noctalia: noctalia msg plugins enable cbaier/agentmonitor, then add a bar widget of type cbaier/agentmonitor:dots."
fi

echo "Installed. Codex: approve the changed hooks once with /hooks in a codex session."
