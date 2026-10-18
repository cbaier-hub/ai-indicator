#!/bin/bash
# Phase 0: capture statusline input, then hand it to the existing statusline unchanged.
input=$(cat)
printf '%s' "$input" | "$(dirname "$0")/hook-dump.sh" claude-statusline
printf '%s' "$input" | npx -y ccstatusline@latest
