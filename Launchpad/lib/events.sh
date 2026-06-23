#!/usr/bin/env bash
# lib/events.sh — Shared AuroraOps structured event emitter
# All repos source this file to write to the global event log.

AURORAOPS_DIR="${HOME}/.auroraops"
AURORAOPS_EVENTS="${AURORAOPS_DIR}/events.jsonl"
AURORAOPS_CACHE="${AURORAOPS_DIR}/cache/checkpoint"

auroraops_init() {
  mkdir -p "${AURORAOPS_DIR}" "${AURORAOPS_CACHE}"
  if [[ -z "${AURORAOPS_SESSION_ID:-}" ]]; then
    export AURORAOPS_SESSION_ID="$(date +%s)-$$"
  fi
}

# emit_event <type> <json-payload>
emit_event() {
  local event_type="$1"
  local payload="${2:-{}}"
  local timestamp
  timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  printf '{"ts":"%s","type":"%s","session":"%s","payload":%s}\n' \
    "$timestamp" "$event_type" "${AURORAOPS_SESSION_ID:-unknown}" "$payload" \
    >> "${AURORAOPS_EVENTS}"
}

auroraops_init
