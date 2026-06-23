#!/usr/bin/env bash
# lib/notes.sh — notes.md tiered memory manager for Orbit
# Enforces a three-section structure and guards against context window bloat.

NOTES_MAX_TOKENS="${NOTES_MAX_TOKENS:-4000}"  # ~16KB chars
NOTES_FILE="${NOTES_FILE:-notes.md}"

# Initialize notes.md with the required section structure if absent
notes_init() {
  local token_budget="${1:-0}"
  local session_id="${AURORAOPS_SESSION_ID:-unknown}"
  local existing=""
  [[ -f "$NOTES_FILE" ]] && existing=$(cat "$NOTES_FILE")

  if ! grep -q "^## Budget" "$NOTES_FILE" 2>/dev/null; then
    {
      printf "## Budget\n"
      printf -- "- estimated_tokens: 0\n"
      printf -- "- token_budget: %s\n" "$token_budget"
      printf -- "- tokens_used: 0\n"
      printf -- "- iterations_completed: 0\n"
      printf -- "- session_id: %s\n" "$session_id"
      printf "\n"
      printf "## Active Plan\n"
      [[ -n "$existing" ]] && printf "%s\n" "$existing"
      printf "\n"
      printf "## Completed Steps\n\n"
      printf "## History Summary\n\n"
    } > "$NOTES_FILE"
  fi
}

# Update the Budget block in notes.md
notes_update_budget() {
  local tokens_used="$1"
  local iterations="$2"
  [[ -f "$NOTES_FILE" ]] || return

  # Use Python for reliable in-place edit
  python3 - "$NOTES_FILE" "$tokens_used" "$iterations" <<'PYEOF'
import sys, re
path, tokens_used, iterations = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, 'r') as f:
    content = f.read()
content = re.sub(r'^- tokens_used: .*', f'- tokens_used: {tokens_used}', content, flags=re.MULTILINE)
content = re.sub(r'^- iterations_completed: .*', f'- iterations_completed: {iterations}', content, flags=re.MULTILINE)
with open(path, 'w') as f:
    f.write(content)
PYEOF
}

# Move a completed step summary from Active Plan to Completed Steps
notes_archive_step() {
  local step_summary="$1"
  [[ -f "$NOTES_FILE" ]] || return
  printf "\n- %s\n" "$step_summary" >> "$NOTES_FILE"
  # Append to Completed Steps section in-place via Python
  python3 - "$NOTES_FILE" "$step_summary" <<'PYEOF'
import sys, re
path, step = sys.argv[1], sys.argv[2]
with open(path, 'r') as f:
    content = f.read()
content = re.sub(
    r'(## Completed Steps\n)',
    r'\1- ' + step + '\n',
    content, count=1
)
with open(path, 'w') as f:
    f.write(content)
PYEOF
}

# Guard: compress notes.md if it exceeds token threshold
notes_guard_size() {
  [[ -f "$NOTES_FILE" ]] || return
  local char_count
  char_count=$(wc -c < "$NOTES_FILE")
  local estimated_tokens=$(( char_count / 4 ))

  if [[ "$estimated_tokens" -gt "$NOTES_MAX_TOKENS" ]]; then
    echo "orbit [notes]: notes.md (~${estimated_tokens} tokens) exceeds limit (${NOTES_MAX_TOKENS}). Compressing..." >&2
    _compress_notes
    emit_event "orbit.notes.compressed" \
      "{\"before_tokens\":${estimated_tokens},\"limit\":${NOTES_MAX_TOKENS}}"
  fi
}

# Extract a named section from notes.md
notes_section() {
  local section="$1"
  python3 - "$NOTES_FILE" "$section" <<'PYEOF'
import sys, re
path, section = sys.argv[1], sys.argv[2]
try:
    with open(path, 'r') as f:
        content = f.read()
    # Match from ## <section> to the next ## header (or end)
    pattern = r'(?:^|\n)## ' + re.escape(section) + r'\n(.*?)(?=\n## |\Z)'
    m = re.search(pattern, content, re.DOTALL)
    print(m.group(1).strip() if m else '')
except Exception:
    pass
PYEOF
}

_compress_notes() {
  local budget_section active_plan_section completed_steps_section
  budget_section=$(notes_section "Budget")
  active_plan_section=$(notes_section "Active Plan")
  completed_steps_section=$(notes_section "Completed Steps")

  # Summarize completed steps using the agent if available
  local summary=""
  local agent_cmd="${ORBIT_AGENT:-claude}"
  if command -v "$agent_cmd" &>/dev/null && [[ -n "$completed_steps_section" ]]; then
    summary=$(echo "$completed_steps_section" | \
      "$agent_cmd" --no-interactive \
        -p "Summarize the following completed work in 150 words or less, preserving key outcomes and any blockers:" \
        2>/dev/null | head -40 || echo "(summary unavailable)")
  else
    summary=$(echo "$completed_steps_section" | head -20)
    summary+="
... (truncated for context window)"
  fi

  # Rebuild notes.md
  {
    printf "## Budget\n%s\n\n" "$budget_section"
    printf "## Active Plan\n%s\n\n" "$active_plan_section"
    printf "## Completed Steps\n\n"
    printf "## History Summary\n%s\n" "$summary"
  } > "$NOTES_FILE"
}
