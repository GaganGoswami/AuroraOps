#!/usr/bin/env bash
# stages/04-lint.sh — Language-aware linting stage (diff-aware)

set -euo pipefail

CHANGED_FILES="${CHANGED_FILES:-}"

run_lint_stage() {
  echo "checkpoint [lint]: detecting changed file types..." >&2

  local files_changed
  if [[ -n "$CHANGED_FILES" ]]; then
    files_changed="$CHANGED_FILES"
  else
    files_changed=$(git diff --name-only HEAD~1 HEAD 2>/dev/null || git diff --name-only HEAD 2>/dev/null || echo "")
  fi

  if [[ -z "$files_changed" ]]; then
    echo "checkpoint [lint]: SKIP — no changed files" >&2
    return 0
  fi

  local overall_exit=0

  # ── TypeScript / JavaScript ──────────────────────────────────────────
  if echo "$files_changed" | grep -qE '\.(ts|tsx|js|jsx|mjs|cjs)$'; then
    if command -v eslint &>/dev/null; then
      local ts_files
      ts_files=$(echo "$files_changed" | grep -E '\.(ts|tsx|js|jsx|mjs|cjs)$' | while read -r f; do [[ -f "$f" ]] && echo "$f"; done)
      if [[ -n "$ts_files" ]]; then
        echo "checkpoint [lint]: running eslint on changed JS/TS files..." >&2
        echo "$ts_files" | xargs eslint --no-eslintrc --env es2022 --parser-options ecmaVersion:2022 \
          2>/dev/null || { echo "checkpoint [lint]: eslint found issues" >&2; overall_exit=1; }
      fi
    elif command -v npx &>/dev/null && [[ -f ".eslintrc*" || -f "eslint.config.*" ]]; then
      local ts_files
      ts_files=$(echo "$files_changed" | grep -E '\.(ts|tsx|js|jsx|mjs|cjs)$' | while read -r f; do [[ -f "$f" ]] && echo "$f"; done)
      [[ -n "$ts_files" ]] && echo "$ts_files" | xargs npx eslint 2>/dev/null || overall_exit=1
    fi
  fi

  # ── Python ───────────────────────────────────────────────────────────
  if echo "$files_changed" | grep -qE '\.py$'; then
    local py_files
    py_files=$(echo "$files_changed" | grep '\.py$' | while read -r f; do [[ -f "$f" ]] && echo "$f"; done)
    if [[ -n "$py_files" ]]; then
      if command -v ruff &>/dev/null; then
        echo "checkpoint [lint]: running ruff on changed .py files..." >&2
        echo "$py_files" | xargs ruff check --no-cache 2>&1 || { echo "checkpoint [lint]: ruff found issues" >&2; overall_exit=1; }
      elif command -v flake8 &>/dev/null; then
        echo "checkpoint [lint]: running flake8 on changed .py files..." >&2
        echo "$py_files" | xargs flake8 --max-line-length=120 2>&1 || { echo "checkpoint [lint]: flake8 found issues" >&2; overall_exit=1; }
      fi
    fi
  fi

  # ── Go ───────────────────────────────────────────────────────────────
  if echo "$files_changed" | grep -qE '\.go$' && command -v golangci-lint &>/dev/null; then
    echo "checkpoint [lint]: running golangci-lint on changed .go files..." >&2
    golangci-lint run --fast 2>&1 || { echo "checkpoint [lint]: golangci-lint found issues" >&2; overall_exit=1; }
  elif echo "$files_changed" | grep -qE '\.go$' && command -v go &>/dev/null; then
    echo "checkpoint [lint]: running go vet on changed .go files..." >&2
    go vet ./... 2>&1 || { echo "checkpoint [lint]: go vet found issues" >&2; overall_exit=1; }
  fi

  # ── Shell ────────────────────────────────────────────────────────────
  if echo "$files_changed" | grep -qE '\.sh$' && command -v shellcheck &>/dev/null; then
    local sh_files
    sh_files=$(echo "$files_changed" | grep '\.sh$' | while read -r f; do [[ -f "$f" ]] && echo "$f"; done)
    if [[ -n "$sh_files" ]]; then
      echo "checkpoint [lint]: running shellcheck on changed .sh files..." >&2
      echo "$sh_files" | xargs shellcheck -S warning 2>&1 || { echo "checkpoint [lint]: shellcheck found issues" >&2; overall_exit=1; }
    fi
  fi

  if [[ "$overall_exit" -eq 0 ]]; then
    echo "checkpoint [lint]: PASS" >&2
  else
    echo "checkpoint [lint]: FAIL" >&2
  fi
  return "$overall_exit"
}

run_lint_stage
