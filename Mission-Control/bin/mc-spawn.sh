#!/usr/bin/env bash
# bin/mc-spawn.sh — Spawn a crewmate in a new tmux window
#
# Usage:
#   mc-spawn.sh <taskid> [--scout] [--model <model>] [--token-budget <n>]
#
# Creates: state/<taskid>.md, tmux window mc-<taskid>, calls Launchpad for worktree

set -euo pipefail

MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=../lib/events.sh
source "${MC_HOME}/lib/events.sh" 2>/dev/null || true

TASK_ID="${1:?mc-spawn: task ID required}"
shift

TASK_TYPE="ship"
TASK_MODEL="${MC_DEFAULT_MODEL:-claude-sonnet-4}"
TASK_TOKEN_BUDGET="${MC_TOKEN_BUDGET:-50000}"
LAUNCHPAD_BIN="${MC_HOME}/../Launchpad/launchpad"
ORBIT_BIN="${MC_HOME}/../Orbit/orbit"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --scout)          TASK_TYPE="scout"; TASK_MODEL="${MC_SCOUT_MODEL:-claude-haiku-3}"; shift ;;
    --model)          TASK_MODEL="$2"; shift 2 ;;
    --token-budget)   TASK_TOKEN_BUDGET="$2"; shift 2 ;;
    *)                shift ;;
  esac
done

BRIEF_FILE="${MC_HOME}/data/briefs/${TASK_ID}.md"
[[ -f "$BRIEF_FILE" ]] || { echo "mc-spawn: brief not found: ${BRIEF_FILE}" >&2; exit 1; }

OBJECTIVE=$(head -3 "$BRIEF_FILE" | grep -v "^#" | head -1)

# ── Write initial status file ──────────────────────────────────────────────
STATUS_FILE="${MC_HOME}/state/${TASK_ID}.md"
cat > "$STATUS_FILE" <<EOF
# Crewmate: ${TASK_ID}
- type: ${TASK_TYPE}
- status: starting
- model: ${TASK_MODEL}
- token_budget: ${TASK_TOKEN_BUDGET}
- tokens_used: 0
- progress_estimate_pct: 0
- started_at: $(date -u +"%Y-%m-%dT%H:%M:%SZ")
- worktree: (pending)
- branch: (pending)
- last_update: $(date -u +"%Y-%m-%dT%H:%M:%SZ")
EOF

echo "mc-spawn: starting crewmate ${TASK_ID} (${TASK_TYPE}, model: ${TASK_MODEL})" >&2

# ── Acquire worktree (ship tasks only) ────────────────────────────────────
WORKTREE_PATH=""
if [[ "$TASK_TYPE" == "ship" ]]; then
  if [[ -f "$LAUNCHPAD_BIN" ]]; then
    # Find project repo path from brief
    PROJECT_PATH=$(grep "^project_path:" "$BRIEF_FILE" 2>/dev/null | awk '{print $2}' || echo ".")
    [[ -d "$PROJECT_PATH" ]] || PROJECT_PATH="${MC_HOME}/projects"
    WORKTREE_PATH=$(cd "$PROJECT_PATH" && "$LAUNCHPAD_BIN" get --lease --holder "mc-${TASK_ID}" 2>/dev/null || echo "")
  fi
  if [[ -z "$WORKTREE_PATH" ]]; then
    echo "mc-spawn: Launchpad unavailable — using temp worktree" >&2
    WORKTREE_PATH="/tmp/mc-worktree-${TASK_ID}-$$"
    mkdir -p "$WORKTREE_PATH"
  fi
  sed -i'' "s|- worktree: (pending)|- worktree: ${WORKTREE_PATH}|" "$STATUS_FILE" 2>/dev/null || true
fi

# ── Inject knowledge board into worktree ──────────────────────────────────
if [[ -n "$WORKTREE_PATH" ]] && [[ -f "${MC_HOME}/data/knowledge.md" ]]; then
  cp "${MC_HOME}/data/knowledge.md" "${WORKTREE_PATH}/KNOWLEDGE.md" 2>/dev/null || true
