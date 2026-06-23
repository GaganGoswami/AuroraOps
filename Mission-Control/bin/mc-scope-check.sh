#!/usr/bin/env bash
# bin/mc-scope-check.sh — Detect file scope overlaps between two ship tasks
# Usage: mc-scope-check.sh <taskid_a> <taskid_b>
# Exits 0 if no overlap, 1 if overlap detected.
MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

TASK_A="${1:?mc-scope-check: task A ID required}"
TASK_B="${2:?mc-scope-check: task B ID required}"

worktree_a=$(grep "^- worktree:" "${MC_HOME}/state/${TASK_A}.md" 2>/dev/null | awk '{print $3}' || echo "")
worktree_b=$(grep "^- worktree:" "${MC_HOME}/state/${TASK_B}.md" 2>/dev/null | awk '{print $3}' || echo "")

if [[ -z "$worktree_a" || -z "$worktree_b" ]]; then
  echo "mc-scope-check: could not determine worktrees for ${TASK_A} / ${TASK_B}" >&2
  exit 2
fi

# Get changed files relative to HEAD for each worktree
files_a=$(cd "$worktree_a" && git diff --name-only HEAD 2>/dev/null | sort)
files_b=$(cd "$worktree_b" && git diff --name-only HEAD 2>/dev/null | sort)

overlap=$(comm -12 <(echo "$files_a") <(echo "$files_b"))

if [[ -n "$overlap" ]]; then
  echo "mc-scope-check: OVERLAP detected between ${TASK_A} and ${TASK_B}:" >&2
  echo "$overlap" >&2
  exit 1
fi

echo "mc-scope-check: no overlap between ${TASK_A} and ${TASK_B}" >&2
exit 0
