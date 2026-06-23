#!/usr/bin/env bash
# bin/mc-guard.sh — Check watcher liveness and wake queue health
MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

BEACON="${MC_HOME}/state/.watcher.beacon"
LOCK="${MC_HOME}/state/.watcher.lock"
WAKE_QUEUE="${MC_HOME}/state/.wake-queue"
GUARD_GRACE="${FM_GUARD_GRACE:-300}"

now=$(date +%s)
exit_code=0

# Check beacon freshness
if [[ -f "$BEACON" ]]; then
  beacon_ts=$(cat "$BEACON" 2>/dev/null | tr -d '[:space:]' || echo "0")
  age=$(( now - beacon_ts ))
  if [[ $age -gt $GUARD_GRACE ]]; then
    echo "mc-guard: WARNING — watcher beacon is ${age}s old (grace: ${GUARD_GRACE}s)" >&2
    exit_code=1
  else
    echo "mc-guard: watcher beacon is fresh (${age}s old)" >&2
  fi
else
  echo "mc-guard: WARNING — no watcher beacon found at ${BEACON}" >&2
  exit_code=1
fi

# Check watcher lock vs running PID
if [[ -f "$LOCK" ]]; then
  watcher_pid=$(cat "$LOCK" 2>/dev/null || echo "")
  if [[ -n "$watcher_pid" ]] && kill -0 "$watcher_pid" 2>/dev/null; then
    echo "mc-guard: watcher running (PID ${watcher_pid})" >&2
  else
    echo "mc-guard: WARNING — watcher lock exists but PID ${watcher_pid} is not alive" >&2
    exit_code=1
  fi
else
  echo "mc-guard: watcher not running (no lock file)" >&2
fi

# Check wake queue depth
if [[ -f "$WAKE_QUEUE" ]] && [[ -s "$WAKE_QUEUE" ]]; then
  depth=$(wc -l < "$WAKE_QUEUE" | tr -d ' ')
  echo "mc-guard: wake queue depth: ${depth} events" >&2
  if [[ $depth -gt 0 ]] && [[ $exit_code -ne 0 ]]; then
    echo "mc-guard: WARNING — ${depth} queued events but watcher appears down" >&2
    exit_code=1
  fi
fi

exit $exit_code
