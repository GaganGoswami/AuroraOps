#!/usr/bin/env bash
# bin/mc-send.sh — Send a message to a crewmate's tmux window
# Usage: mc-send.sh <taskid> "<message>"
MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
TASK_ID="${1:?mc-send: task ID required}"
MESSAGE="${2:?mc-send: message required}"
tmux send-keys -t "mc-${TASK_ID}" "$MESSAGE" Enter 2>/dev/null || \
  echo "mc-send: window mc-${TASK_ID} not found" >&2
