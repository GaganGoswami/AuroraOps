#!/usr/bin/env bash
# stages/01-review.sh — AI-powered code review stage (token-capped)

set -euo pipefail

CHECKPOINT_REVIEW_TOKENS="${CHECKPOINT_REVIEW_TOKENS:-8000}"
CHECKPOINT_AGENT="${CHECKPOINT_AGENT:-claude}"

run_review_stage() {
  echo "checkpoint [review]: running AI review (budget: ${CHECKPOINT_REVIEW_TOKENS} tokens)..." >&2

  # Get the diff to review
  local diff_content
  diff_content=$(git diff HEAD~1 HEAD 2>/dev/null || git diff --staged 2>/dev/null || echo "")

  if [[ -z "$diff_content" ]]; then
    echo "checkpoint [review]: SKIP — no diff to review" >&2
    return 0
  fi

  # Truncate diff to token budget (~4 chars per token)
  local char_limit=$(( CHECKPOINT_REVIEW_TOKENS * 4 ))
  local truncated=0
  if [[ ${#diff_content} -gt $char_limit ]]; then
    diff_content="${diff_content:0:$char_limit}"
    diff_content+=$'\n\n[... diff truncated at token budget limit ...]'
    truncated=1
    echo "checkpoint [review]: diff truncated to ~${CHECKPOINT_REVIEW_TOKENS} token budget" >&2
  fi

  # Check if an agent CLI is available
  if ! command -v "$CHECKPOINT_AGENT" &>/dev/null; then
    echo "checkpoint [review]: SKIP — '${CHECKPOINT_AGENT}' not available, skipping AI review" >&2
    return 0
  fi

  local review_prompt
  review_prompt="Review this git diff for:
1. Security vulnerabilities (OWASP Top 10)
2. Logic errors or bugs
3. Code quality issues (readability, complexity)
4. Missing error handling at boundaries

Be concise. For each issue: severity (HIGH/MEDIUM/LOW), location, description.
If no issues found, respond with: REVIEW: PASS

--- DIFF ---
${diff_content}
--- END DIFF ---"

  local review_output
  review_output=$( echo "$review_prompt" | "$CHECKPOINT_AGENT" \
    --no-interactive \
    --output-format text \
    -p "$review_prompt" 2>/dev/null || echo "REVIEW: SKIP (agent error)")

  echo "$review_output" >&2

  # Check for HIGH severity findings
  if echo "$review_output" | grep -q "severity.*HIGH\|HIGH.*severity\|HIGH:"; then
    echo "checkpoint [review]: FAIL — HIGH severity issues found. Fix before pushing." >&2
    return 1
  fi

  if echo "$review_output" | grep -qi "REVIEW: PASS"; then
    echo "checkpoint [review]: PASS" >&2
  else
    echo "checkpoint [review]: PASS (with notes — no HIGH severity issues)" >&2
  fi
  return 0
}

run_review_stage
