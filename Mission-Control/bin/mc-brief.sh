#!/usr/bin/env bash
# bin/mc-brief.sh — Scaffold a task brief
# Usage: mc-brief.sh <taskid> [--scout] "<description>" [project_path]

set -euo pipefail

MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

TASK_ID="${1:?mc-brief: task ID required}"
shift

TASK_TYPE="ship"
[[ "${1:-}" == "--scout" ]] && { TASK_TYPE="scout"; shift; }
DESCRIPTION="${1:?mc-brief: description required}"
shift || true
PROJECT_PATH="${1:-.}"

BRIEF_DIR="${MC_HOME}/data/briefs"
mkdir -p "$BRIEF_DIR"

BRIEF_FILE="${BRIEF_DIR}/${TASK_ID}.md"

if [[ -f "$BRIEF_FILE" ]]; then
  echo "mc-brief: brief already exists: ${BRIEF_FILE}" >&2
  exit 0
fi

cat > "$BRIEF_FILE" <<EOF
# Brief: ${TASK_ID}
type: ${TASK_TYPE}
project_path: ${PROJECT_PATH}
created: $(date -u +"%Y-%m-%dT%H:%M:%SZ")

## Objective
${DESCRIPTION}

## Context
<!-- The first mate fills this in from data/knowledge.md and recent task reports -->
$(if [[ -f "${MC_HOME}/data/knowledge.md" ]]; then
  echo "Relevant knowledge board entries:"
  grep -A3 "^### " "${MC_HOME}/data/knowledge.md" 2>/dev/null | head -20 || echo "(none)"
fi)

## Constraints
- Do not modify files outside the project scope.
- All changes must pass Checkpoint before going to origin.
- Update notes.md with your plan at the start of each Orbit iteration.
$(if [[ "$TASK_TYPE" == "scout" ]]; then
  echo "- Do NOT push any code. Write findings to data/notes/${TASK_ID}-findings.md"
fi)

## Deliverable
$(if [[ "$TASK_TYPE" == "ship" ]]; then
  echo "- A clean branch pushed through Checkpoint."
  echo "- notes.md updated with summary of changes."
else
  echo "- data/notes/${TASK_ID}-findings.md with structured findings."
  echo "- Sections: Summary, Key Findings, Risks, Recommended Next Steps"
fi)
EOF

echo "mc-brief: created ${BRIEF_FILE}" >&2
