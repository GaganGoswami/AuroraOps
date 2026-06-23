#!/usr/bin/env bash
# lib/cache.sh — Stage result cache keyed by commit hash
# Prevents re-running expensive stages on the same commit.

CACHE_DIR="${AURORAOPS_CACHE:-${HOME}/.auroraops/cache/checkpoint}"

cache_hit() {
  local stage="$1"
  local commit_sha="$2"
  [[ -f "${CACHE_DIR}/${commit_sha}_${stage}.pass" ]]
}

cache_mark_pass() {
  local stage="$1"
  local commit_sha="$2"
  mkdir -p "$CACHE_DIR"
  touch "${CACHE_DIR}/${commit_sha}_${stage}.pass"
}

cache_clear() {
  local commit_sha="${1:-}"
  if [[ -n "$commit_sha" ]]; then
    rm -f "${CACHE_DIR}/${commit_sha}_"*.pass
  else
    rm -f "${CACHE_DIR}/"*.pass
    echo "checkpoint [cache]: cleared all stage results"
  fi
}
