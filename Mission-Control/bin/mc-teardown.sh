#!/usr/bin/env bash
# bin/mc-teardown.sh — Return worktree and clean up crewmate state
# Usage: mc-teardown.sh <taskid> [--force]

set -euo pipefail
MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=../lib/events.sh
source "${MC_HOME}/lib/events.sh" 2>/dev/null || true

TASK_ID="${1:?mc-teardown: task ID required}"
FORCE="${2:-}"
STATUS_FILE="${MC_HOME}/state/${TASK_ID}.md"

[[ -f "$STATUS_FILE" ]] || { echo "mc-teardown: no status file for ${TASK_ID}" >&2; exit 1; }

# Safety: don't teardown a ship task with unpushed work unless --force
task_type=$(grep "^- type:" "$STATUS_FILE" 2>/dev/null | awk '{print $3}' || echo "")
task_status=$(grep "^- status:" "$STATUS_FILE" 2>/dev/null | awk '{print $3}' || echo "")
worktree_path=$(grep "^- worktree:" "$STATUS_FILE" 2>/dev/null | awk '{print $3}' || echo "")

if [[ "$task_type" == "ship" && "$task_status" == "running" && "$FORCE" != "--force" ]]; then
  echo "mc-teardown: ${TASK_ID} is still running. Use --force to override." >&2
  exit 1
fi

# Return Launchpad worktree
if [[ -n "$worktree_path" && "$worktree_path" != "(pending)" ]]; then
  LAUNCHPAD_BIN="${MC_HOME}/../Launchpad/launchpad"
  if [[ -f "$LAUNCHPAD_BIN" ]]; then
    "$LAUNCHPAD_BIN" return "$worktree_path" 2>/dev/null || rm -rf "$worktree_path" 2>/dev/null || true
  fi
fi

# Kill tmux window
tmux kill-window -t "mc-${TASK_ID}" 2>/dev/null || true

# Archive status file
mkdir -p "${MC_HOME}/state/archive"
mv "$STATUS_FILE" "${MC_HOME}/state/archive/${TASK_ID}-$(date +%s).md" 2>/dev/null || true

emit_event "mission.crewmate.teardown" "{\"crewmate_id\":\"${TASK_ID}\",\"forced\":\"${FORCE}\"}"
echo "mc-teardown: ${TASK_ID} cleaned up" >&2
