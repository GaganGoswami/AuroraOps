#!/usr/bin/env bash
# bin/mc-bootstrap.sh — Mission-Control session bootstrap
# Checks tools, refreshes projects, reconciles in-flight tasks, starts watcher.

set -euo pipefail

MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=../lib/events.sh
source "${MC_HOME}/lib/events.sh" 2>/dev/null || true

echo "mission-control: bootstrapping..." >&2
echo "" >&2

# ── Tool checks ──────────────────────────────────────────────────────────────
check_tool() {
  local name="$1"
  local required="${2:-1}"
  if command -v "$name" &>/dev/null; then
    echo "  ✓ ${name}" >&2
  elif [[ "$required" -eq 1 ]]; then
    echo "  ✗ ${name} — REQUIRED. Install it first." >&2
    return 1
  else
    echo "  ~ ${name} — optional (not found)" >&2
  fi
}

echo "Checking toolchain:" >&2
check_tool "tmux"
check_tool "git"
check_tool "gh" 0
check_tool "claude" 0
check_tool "codex" 0
check_tool "python3"
echo "" >&2

# Check AuroraOps tools
for tool in launchpad orbit checkpoint; do
  local_tool="${MC_HOME}/../${tool^}/${tool}"
  if [[ -f "$local_tool" ]]; then
    echo "  ✓ ${tool} (local: ${local_tool})" >&2
  elif command -v "$tool" &>/dev/null; then
    echo "  ✓ ${tool}" >&2
  else
    echo "  ~ ${tool} — AuroraOps tool not found (some features limited)" >&2
  fi
done
echo "" >&2

# ── Ensure state directories ─────────────────────────────────────────────────
mkdir -p \
  "${MC_HOME}/data" \
  "${MC_HOME}/state" \
  "${MC_HOME}/notes" \
  "${MC_HOME}/data/notes" \
  "${MC_HOME}/data/briefs" \
  "${MC_HOME}/projects"

# Initialize data files if absent
[[ -f "${MC_HOME}/data/tasks.md" ]]    || cp "${MC_HOME}/data/tasks.md.example" "${MC_HOME}/data/tasks.md" 2>/dev/null || \
  printf "# Tasks\n\n| id | description | type | status | crewmate | model | tokens_budgeted | tokens_used |\n|---|---|---|---|---|---|---|---|\n" > "${MC_HOME}/data/tasks.md"

[[ -f "${MC_HOME}/data/projects.md" ]] || cp "${MC_HOME}/data/projects.md.example" "${MC_HOME}/data/projects.md" 2>/dev/null || \
  printf "# Projects\n\n<!-- Add your projects here. See AGENTS.md for schema. -->\n" > "${MC_HOME}/data/projects.md"

[[ -f "${MC_HOME}/data/knowledge.md" ]] || \
  printf "# Knowledge Board\n\n## Architectural Decisions\n\n## Known Constraints\n\n## Resolved Ambiguities\n\n## Scout Discoveries\n\n" > "${MC_HOME}/data/knowledge.md"

[[ -f "${MC_HOME}/data/alerts.md" ]] || printf "# Alerts\n\n" > "${MC_HOME}/data/alerts.md"

# ── Clone projects ────────────────────────────────────────────────────────────
echo "Refreshing project clones:" >&2
while IFS= read -r line; do
  if [[ "$line" =~ ^-\ local_path:\ (.+) ]]; then
    local_path="${BASH_REMATCH[1]}"
    full_path="${MC_HOME}/${local_path}"
    if [[ -d "$full_path/.git" ]]; then
      echo "  refreshing ${local_path}..." >&2
      (cd "$full_path" && git fetch origin --quiet 2>/dev/null && \
       git -c advice.detachedHead=false checkout origin/HEAD --detach --quiet 2>/dev/null) || \
       echo "    (refresh failed — using existing)" >&2
    fi
  fi
done < "${MC_HOME}/data/projects.md" 2>/dev/null || true
echo "" >&2

# ── Reconcile in-flight tasks ─────────────────────────────────────────────────
echo "Checking for in-flight tasks from previous session:" >&2
local in_flight=0
for status_file in "${MC_HOME}/state/"*.md; do
  [[ -f "$status_file" ]] || continue
  local task_id
  task_id=$(basename "$status_file" .md)
  local task_status
  task_status=$(grep "^- status:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "unknown")
  if [[ "$task_status" == "running" || "$task_status" == "blocked" ]]; then
    echo "  in-flight: ${task_id} (${task_status})" >&2
    ((in_flight++))
    # Check if tmux window still exists
    if tmux list-windows -F "#{window_name}" 2>/dev/null | grep -q "^mc-${task_id}$"; then
      echo "    → tmux window mc-${task_id} still alive" >&2
    else
      echo "    → tmux window mc-${task_id} MISSING — crewmate may have crashed" >&2
      # Mark as needs-reconcile
      sed -i'' "s/^- status: running/- status: reconcile-needed/" "$status_file" 2>/dev/null || true
    fi
  fi
done
if [[ "$in_flight" -eq 0 ]]; then
  echo "  (no in-flight tasks)" >&2
fi
echo "" >&2

# ── Start watcher ─────────────────────────────────────────────────────────────
echo "Starting fleet watcher..." >&2
"${MC_HOME}/bin/mc-watch.sh" &
echo "  watcher PID: $!" >&2
echo "" >&2

emit_event "mission.bootstrap.complete" \
  "{\"in_flight_tasks\":${in_flight:-0},\"mc_home\":\"${MC_HOME}\"}"

echo "mission-control: ready. Fleet status:" >&2
"${MC_HOME}/bin/mc-status.sh" 2>/dev/null || true
