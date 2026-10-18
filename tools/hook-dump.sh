#!/bin/bash
# Phase 0: capture raw hook / statusline input for fixtures.
# Usage: hook-dump.sh <agent>   (stdin = hook JSON). Prints nothing, always exits 0.
dir="${AGENT_MONITOR_CAPTURE:-$HOME/projects/ai-indicator/.capture}"
mkdir -p "$dir"
input=$(cat)
event=$(printf '%s' "$input" | jq -r '.hook_event_name // "statusline"' 2>/dev/null)
chain=$(pid=$PPID; while [ "${pid:-1}" -gt 1 ]; do ps -o pid=,comm= -p "$pid"; pid=$(ps -o ppid= -p "$pid" | tr -d ' '); done)
jq -n --arg agent "$1" --arg ppid "$PPID" --arg chain "$chain" --argjson input "${input:-null}" \
  '{agent: $agent, ppid: $ppid, ts: now, env: (env | with_entries(select(.key | test("^(KITTY_WINDOW_ID|KITTY_PID|KITTY_LISTEN_ON|CLAUDE_PID|CLAUDE_CODE_SESSION_ID|CODEX_THREAD_ID|TERM|TMUX)$")))),
   env_names: (env | keys | map(select(test("^(CLAUDE|CODEX|KITTY)")))), proc_chain: ($chain | split("\n")), input: $input}' \
  > "$dir/$1-${event:-unknown}-$(date +%s%N).json" 2>/dev/null
exit 0
