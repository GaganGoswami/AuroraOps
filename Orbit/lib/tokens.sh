#!/usr/bin/env bash
# lib/tokens.sh — Token tracking and budget enforcement for Orbit

TOKENS_CUMULATIVE=0
ITERATIONS_COMPLETED=0

# Extract token count from agent output.
# Supports Claude Code JSON output and a char-length fallback.
tokens_extract() {
  local output_file="$1"
  local tokens=0

  # Try to parse Claude Code structured JSON (--output-format json)
  if command -v python3 &>/dev/null && [[ -f "$output_file" ]]; then
    tokens=$(python3 - "$output_file" <<'PYEOF' 2>/dev/null
import sys, json, re
path = sys.argv[1]
with open(path, 'r', errors='replace') as f:
    content = f.read()
# Try structured JSON result block
try:
    # gnhf/Claude Code emits a JSON result on last line
    for line in reversed(content.splitlines()):
        line = line.strip()
        if line.startswith('{'):
            d = json.loads(line)
            usage = d.get('usage') or d.get('token_usage') or {}
            total = usage.get('input_tokens',0) + usage.get('output_tokens',0)
            if total > 0:
                print(total)
                sys.exit(0)
except Exception:
    pass
# Fallback: grep for token patterns
m = re.search(r'"input_tokens"\s*:\s*(\d+).*?"output_tokens"\s*:\s*(\d+)', content)
if m:
    print(int(m.group(1)) + int(m.group(2)))
    sys.exit(0)
m = re.search(r'tokens[:\s]+(\d+)', content, re.IGNORECASE)
if m:
    print(m.group(1))
    sys.exit(0)
# Last resort: estimate from char count
print(max(1, len(content) // 4))
PYEOF
    )
  fi

  # Final fallback: estimate from file size
  if [[ -z "$tokens" || "$tokens" -eq 0 ]]; then
    local char_count
    char_count=$(wc -c < "$output_file" 2>/dev/null || echo 1000)
    tokens=$(( char_count / 4 ))
  fi

  echo "${tokens:-0}"
}

# Estimate pre-flight token cost of an objective
tokens_preflight_estimate() {
  local repo_path="${1:-.}"
  local file_count loc

  file_count=$(git -C "$repo_path" ls-files 2>/dev/null | wc -l | tr -d ' ')
  loc=$(git -C "$repo_path" ls-files 2>/dev/null | xargs wc -l 2>/dev/null | tail -1 | awk '{print $1}' || echo 500)

  # Heuristic: 500 tokens per 1000 LOC for context + 2000 tokens per iteration × 5 estimated iterations
  echo $(( (loc / 1000 * 500) + (5 * 2000) + (file_count * 10) ))
}

# Check if token budget is exceeded
tokens_budget_exceeded() {
  local budget="$1"
  [[ "$budget" -gt 0 ]] || return 1  # 0 = unlimited
  [[ "$TOKENS_CUMULATIVE" -ge "$budget" ]]
}

# Format a token count for human display
tokens_format() {
  local n="$1"
  if [[ "$n" -ge 1000000 ]]; then
    printf "%.1fM" "$(echo "scale=1; $n / 1000000" | bc)"
  elif [[ "$n" -ge 1000 ]]; then
    printf "%.1fk" "$(echo "scale=1; $n / 1000" | bc)"
  else
    echo "$n"
  fi
}
