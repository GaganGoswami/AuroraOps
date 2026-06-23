#!/usr/bin/env bash
# bin/mc-status.sh — Print fleet status to stderr
MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

printf "%-20s %-10s %-20s %-12s %s\n" "TASK" "TYPE" "STATUS" "TOKENS" "MODEL" >&2
printf "%-20s %-10s %-20s %-12s %s\n" "----" "----" "------" "------" "-----" >&2

found=0
for status_file in "${MC_HOME}/state/"*.md; do
  [[ -f "$status_file" ]] || continue
  task_id=$(basename "$status_file" .md)
  type_val=$(grep "^- type:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "?")
  status_val=$(grep "^- status:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "?")
  budget=$(grep "^- token_budget:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "0")
  used=$(grep "^- tokens_used:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "0")
  model_val=$(grep "^- model:" "$status_file" 2>/dev/null | awk '{print $3}' || echo "?")
  token_str="${used}/${budget}"
  printf "%-20s %-10s %-20s %-12s %s\n" "$task_id" "$type_val" "$status_val" "$token_str" "$model_val" >&2
  ((found++))
done

[[ $found -eq 0 ]] && echo "  (no crewmates)" >&2
