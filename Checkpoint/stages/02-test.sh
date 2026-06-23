#!/usr/bin/env bash
# stages/02-test.sh — Test runner stage
# Detects the project type and runs the appropriate test suite.

set -euo pipefail

run_test_stage() {
  echo "checkpoint [test]: detecting test runner..." >&2

  local test_cmd=""

  # Detect test runner from project files
  if [[ -f package.json ]]; then
    local test_script
    test_script=$(python3 -c "import json; d=json.load(open('package.json')); print(d.get('scripts',{}).get('test',''))" 2>/dev/null || echo "")
    if [[ -n "$test_script" && "$test_script" != "echo \"Error: no test specified\" && exit 1" ]]; then
      test_cmd="npm test --silent 2>&1"
    elif command -v npx &>/dev/null; then
      [[ -f "jest.config.*" || -f "vitest.config.*" ]] && test_cmd="npx --yes jest --passWithNoTests 2>&1 || npx --yes vitest run 2>&1"
    fi
  elif [[ -f go.mod ]]; then
    test_cmd="go test ./... 2>&1"
  elif [[ -f Cargo.toml ]]; then
    test_cmd="cargo test 2>&1"
  elif [[ -f setup.py || -f pyproject.toml || -f pytest.ini ]]; then
    test_cmd="python3 -m pytest --tb=short -q 2>&1 || python3 -m unittest discover -q 2>&1"
  elif [[ -f Makefile ]] && grep -q "^test:" Makefile 2>/dev/null; then
    test_cmd="make test 2>&1"
  fi

  if [[ -z "$test_cmd" ]]; then
    echo "checkpoint [test]: SKIP — no test runner detected" >&2
    return 0
  fi

  echo "checkpoint [test]: running: ${test_cmd}" >&2
  local test_output exit_code=0
  test_output=$(eval "$test_cmd" 2>&1) || exit_code=$?

  if [[ "$exit_code" -ne 0 ]]; then
    echo "checkpoint [test]: FAIL" >&2
    echo "$test_output" | tail -40 >&2
    return 1
  fi

  echo "checkpoint [test]: PASS" >&2
  return 0
}

run_test_stage