fi

# ── Build launch command ───────────────────────────────────────────────────
if [[ "$TASK_TYPE" == "ship" ]] && [[ -f "$ORBIT_BIN" ]]; then
  LAUNCH_CMD="ORBIT_MODEL=${TASK_MODEL} ORBIT_TOKEN_BUDGET=${TASK_TOKEN_BUDGET} ${ORBIT_BIN}"
  LAUNCH_CMD+=" $(printf '%q' "$OBJECTIVE")"
  LAUNCH_CMD+=" --token-budget ${TASK_TOKEN_BUDGET}"
  LAUNCH_CMD+=" --model ${TASK_MODEL}"
  [[ -n "$WORKTREE_PATH" ]] && LAUNCH_CMD+=" --worktree $(printf '%q' "$WORKTREE_PATH")"
  LAUNCH_CMD+="; echo 'status: complete' >> $(printf '%q' "$STATUS_FILE")"
else
  # Scout: just run the agent on the brief
  AGENT="${MC_DEFAULT_AGENT:-claude}"
  LAUNCH_CMD="${AGENT} --no-interactive -p $(printf '%q' "$(cat "$BRIEF_FILE")")"
  LAUNCH_CMD+=" > $(printf '%q' "${MC_HOME}/data/notes/${TASK_ID}-findings.md") 2>&1"
  LAUNCH_CMD+="; sed -i'' 's/- status: .*/- status: complete/' $(printf '%q' "$STATUS_FILE")"
fi

# Append status signal for watcher
LAUNCH_CMD+="; echo 'crewmate-complete:${TASK_ID}' >> $(printf '%q' "${MC_HOME}/state/.wake-queue")"

# ── Launch in tmux window ──────────────────────────────────────────────────
WINDOW_NAME="mc-${TASK_ID}"

if tmux info &>/dev/null 2>&1; then
  # Inside tmux — create a window in current session
  CURRENT_SESSION=$(tmux display-message -p '#S' 2>/dev/null || echo "")
  if [[ -n "$CURRENT_SESSION" ]]; then
    tmux new-window -n "$WINDOW_NAME" -t "$CURRENT_SESSION" bash 2>/dev/null || true
    tmux send-keys -t "${CURRENT_SESSION}:${WINDOW_NAME}" "cd '${WORKTREE_PATH:-$MC_HOME}' && ${LAUNCH_CMD}" Enter
  else
    tmux new-session -d -s "mission-control" -n "$WINDOW_NAME" bash 2>/dev/null || true
    tmux send-keys -t "mission-control:${WINDOW_NAME}" "cd '${WORKTREE_PATH:-$MC_HOME}' && ${LAUNCH_CMD}" Enter
  fi
else
  # Outside tmux — create a detached session
  tmux new-session -d -s "mission-control" -n "$WINDOW_NAME" \
    "cd '${WORKTREE_PATH:-$MC_HOME}' && ${LAUNCH_CMD}" 2>/dev/null || \
  tmux new-window -t "mission-control" -n "$WINDOW_NAME" \
    "cd '${WORKTREE_PATH:-$MC_HOME}' && ${LAUNCH_CMD}" 2>/dev/null || true
  echo "mc-spawn: crewmate ${TASK_ID} launched in detached tmux session 'mission-control'" >&2
  echo "mc-spawn: attach with: tmux attach -t mission-control" >&2
fi

sed -i'' "s|- status: starting|- status: running|" "$STATUS_FILE" 2>/dev/null || true

emit_event "mission.crewmate.dispatched" \
  "{\"crewmate_id\":\"${TASK_ID}\",\"type\":\"${TASK_TYPE}\",\"model\":\"${TASK_MODEL}\",\"token_budget\":${TASK_TOKEN_BUDGET}}"

echo "mc-spawn: crewmate ${TASK_ID} launched in window ${WINDOW_NAME}" >&2
