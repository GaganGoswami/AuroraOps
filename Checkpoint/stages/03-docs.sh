#!/usr/bin/env bash
# stages/03-docs.sh — Documentation check stage (diff-aware)
# Only runs if documentation-related files changed.

set -euo pipefail

CHANGED_FILES="${CHANGED_FILES:-}"

should_run_docs() {
  local files="${1:-}"
  # Run docs stage if any doc/source files changed
  echo "$files" | grep -qE '\.(md|rst|txt|py|ts|js|go|rs|java|rb|sh)$|README|CHANGELOG|CONTRIBUTING|docs/' 2>/dev/null
}

run_docs_stage() {
  echo "checkpoint [docs]: checking documentation..." >&2

  local files_changed
  if [[ -n "$CHANGED_FILES" ]]; then
    files_changed="$CHANGED_FILES"
  else
    files_changed=$(git diff --name-only HEAD~1 HEAD 2>/dev/null || git diff --name-only HEAD 2>/dev/null || echo "")
  fi

  if ! should_run_docs "$files_changed"; then
    echo "checkpoint [docs]: SKIP — no documentation files changed" >&2
    return 0
  fi

  local issues=0

  # Check 1: README exists
  if [[ ! -f README.md && ! -f README.rst && ! -f README ]]; then
    echo "checkpoint [docs]: WARNING — no README found" >&2
    ((issues++))
  fi

  # Check 2: No broken markdown links (basic check on changed .md files)
  local changed_md
  changed_md=$(echo "$files_changed" | grep '\.md$' || true)
  if [[ -n "$changed_md" ]]; then
    while read -r md_file; do
      [[ -f "$md_file" ]] || continue
      # Find local file links that don't exist
      local broken
      broken=$(grep -oP '\]\(\K[^)]+' "$md_file" 2>/dev/null | \
        grep -v '^http' | grep -v '^#' | \
        while read -r link; do
          [[ -f "$link" || -d "$link" ]] || echo "  broken link in ${md_file}: ${link}"
        done || true)
      if [[ -n "$broken" ]]; then
        echo "checkpoint [docs]: WARNING — $broken" >&2
        ((issues++))
      fi
    done <<< "$changed_md"
  fi

  # Check 3: CHANGELOG updated if version bump detected
  local version_changed
  version_changed=$(echo "$files_changed" | grep -E 'package\.json|version\..*|pyproject\.toml|Cargo\.toml' || true)
  if [[ -n "$version_changed" ]]; then
    local changelog_changed
    changelog_changed=$(echo "$files_changed" | grep -i 'CHANGELOG\|CHANGES\|HISTORY' || true)
    if [[ -z "$changelog_changed" ]]; then
      echo "checkpoint [docs]: WARNING — version file changed but CHANGELOG not updated" >&2
      ((issues++))
    fi
  fi

  if [[ "$issues" -gt 0 ]]; then
    echo "checkpoint [docs]: PASS with ${issues} warning(s)" >&2
  else
    echo "checkpoint [docs]: PASS" >&2
  fi
  return 0  # docs stage is advisory — never hard-fails
}

run_docs_stage
