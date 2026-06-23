# Checkpoint

**Pre-push quality pipeline for AuroraOps.**

Checkpoint runs a staged validation pipeline on a branch before it is pushed to origin. It runs inside a disposable git worktree, so the original workspace is never modified. Failing a stage blocks the push.

## Pipeline stages

| # | Stage | Cached? | Fails? |
|---|---|---|---|
| 0 | `secrets` | Never | Hard fail — blocks push |
| 1 | `review` | Yes | Hard fail on HIGH severity |
| 2 | `test` | Yes | Hard fail if tests fail |
| 3 | `docs` | Yes (diff-aware) | Advisory only |
| 4 | `lint` | Yes (diff-aware) | Hard fail on lint errors |

After all stages pass, Checkpoint pushes the branch and opens a PR via `gh pr create`.

## Installation

```bash
ln -sf "$(pwd)/Checkpoint/checkpoint" /usr/local/bin/checkpoint
```

## Commands

```
checkpoint init                 Install the post-receive git hook for the local bare repo
checkpoint run [branch]         Run the full pipeline on branch (default: current branch)
checkpoint status               Show pipeline status for the current branch
checkpoint cache clear          Clear the cache for the current commit
```

## Quick start

```bash
# 1. Initialize Checkpoint in your repo
cd /path/to/your/repo
checkpoint init

# 2. Run the pipeline on your feature branch
checkpoint run feature/my-feature

# 3. On success: branch is pushed, PR is opened automatically
```

## Stage details

### Stage 0 — Secrets (never cached)

Uses (in preference order):
1. `detect-secrets` — if installed
2. `trufflehog` — if installed
3. Built-in regex grep (API key, token, password patterns)

Always runs. Regex patterns are conservative to avoid false negatives.

### Stage 1 — AI Code Review

Token-capped at `CHECKPOINT_REVIEW_TOKENS=8000` tokens by default. The diff is truncated to `review_tokens * 4` chars before being sent to the agent.

Set `CHECKPOINT_SKIP_REVIEW=1` to disable, or ensure the agent CLI is available.

### Stage 2 — Tests

Auto-detects your test framework:
- `package.json` → npm test / jest / vitest
- `go.mod` → go test ./...
- `Cargo.toml` → cargo test
- `pyproject.toml` / `pytest.ini` → pytest
- `Makefile` with test target → make test

### Stage 3 — Docs (advisory)

Runs only if documentation files changed (`.md`, `.py`, `.ts`, `README`, etc.). Checks:
- README existence
- Broken markdown links
- CHANGELOG entry on semver bump

Never hard-fails.

### Stage 4 — Lint (diff-aware)

Runs the appropriate linter for each changed file type:
- JS/TS → eslint
- Python → ruff, then flake8
- Go → golangci-lint, then go vet
- Shell → shellcheck

## Caching

Checkpoint caches stage results per commit SHA. If the same commit has already passed a stage, it is skipped with `[CACHE HIT]`.

```bash
checkpoint cache clear          # clear cache for current commit SHA
checkpoint cache clear abc123   # clear cache for specific SHA
```

## Environment variables

| Variable | Default | Description |
|---|---|---|
| `CHECKPOINT_REVIEW_TOKENS` | `8000` | Token budget for AI review |
| `CHECKPOINT_SKIP_REVIEW` | `0` | Set to `1` to skip review stage |
| `CHECKPOINT_CACHE_DIR` | `~/.auroraops/cache/checkpoint` | Cache directory |
| `CHECKPOINT_PR_BASE` | `main` | Base branch for PR creation |

## Adding custom stages

Create a script at `stages/05-custom.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
# CHANGED_FILES is exported by checkpoint
echo "[custom] running custom checks..."
# Exit 0 = PASS, exit 1 = FAIL
```

Checkpoint auto-discovers scripts in `stages/` in numeric order.

## Events emitted

- `checkpoint.stage.start` — includes stage name and commit SHA
- `checkpoint.stage.end` — includes result, duration_ms, cached flag
- `checkpoint.stage.cache_hit`
- `checkpoint.pipeline.end` — includes overall result
