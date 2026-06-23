#!/usr/bin/env bash
# bin/mc-peek.sh — Print recent output from a crewmate's tmux pane
# Usage: mc-peek.sh <taskid> [lines]
MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
TASK_ID="${1:?mc-peek: task ID required}"
LINES="${2:-40}"
tmux capture-pane -t "mc-${TASK_ID}" -p -S -"$LINES" 2>/dev/null || \
  echo "mc-peek: window mc-${TASK_ID} not found" >&2
