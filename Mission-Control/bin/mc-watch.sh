#!/usr/bin/env bash
# bin/mc-watch.sh — Singleton-safe fleet watcher (zero LLM cost)
# Monitors state files and wake queue. Blocks until supervision is needed, then exits.
# The first mate restarts it after handling each wake event.

set -euo pipefail

MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

LOCK_FILE="${MC_HOME}/state/.watcher.lock"
BEACON_FILE="${MC_HOME}/state/.watcher.beacon"
WAKE_QUEUE="${MC_HOME}/state/.wake-queue"

FM_POLL="${FM_POLL:-15}"
FM_HEARTBEAT="${FM_HEARTBEAT:-600}"
FM_SIGNAL_GRACE="${FM_SIGNAL_GRACE:-10}"
FM_STALE_ESCALATE_SECS="${FM_STALE_ESCALATE_SECS:-300}"

# Singleton: only one watcher runs at a time
if [[ -f "$LOCK_FILE" ]]; then
  existing_pid=$(cat "$LOCK_FILE" 2>/dev/null || echo "")
  if [[ -n "$existing_pid" ]] && kill -0 "$existing_pid" 2>/dev/null; then
    exit 0  # watcher already running
  fi
fi
echo $$ > "$LOCK_FILE"
trap 'rm -f "$LOCK_FILE" "$BEACON_FILE"' EXIT

last_heartbeat=$(date +%s)
heartbeat_interval="$FM_HEARTBEAT"

_check_crewmates() {
  local reason=""

  for status_file in "${MC_HOME}/state/"*.md; do
    [[ -f "$status_file" ]] || continue
    local task_id
    task_id=$(basename "$status_file" .md)

    local task_status
    task_status=$(grep "^- status:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "")

    # Check for completed/failed crewmates not yet handled
    case "$task_status" in
      complete|completed)
        if ! grep -q "^- handled: true" "$status_file" 2>/dev/null; then
          reason="crewmate-complete:${task_id}"
          break
        fi
        ;;
      failed)
        if ! grep -q "^- handled: true" "$status_file" 2>/dev/null; then
          reason="crewmate-failed:${task_id}"
          break
        fi
        ;;
      blocked)
        reason="crewmate-blocked:${task_id}"
        break
        ;;
      running)
        # Check for stale crewmates (no update for FM_STALE_ESCALATE_SECS)
        local last_update
        last_update=$(grep "^- last_update:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "")
        if [[ -n "$last_update" ]]; then
          local update_ts
          update_ts=$(date -d "$last_update" +%s 2>/dev/null || date -j -f "%Y-%m-%dT%H:%M:%SZ" "$last_update" +%s 2>/dev/null || echo 0)
          local now
          now=$(date +%s)
          if [[ $(( now - update_ts )) -gt $FM_STALE_ESCALATE_SECS ]]; then
            reason="crewmate-stale:${task_id}"
            break
          fi
        fi
        ;;
    esac

    # Check for budget alerts
    local budget tokens_used
    budget=$(grep "^- token_budget:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "0")
    tokens_used=$(grep "^- tokens_used:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "0")
    local progress_pct
    progress_pct=$(grep "^- progress_estimate_pct:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "0")

    if [[ "$budget" -gt 0 ]] && python3 -c "
b=${budget}; u=${tokens_used}; p=${progress_pct}
exit(0 if (u*100//b > 50 and p < 30) else 1)
" 2>/dev/null; then
      reason="budget-alert:${task_id}"
      break
    fi
  done

  echo "$reason"
}

_check_wake_queue() {
  [[ -f "$WAKE_QUEUE" ]] && [[ -s "$WAKE_QUEUE" ]]
}

# Update liveness beacon
_touch_beacon() {
  date -u +"%Y-%m-%dT%H:%M:%SZ" > "$BEACON_FILE"
}

echo "mc-watch: started (PID $$, poll=${FM_POLL}s, heartbeat=${FM_HEARTBEAT}s)" >&2

while true; do
  _touch_beacon

  # Check wake queue first (durable signals from crewmates)
  if _check_wake_queue; then
    local first_event
    first_event=$(head -1 "$WAKE_QUEUE")
    echo "$first_event"
    exit 0
  fi

  # Check crewmate status files
  local status_reason
  status_reason=$(_check_crewmates)
  if [[ -n "$status_reason" ]]; then
    # Coalesce nearby signals
    sleep "$FM_SIGNAL_GRACE"
    echo "$status_reason" >> "$WAKE_QUEUE"
    echo "$status_reason"
    exit 0
  fi

  # Heartbeat check
  local now
  now=$(date +%s)
  if [[ $(( now - last_heartbeat )) -ge "$heartbeat_interval" ]]; then
    last_heartbeat="$now"
    # Only escalate heartbeat if crewmates are active
    local active_count=0
    for sf in "${MC_HOME}/state/"*.md; do
      [[ -f "$sf" ]] || continue
      grep -q "^- status: running" "$sf" 2>/dev/null && ((active_count++)) || true
    done
    if [[ "$active_count" -gt 0 ]]; then
      echo "heartbeat"
      exit 0
    fi
    # Back off heartbeat when idle
    heartbeat_interval=$(( heartbeat_interval * 2 ))
    [[ "$heartbeat_interval" -gt "${FM_HEARTBEAT_MAX:-7200}" ]] && heartbeat_interval="${FM_HEARTBEAT_MAX:-7200}"
  fi

  sleep "$FM_POLL"
done
