#!/usr/bin/env bash
# stages/00-secrets.sh — Secrets scanning stage
# Runs FIRST in the pipeline. Detects leaked credentials before anything reaches origin.

set -euo pipefail

CHANGED_FILES="${CHANGED_FILES:-}"

run_secrets_stage() {
  echo "checkpoint [secrets]: scanning for credentials..." >&2

  # Strategy 1: detect-secrets (preferred)
  if command -v detect-secrets &>/dev/null; then
    if [[ -f .secrets.baseline ]]; then
      if ! detect-secrets audit .secrets.baseline --report 2>/dev/null; then
        echo "checkpoint [secrets]: FAIL — detect-secrets found unreviewed secrets in baseline." >&2
        return 1
      fi
    else
      local scan_result
      scan_result=$(detect-secrets scan 2>/dev/null)
      local found_count
      found_count=$(echo "$scan_result" | python3 -c "
import json,sys
d=json.load(sys.stdin)
total = sum(len(v) for v in d.get('results',{}).values())
print(total)
" 2>/dev/null || echo 0)
      if [[ "$found_count" -gt 0 ]]; then
        echo "checkpoint [secrets]: FAIL — detect-secrets found ${found_count} potential secret(s)." >&2
        echo "checkpoint [secrets]: Run 'detect-secrets scan > .secrets.baseline' to review and baseline." >&2
        return 1
      fi
    fi
    echo "checkpoint [secrets]: PASS (detect-secrets)" >&2
    return 0
  fi

  # Strategy 2: trufflehog (if available)
  if command -v trufflehog &>/dev/null; then
    if trufflehog filesystem . --no-update --json 2>/dev/null | grep -q '"Verified":true'; then
      echo "checkpoint [secrets]: FAIL — trufflehog found verified secrets." >&2
      return 1
    fi
    echo "checkpoint [secrets]: PASS (trufflehog)" >&2
    return 0
  fi

  # Strategy 3: Regex grep over changed files
  local secret_pattern='(api[_-]?key|api[_-]?secret|access[_-]?token|private[_-]?key|password|passwd|secret|auth[_-]?token)[[:space:]]*[:=][[:space:]]*["'"'"'][A-Za-z0-9+/=_-]{16,}'

  local files_to_scan
  if [[ -n "$CHANGED_FILES" ]]; then
    files_to_scan="$CHANGED_FILES"
  else
    files_to_scan=$(git diff --name-only HEAD~1 HEAD 2>/dev/null || git diff --name-only HEAD 2>/dev/null || echo "")
  fi

  if [[ -z "$files_to_scan" ]]; then
    echo "checkpoint [secrets]: PASS (no changed files to scan)" >&2
    return 0
  fi

  local matches
  matches=$(echo "$files_to_scan" | while read -r f; do
    [[ -f "$f" ]] && grep -nEi "$secret_pattern" "$f" 2>/dev/null | head -3 && true
  done || true)

  if [[ -n "$matches" ]]; then
    echo "checkpoint [secrets]: FAIL — potential secret pattern found:" >&2
    echo "$matches" >&2
    echo "checkpoint [secrets]: Review and remove secrets before pushing." >&2
    return 1
  fi

  echo "checkpoint [secrets]: PASS (regex scan)" >&2
  return 0
}

run_secrets_stage
