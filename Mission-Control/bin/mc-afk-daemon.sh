#!/usr/bin/env bash
# bin/mc-afk-daemon.sh — Presence-gated sub-supervisor for walk-away operation
# Activated by /afk. Self-handles routine wakes; escalates only captain-relevant events.
#
# Usage: mc-afk-daemon.sh <supervisor-tmux-target>
#   e.g. mc-afk-daemon.sh "mission-control:0"

set -euo pipefail

MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=../lib/events.sh
source "${MC_HOME}/lib/events.sh" 2>/dev/null || true

SUPERVISOR_TARGET="${1:-}"
WAKE_QUEUE="${MC_HOME}/state/.wake-queue"
DAEMON_PID_FILE="${MC_HOME}/state/.afk-daemon.pid"
ESCALATE_BATCH_SECS="${FM_ESCALATE_BATCH_SECS:-90}"
SENTINEL="[AFK-DIGEST]"

# Only one daemon at a time
if [[ -f "$DAEMON_PID_FILE" ]]; then
  existing=$(cat "$DAEMON_PID_FILE" 2>/dev/null || echo "")
  if [[ -n "$existing" ]] && kill -0 "$existing" 2>/dev/null; then
    echo "mc-afk-daemon: already running (PID $existing)" >&2
    exit 0
  fi
fi
echo $$ > "$DAEMON_PID_FILE"
trap 'rm -f "$DAEMON_PID_FILE"' EXIT

echo "mc-afk-daemon: started (PID $$). Captain is AFK." >&2

ESCALATION_BATCH=()
LAST_ESCALATION=0

_self_handle() {
  local event="$1"
  local etype="${event%%:*}"

  case "$etype" in
    heartbeat)
      echo "mc-afk-daemon: heartbeat — scanning fleet..." >&2
      return 0  # handled
      ;;
    crewmate-complete)
      local task_id="${event#*:}"
      local task_type
      task_type=$(grep "^- type:" "${MC_HOME}/state/${task_id}.md" 2>/dev/null | awk '{print $3}' || echo "")
      if [[ "$task_type" == "scout" ]]; then
        echo "mc-afk-daemon: scout ${task_id} complete — extracting findings..." >&2
        if [[ -f "${MC_HOME}/data/notes/${task_id}-findings.md" ]]; then
          printf "\n### Discovery by %s (%s)\n" "$task_id" "$(date +%Y-%m-%d)" >> "${MC_HOME}/data/knowledge.md"
          cat "${MC_HOME}/data/notes/${task_id}-findings.md" >> "${MC_HOME}/data/knowledge.md"
        fi
        printf -- "- handled: true\n" >> "${MC_HOME}/state/${task_id}.md"
        return 0  # handled
      fi
      return 1  # ship completions escalate
      ;;
  esac
  return 1  # unknown event — escalate
}

_flush_escalation_batch() {
  [[ "${#ESCALATION_BATCH[@]}" -eq 0 ]] && return
  local digest="${SENTINEL} "
  digest+="$(printf '%s; ' "${ESCALATION_BATCH[@]}")"

  if [[ -n "$SUPERVISOR_TARGET" ]]; then
    tmux send-keys -t "$SUPERVISOR_TARGET" "$digest" Enter 2>/dev/null || true
  else
    echo "$digest" >&2
  fi

  emit_event "mission.afk.escalation" \
    "{\"items\":${#ESCALATION_BATCH[@]},\"digest\":\"$(echo "${ESCALATION_BATCH[*]}" | head -c 200)\"}"

  ESCALATION_BATCH=()
  LAST_ESCALATION=$(date +%s)
}

# Main daemon loop
while true; do
  # Check if captain is back (presence check: supervisor pane is active)
  if [[ -n "$SUPERVISOR_TARGET" ]]; then
    pane_active=$(tmux display-message -t "$SUPERVISOR_TARGET" -p "#{pane_active}" 2>/dev/null || echo "0")
    if [[ "$pane_active" == "1" ]]; then
      _flush_escalation_batch
      echo "mc-afk-daemon: captain is back. Exiting." >&2
      exit 0
    fi
  fi

  # Drain wake queue
  if [[ -f "$WAKE_QUEUE" ]] && [[ -s "$WAKE_QUEUE" ]]; then
    while IFS= read -r event; do
      [[ -z "$event" ]] && continue
      if _self_handle "$event"; then
        echo "mc-afk-daemon: self-handled: ${event}" >&2
      else
        ESCALATION_BATCH+=("$event")
        echo "mc-afk-daemon: queued for escalation: ${event}" >&2
      fi
    done < "$WAKE_QUEUE"
    : > "$WAKE_QUEUE"
  fi

  # Flush batch if it's been long enough
  cycle_now=$(date +%s)
  if [[ "${#ESCALATION_BATCH[@]}" -gt 0 ]] && \
     [[ $(( cycle_now - LAST_ESCALATION )) -ge "$ESCALATE_BATCH_SECS" ]]; then
    _flush_escalation_batch
  fi

  sleep 2
done
