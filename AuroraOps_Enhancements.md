## Plan: AuroraOps Framework — Agent-Ready Implementation Plan

**TL;DR:** Implement 8 enhancement groups across 5 repos (`Launchpad`, `Orbit`, `Checkpoint`, `Mission-Control`, `Lens`). The centerpiece is a formal token economy — a cross-cutting accounting system with budget enforcement, model routing, and cost dashboards. All state remains plain-text and git-native. No databases. No breaking changes to existing CLI interfaces.

---

## Pre-Conditions (Agent: Do These First)

Before starting any phase, the implementing agent must:

1. Clone all 5 repos locally: `GaganGoswami/Mission-Control`, `GaganGoswami/Launchpad`, `GaganGoswami/Orbit`, `GaganGoswami/Checkpoint`, `GaganGoswami/Lens`
2. In each repo, run `git log --oneline -10` and `ls -la` to understand the current file layout and entry-point scripts
3. Identify the primary shell script or CLI entry point in each repo (e.g., `orbit.sh`, `checkpoint`, `launchpad`) — all file path references below assume these exist and the agent must locate them before editing
4. Create a working branch in each repo: `enhancement/token-economy-and-improvements`

---

## Phase 1 — Shared Accounting Infrastructure (Implement First — All Other Phases Depend on This)

**Goal:** Create the shared token accounting system that Orbit, Mission-Control, and Checkpoint all write to. This is a set of plain-text files and a small shared shell library.

### Step 1.1 — Create the global AuroraOps state directory

```
~/.auroraops/
  events.jsonl          # append-only structured event log
  session-cost.md       # human-readable session cost summary (regenerated at end)
  cache/
    checkpoint/         # stage result cache (keyed by commit hash)
```

**Implementation:** Add the following initialization block to the top-level entry script of both `Orbit` and `Mission-Control`. If a shared `lib/` or `common/` directory exists in either repo, place it there as `lib/auroraops-init.sh` and source it:

```bash
# auroraops-init.sh
AURORAOPS_DIR="${HOME}/.auroraops"
AURORAOPS_EVENTS="${AURORAOPS_DIR}/events.jsonl"
AURORAOPS_CACHE="${AURORAOPS_DIR}/cache/checkpoint"
mkdir -p "${AURORAOPS_DIR}" "${AURORAOPS_CACHE}"
```

### Step 1.2 — Create the shared event-emit function

Create `lib/emit-event.sh` in both `Orbit` and `Mission-Control` (or in a shared location if the repos share a `lib/`):

```bash
# emit_event(event_type, payload_json)
# Example: emit_event "orbit.iteration.complete" '{"tokens":1200,"iteration":3}'
emit_event() {
  local event_type="$1"
  local payload="$2"
  local timestamp
  timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  printf '{"ts":"%s","type":"%s","session":"%s","payload":%s}\n' \
    "$timestamp" "$event_type" "${AURORAOPS_SESSION_ID:-unknown}" "$payload" \
    >> "${AURORAOPS_EVENTS}"
}
```

`AURORAOPS_SESSION_ID` must be set at session start: `export AURORAOPS_SESSION_ID="$(date +%s)-$$"`

**Events to emit at this stage (wire these up in Phase 2-4):**

| Event type | Emitted by | Key payload fields |
|---|---|---|
| `launchpad.worktree.allocated` | Launchpad | `worktree_path`, `pool_slot` |
| `launchpad.worktree.released` | Launchpad | `worktree_path`, `duration_seconds` |
| `orbit.loop.start` | Orbit | `objective_hash`, `token_budget`, `iteration_limit` |
| `orbit.iteration.complete` | Orbit | `iteration`, `tokens_used`, `tokens_cumulative`, `commit_sha` |
| `orbit.iteration.failed` | Orbit | `iteration`, `error`, `rolled_back_to` |
| `orbit.loop.end` | Orbit | `stop_reason`, `total_tokens`, `total_iterations` |
| `checkpoint.stage.start` | Checkpoint | `stage_name`, `commit_sha` |
| `checkpoint.stage.end` | Checkpoint | `stage_name`, `result`, `duration_ms`, `tokens_used` |
| `mission.crewmate.dispatched` | Mission-Control | `crewmate_id`, `task_id`, `model`, `token_budget` |
| `mission.crewmate.completed` | Mission-Control | `crewmate_id`, `task_id`, `tokens_used`, `status` |
| `lens.review.opened` | Lens | `artifact_path`, `session_id` |
| `lens.annotation.received` | Lens | `annotation_count`, `tokens_estimated` |

---

## Phase 2 — Token Economy in Orbit

**Repo:** `GaganGoswami/Orbit`  
**Primary file to modify:** The main loop script (locate via `ls` and `git log` — likely `orbit.sh` or `bin/orbit`)

### Step 2.1 — Add `--token-budget` CLI flag

Find where existing flags like `--max-iterations` or `--worktree` are parsed (look for `getopts` or `case "$1"` blocks). Add:

```bash
--token-budget)
  TOKEN_BUDGET="$2"
  shift 2
  ;;
```

Default: `TOKEN_BUDGET=0` (0 = no limit). Store in a local var that the loop checks each iteration.

### Step 2.2 — Add pre-flight token estimation

Before the first loop iteration, insert a pre-flight block that estimates the token cost of the objective. This runs once, immediately after context is loaded:

**Algorithm:**
1. Count the number of tracked files in the worktree: `git ls-files | wc -l` → `FILE_COUNT`
2. Count total lines of code: `git ls-files | xargs wc -l 2>/dev/null | tail -1 | awk '{print $1}'` → `LOC`
3. Estimate using a simple heuristic table:

```bash
# Rough token estimate heuristic (tune based on observed runs)
estimate_tokens() {
  local loc=$1
  local file_count=$2
  # Base: 500 tokens per 1000 LOC for context loading
  # Per iteration budget: 2000 tokens average
  # Assume 5 iterations for medium tasks
  echo $(( (loc / 1000 * 500) + (5 * 2000) ))
}
ESTIMATED_TOKENS=$(estimate_tokens "$LOC" "$FILE_COUNT")
```

4. Write to `notes.md` as a header block (prepend, don't append — it should be at the top):

```markdown
## Budget
- estimated_tokens: 12500
- token_budget: 50000
- tokens_used: 0
- iterations_completed: 0
- session_id: 1750000000-12345
```

5. Emit event: `emit_event "orbit.loop.start" "{\"token_budget\":${TOKEN_BUDGET},\"estimated_tokens\":${ESTIMATED_TOKENS}}"`

### Step 2.3 — Per-iteration token extraction and ledger update

After each successful agent invocation, extract the token count from the agent's output. The extraction method depends on the agent CLI:

- **Claude Code:** Parse the last line or JSON output for `input_tokens` and `output_tokens` fields. Run the agent with a flag that produces structured output if available (e.g., `--output-format json`). If not available, grep for token count patterns in stderr: `grep -oP 'tokens: \K[0-9]+'`
- **Fallback:** If no token metadata is available, estimate based on output length: `ITERATION_TOKENS=$(wc -w <<< "$AGENT_OUTPUT" | awk '{print int($1 * 1.3)}')`

After extraction, update the `## Budget` block in `notes.md`:

```bash
update_budget_in_notes() {
  local tokens_this_iteration=$1
  TOKENS_CUMULATIVE=$(( TOKENS_CUMULATIVE + tokens_this_iteration ))
  ITERATIONS_COMPLETED=$(( ITERATIONS_COMPLETED + 1 ))
  
  # In-place update of the Budget block using sed
  sed -i "s/^- tokens_used: .*/- tokens_used: ${TOKENS_CUMULATIVE}/" notes.md
  sed -i "s/^- iterations_completed: .*/- iterations_completed: ${ITERATIONS_COMPLETED}/" notes.md
}
```

Emit event: `emit_event "orbit.iteration.complete" "{\"iteration\":${ITERATIONS_COMPLETED},\"tokens_used\":${ITERATION_TOKENS},\"tokens_cumulative\":${TOKENS_CUMULATIVE}}"`

### Step 2.4 — Budget-aware stop condition

In the loop's stop-condition check (where iteration count is currently checked), add a parallel token check:

```bash
check_stop_conditions() {
  # Existing: max iterations
  if [[ $ITERATIONS_COMPLETED -ge $MAX_ITERATIONS ]]; then
    STOP_REASON="max_iterations_reached"
    return 0
  fi
  # New: token budget
  if [[ $TOKEN_BUDGET -gt 0 && $TOKENS_CUMULATIVE -ge $TOKEN_BUDGET ]]; then
    STOP_REASON="token_budget_exhausted"
    # Write stop reason to notes.md
    echo -e "\n## Stop\nReason: token_budget_exhausted. Used: ${TOKENS_CUMULATIVE}/${TOKEN_BUDGET}" >> notes.md
    return 0
  fi
  return 1
}
```

On loop exit, emit: `emit_event "orbit.loop.end" "{\"stop_reason\":\"${STOP_REASON}\",\"total_tokens\":${TOKENS_CUMULATIVE},\"total_iterations\":${ITERATIONS_COMPLETED}}"`

### Step 2.5 — notes.md context size guard (prevents context window bloat)

Add this function, called at the top of every iteration before the agent is invoked:

```bash
guard_notes_context_size() {
  local notes_file="notes.md"
  local max_tokens=${NOTES_MAX_TOKENS:-4000}  # configurable via env var
  
  # Estimate token count: rough approximation is 1 token per 4 characters
  local char_count
  char_count=$(wc -c < "$notes_file")
  local estimated_tokens=$(( char_count / 4 ))
  
  if [[ $estimated_tokens -gt $max_tokens ]]; then
    # Extract sections
    local active_plan
    active_plan=$(awk '/^## Active Plan/,/^## [^A]/' "$notes_file" | head -n -1)
    local budget_section
    budget_section=$(awk '/^## Budget/,/^## [^B]/' "$notes_file" | head -n -1)
    
    # Summarize everything else by invoking agent with a compression prompt
    # Write a temp file with only the sections to compress
    local to_compress
    to_compress=$(grep -v "^## Active Plan\|^## Budget" "$notes_file")
    
    local summary
    summary=$(echo "$to_compress" | claude --no-interactive \
      -p "Summarize the following in 200 words or less, preserving key decisions and blockers:" \
      2>/dev/null || echo "## History Summary\n(summarization unavailable)")
    
    # Rebuild notes.md with: Budget + Active Plan (verbatim) + History Summary (compressed)
    {
      echo "$budget_section"
      echo ""
      echo "$active_plan"
      echo ""
      echo "## History Summary"
      echo "$summary"
    } > "$notes_file"
    
    emit_event "orbit.notes.compressed" "{\"before_tokens\":${estimated_tokens},\"max_tokens\":${max_tokens}}"
  fi
}
```

**Enforce section structure:** At the start of every Orbit session, if `notes.md` does not contain the three required section headers, inject them:

```bash
initialize_notes_structure() {
  if ! grep -q "^## Active Plan" notes.md 2>/dev/null; then
    # Prepend structure headers to existing content
    local existing_content
    existing_content=$(cat notes.md 2>/dev/null || echo "")
    {
      echo "## Budget"
      echo "- estimated_tokens: 0"
      echo "- token_budget: ${TOKEN_BUDGET}"
      echo "- tokens_used: 0"
      echo "- iterations_completed: 0"
      echo ""
      echo "## Active Plan"
      echo "$existing_content"
      echo ""
      echo "## Completed Steps"
      echo ""
      echo "## History Summary"
    } > notes.md
  fi
}
```

**Verification for Phase 2:**
- Run `orbit --max-iterations 3 --token-budget 5000 "add a docstring to main.py"` in a test repo
- Confirm `notes.md` contains `## Budget` block after run
- Confirm `~/.auroraops/events.jsonl` contains `orbit.iteration.complete` events
- Confirm loop exits with `stop_reason: token_budget_exhausted` when budget is set below expected usage

---

## Phase 3 — Token Economy in Mission-Control

**Repo:** `GaganGoswami/Mission-Control`  
**Files to modify:** The dispatcher script (likely `scripts/dispatch.sh` or similar), the AFK daemon (likely `scripts/afk.sh` or `scripts/watcher.sh`), and `data/tasks.md` schema

### Step 3.1 — Extend `data/tasks.md` schema

Locate the existing `data/tasks.md`. It currently tracks task metadata. Add three new fields to every task entry. The format must be consistent with whatever delimiter/structure already exists. If tasks are in a Markdown table, add three columns. If they are YAML-like blocks, add three fields. Example for a Markdown table format:

**Before:**
```markdown
| id | description | status | crewmate | type |
```

**After:**
```markdown
| id | description | status | crewmate | type | model | tokens_budgeted | tokens_used |
```

For any existing rows, default `model` to `default`, `tokens_budgeted` to `0`, `tokens_used` to `0`.

### Step 3.2 — Extend `data/status/<crewmate>.md` schema

Each crewmate status file should include a token section. Append to the status file template (find the script that creates these files — look for `touch data/status/` or `echo > data/status/`):

```markdown
## Token Status
- budget: 50000
- used: 0
- last_updated: 2026-06-22T00:00:00Z
- burn_rate_per_iteration: 0
- progress_estimate_pct: 0
```

### Step 3.3 — Model routing in the dispatcher

Locate the dispatcher logic — the section where a crewmate is assigned a task and the agent CLI is invoked. Before invoking the agent, add a model selection step:

```bash
select_model_for_task() {
  local task_type="$1"         # "ship" or "scout"
  local token_budget="$2"      # numeric
  local project_model_tier     # read from projects.md
  
  # Read model_tier from data/projects.md for the active project
  # Look for a line like: model_tier: economy|standard|premium
  project_model_tier=$(grep "model_tier:" data/projects.md | awk '{print $2}' | head -1)
  project_model_tier="${project_model_tier:-standard}"
  
  case "${task_type}:${project_model_tier}" in
    scout:economy)    echo "claude-haiku-3" ;;
    scout:standard)   echo "claude-haiku-3" ;;
    scout:premium)    echo "claude-sonnet-4" ;;
    ship:economy)     echo "claude-sonnet-4" ;;
    ship:standard)    echo "claude-sonnet-4" ;;
    ship:premium)     echo "claude-opus-4" ;;
    *)                echo "claude-sonnet-4" ;;  # safe default
  esac
}
```

Pass the selected model to `Orbit` via a new env var or flag: `ORBIT_MODEL="claude-haiku-3" orbit --worktree ... --token-budget ...`

`Orbit`'s agent invocation must respect `ORBIT_MODEL` when set: replace the hardcoded agent model argument with `${ORBIT_MODEL:-claude-sonnet-4}`.

Also add `model_tier` to `data/projects.md` — insert a line in the projects configuration section. If `projects.md` is free-form markdown, add it as a field under each project heading:

```markdown
## Project: my-app
- repo: git@github.com:org/my-app.git
- delivery_mode: ship
- model_tier: standard          # economy | standard | premium
- token_budget_per_task: 50000
```

### Step 3.4 — AFK daemon budget alert

Locate the AFK daemon script (watcher). It currently monitors status files. Add a budget burn check to its monitoring loop:

```bash
check_budget_burn_alert() {
  local crewmate_id="$1"
  local status_file="data/status/${crewmate_id}.md"
  
  local budget used progress_pct burn_alert_threshold
  budget=$(grep "^- budget:" "$status_file" | awk '{print $3}')
  used=$(grep "^- used:" "$status_file" | awk '{print $3}')
  progress_pct=$(grep "^- progress_estimate_pct:" "$status_file" | awk '{print $3}')
  
  [[ -z "$budget" || "$budget" -eq 0 ]] && return  # no budget set, skip
  
  local pct_consumed=$(( used * 100 / budget ))
  
  # Alert if > 50% budget consumed AND < 30% progress
  if [[ $pct_consumed -gt 50 && ${progress_pct:-0} -lt 30 ]]; then
    # Write alert to a file that the first mate reads
    echo "[BUDGET ALERT] Crewmate ${crewmate_id}: ${pct_consumed}% budget consumed, ${progress_pct}% progress. Consider: pause, reassign, or increase budget." \
      >> data/alerts.md
    emit_event "mission.budget.alert" \
      "{\"crewmate\":\"${crewmate_id}\",\"pct_consumed\":${pct_consumed},\"progress_pct\":${progress_pct:-0}}"
  fi
}
```

Call this function inside the AFK daemon's monitoring loop for each active crewmate, alongside existing status checks.

### Step 3.5 — Fleet cost summary at session end

Create a new script `scripts/generate-cost-summary.sh`. The first mate calls this at session end (find the session teardown code):

```bash
#!/usr/bin/env bash
# Reads events.jsonl and tasks.md to produce data/session-cost.md

EVENTS="${HOME}/.auroraops/events.jsonl"
OUTPUT="data/session-cost.md"

echo "# Session Cost Summary" > "$OUTPUT"
echo "Generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$OUTPUT"
echo "" >> "$OUTPUT"

# Per-crewmate token totals from events
echo "## Token Usage by Crewmate" >> "$OUTPUT"
grep '"type":"mission.crewmate.completed"' "$EVENTS" | \
  python3 -c "
import sys, json
rows = [json.loads(l) for l in sys.stdin]
for r in rows:
    p = r.get('payload', {})
    print(f\"- {p.get('crewmate_id','?')}: {p.get('tokens_used',0):,} tokens (task: {p.get('task_id','?')})\")
" >> "$OUTPUT"

echo "" >> "$OUTPUT"
echo "## Fleet Total" >> "$OUTPUT"
grep '"type":"mission.crewmate.completed"' "$EVENTS" | \
  python3 -c "
import sys, json
total = sum(json.loads(l).get('payload', {}).get('tokens_used', 0) for l in sys.stdin)
print(f'- total_tokens_used: {total:,}')
" >> "$OUTPUT"
```

**Verification for Phase 3:**
- Dispatch two crewmates: one scout, one ship task
- Confirm scout receives `claude-haiku-3` (or configured economy model), ship receives `claude-sonnet-4`
- Confirm `data/tasks.md` has `tokens_used` updated after crewmate completion
- Confirm `data/session-cost.md` is generated at session end
- Manually set `used` > 50% of `budget` and `progress_estimate_pct` to 10 in a status file, confirm alert appears in `data/alerts.md`

---

## Phase 4 — Checkpoint Pipeline Improvements

**Repo:** `GaganGoswami/Checkpoint`  
**Files to modify:** The main pipeline runner (find via `git log` and `ls` — likely `checkpoint.sh`, `pipeline.sh`, or a `stages/` directory)

### Step 4.1 — Stage result caching by commit hash

Add caching at the top of each stage runner. Find the code that invokes each stage and wrap it:

```bash
run_stage_cached() {
  local stage_name="$1"
  local commit_sha="$2"
  shift 2
  local stage_cmd=("$@")
  
  local cache_key="${HOME}/.auroraops/cache/checkpoint/${commit_sha}_${stage_name}"
  
  if [[ -f "${cache_key}.pass" ]]; then
    echo "[Checkpoint] Stage '${stage_name}' already passed for ${commit_sha:0:8} (cached). Skipping."
    emit_event "checkpoint.stage.cache_hit" "{\"stage\":\"${stage_name}\",\"commit\":\"${commit_sha}\"}"
    return 0
  fi
  
  local start_ms
  start_ms=$(date +%s%3N)
  emit_event "checkpoint.stage.start" "{\"stage\":\"${stage_name}\",\"commit\":\"${commit_sha}\"}"
  
  if "${stage_cmd[@]}"; then
    touch "${cache_key}.pass"
    local end_ms
    end_ms=$(date +%s%3N)
    emit_event "checkpoint.stage.end" "{\"stage\":\"${stage_name}\",\"result\":\"pass\",\"duration_ms\":$((end_ms - start_ms))}"
    return 0
  else
    local end_ms
    end_ms=$(date +%s%3N)
    emit_event "checkpoint.stage.end" "{\"stage\":\"${stage_name}\",\"result\":\"fail\",\"duration_ms\":$((end_ms - start_ms))}"
    return 1
  fi
}
```

Replace every direct stage invocation with `run_stage_cached "<stage_name>" "$COMMIT_SHA" <original_command>`.

### Step 4.2 — Parallel Docs + Lint execution

Find where the Docs stage and Lint stage are called sequentially. Replace the sequential block with a parallel block:

```bash
# BEFORE (sequential):
run_stage_cached "docs"  "$SHA" run_docs_stage
run_stage_cached "lint"  "$SHA" run_lint_stage

# AFTER (parallel):
run_stage_cached "docs" "$SHA" run_docs_stage &
DOCS_PID=$!
run_stage_cached "lint" "$SHA" run_lint_stage &
LINT_PID=$!

wait $DOCS_PID; DOCS_RESULT=$?
wait $LINT_PID; LINT_RESULT=$?

if [[ $DOCS_RESULT -ne 0 || $LINT_RESULT -ne 0 ]]; then
  echo "[Checkpoint] Docs or Lint stage failed. Aborting."
  exit 1
fi
```

**Important:** Confirm that `run_docs_stage` and `run_lint_stage` do not write to the same files. If they do, make them write to separate temp directories first, then merge results.

### Step 4.3 — Diff-aware stage skipping

Before invoking Docs or Lint stages, inspect the diff to decide if the stage is relevant:

```bash
# Get list of changed files for this commit vs. base
CHANGED_FILES=$(git diff --name-only HEAD~1 HEAD 2>/dev/null || git diff --name-only HEAD)

should_run_docs_stage() {
  # Run docs stage only if any markdown, rst, docstring-heavy, or README files changed
  echo "$CHANGED_FILES" | grep -qE '\.(md|rst|txt|py|ts|js)$|README|CHANGELOG|docs/'
}

should_run_lint_stage() {
  # Always run lint if any source files changed — lint is cheap and critical
  echo "$CHANGED_FILES" | grep -qE '\.(py|ts|js|go|rs|sh|rb|java)$'
}

# Before parallelizing:
if should_run_docs_stage; then
  run_stage_cached "docs" "$SHA" run_docs_stage &
  DOCS_PID=$!
else
  echo "[Checkpoint] Docs stage skipped — no documentation files changed."
  DOCS_PID=""
fi
```

### Step 4.4 — Secrets scanning stage (new — runs first)

Add a new stage that runs before Review, Test, Docs, and Lint. It must be the first gate:

```bash
run_secrets_stage() {
  # Prefer detect-secrets if installed; fall back to simple regex scan
  if command -v detect-secrets &>/dev/null; then
    detect-secrets scan --baseline .secrets.baseline 2>/dev/null && return 0
    echo "[Checkpoint] detect-secrets found potential secrets. Aborting push."
    return 1
  fi
  
  # Fallback: grep for common secret patterns in changed files
  local secret_patterns='(api[_-]?key|api[_-]?secret|access[_-]?token|private[_-]?key|password|passwd|secret)[[:space:]]*[:=][[:space:]]*["\x27][A-Za-z0-9+/]{16,}'
  if echo "$CHANGED_FILES" | xargs grep -lEi "$secret_patterns" 2>/dev/null | grep -q .; then
    echo "[Checkpoint] Potential secret detected in changed files. Review and remove before pushing."
    echo "[Checkpoint] Run: grep -rEi '${secret_patterns}' <changed-files>"
    return 1
  fi
  return 0
}
```

Insert `run_stage_cached "secrets" "$SHA" run_secrets_stage` as the very first stage, before Review.

### Step 4.5 — Token-capped AI Review stage

Find the Review stage code — it likely calls Claude or another LLM to review the diff. Wrap the invocation with a token limit. If the agent CLI supports `--max-tokens`, pass it. If not, truncate the diff before passing it:

```bash
run_review_stage() {
  local review_token_budget=${CHECKPOINT_REVIEW_TOKENS:-8000}
  
  # Get the diff, truncate to avoid unbounded review cost
  local diff_content
  diff_content=$(git diff HEAD~1 HEAD)
  local diff_char_limit=$(( review_token_budget * 4 ))  # rough: 4 chars per token
  
  if [[ ${#diff_content} -gt $diff_char_limit ]]; then
    echo "[Checkpoint] Diff truncated to ${review_token_budget} token budget for review."
    diff_content="${diff_content:0:$diff_char_limit}"
    diff_content+=$'\n\n[... diff truncated for token budget ...]'
  fi
  
  # Pass truncated diff to the review agent
  echo "$diff_content" | claude --no-interactive \
    --max-tokens "$review_token_budget" \
    -p "Review this diff for bugs, security issues, and code quality problems. Be concise." \
    2>/dev/null
}
```

**Verification for Phase 4:**
- Run Checkpoint twice on the same commit. Confirm second run shows cache-hit messages for passed stages.
- Introduce a dummy secret pattern in a file, confirm secrets stage catches it before Review runs.
- Time a pipeline run with and without parallel Docs+Lint; confirm wall-clock reduction.
- Set `CHECKPOINT_REVIEW_TOKENS=500`, run Review stage on a large diff, confirm truncation message appears.

---

## Phase 5 — Launchpad Secret Hygiene

**Repo:** `GaganGoswami/Launchpad`  
**Files to modify:** Hook scripts (look for `hooks/` directory or hook invocations in the main script)

### Step 5.1 — Sanitize secrets from hook logs

Find where hooks are invoked (search for `hook`, `setup`, or `bootstrap` in the main Launchpad script). Wrap hook invocations with output sanitization:

```bash
run_hook_sanitized() {
  local hook_script="$1"
  shift
  
  # Run hook, capture output, sanitize before logging
  local hook_output
  hook_output=$("$hook_script" "$@" 2>&1)
  local hook_exit=$?
  
  # Strip common secret patterns from logged output
  local sanitized_output
  sanitized_output=$(echo "$hook_output" | \
    sed -E 's/(api[_-]?key|token|password|secret)[=:][[:space:]]*[^\s]*/\1=***REDACTED***/gi')
  
  echo "[Launchpad] Hook output: $sanitized_output"
  return $hook_exit
}
```

Replace all `"$hook_script"` direct invocations with `run_hook_sanitized "$hook_script"`.

### Step 5.2 — Emit Launchpad events

Find the worktree allocation and release code. Add event emission (requires sourcing `emit-event.sh` or inlining the function):

```bash
# After successful worktree allocation:
emit_event "launchpad.worktree.allocated" \
  "{\"worktree_path\":\"${WORKTREE_PATH}\",\"pool_slot\":\"${SLOT_ID}\"}"

# After worktree release:
emit_event "launchpad.worktree.released" \
  "{\"worktree_path\":\"${WORKTREE_PATH}\",\"duration_seconds\":${DURATION}}"
```

**Verification for Phase 5:**
- Set an env var like `MY_API_KEY=sk-abc123` and run a hook that echoes it
- Confirm Launchpad log output shows `MY_API_KEY=***REDACTED***`
- Confirm `events.jsonl` contains `launchpad.worktree.allocated` on next allocation

---

## Phase 6 — Mission-Control Cross-Crewmate Knowledge Sharing

**Repo:** `GaganGoswami/Mission-Control`  
**Files to create/modify:** `data/knowledge.md` (new), `data/alerts.md` (new), scout task output handling

### Step 6.1 — Create `data/knowledge.md`

This file is the shared knowledge board. Create it if absent at session start (in the session initialization script):

```bash
if [[ ! -f data/knowledge.md ]]; then
  cat > data/knowledge.md << 'EOF'
# Knowledge Board
<!-- Written by the first mate. Read-only for crewmates. -->
<!-- Sections: Decisions, Constraints, Resolved Ambiguities, Discoveries -->

## Architectural Decisions

## Known Constraints

## Resolved Ambiguities

## Scout Discoveries
EOF
fi
```

### Step 6.2 — Scout-to-ship handoff protocol

When a scout task completes, the first mate must extract its findings and write them to `data/knowledge.md`. Find where scout task completion is handled. Add:

```bash
handle_scout_completion() {
  local crewmate_id="$1"
  local findings_file="data/notes/${crewmate_id}-findings.md"
  
  if [[ -f "$findings_file" ]]; then
    # Append scout findings to the knowledge board under "Scout Discoveries"
    {
      echo ""
      echo "### Discovery by ${crewmate_id} ($(date -u +%Y-%m-%d))"
      cat "$findings_file"
    } >> data/knowledge.md
    
    emit_event "mission.knowledge.updated" \
      "{\"source_crewmate\":\"${crewmate_id}\",\"findings_file\":\"${findings_file}\"}"
  fi
}
```

### Step 6.3 — Inject knowledge board into ship task context

When dispatching a ship task, the first mate should inject `data/knowledge.md` as pre-loaded context. Find the dispatch logic and add:

```bash
prepare_ship_task_context() {
  local task_id="$1"
  local worktree_path="$2"
  
  if [[ -f data/knowledge.md ]]; then
    # Copy knowledge board into the worktree so the agent can read it
    cp data/knowledge.md "${worktree_path}/KNOWLEDGE.md"
    # The Orbit invocation should include a note to read KNOWLEDGE.md at start
    echo "NOTE: Read KNOWLEDGE.md at session start for shared context from prior scout tasks." \
      >> "${worktree_path}/notes.md"
  fi
}
```

### Step 6.4 — File-overlap conflict detection

Before dispatching two concurrent ship tasks, check for overlapping file scope:

```bash
detect_file_overlap() {
  local task_a_scope_file="data/status/task-a-scope.txt"
  local task_b_scope_file="data/status/task-b-scope.txt"
  
  # Each ship task records its intended file scope (list of paths) when dispatched
  # The dispatcher writes this before starting the crewmate
  
  if [[ -f "$task_a_scope_file" && -f "$task_b_scope_file" ]]; then
    local overlap
    overlap=$(comm -12 <(sort "$task_a_scope_file") <(sort "$task_b_scope_file"))
    
    if [[ -n "$overlap" ]]; then
      echo "[Mission-Control] WARNING: Tasks overlap on files:" >> data/alerts.md
      echo "$overlap" >> data/alerts.md
      echo "[Mission-Control] Consider sequencing these tasks." >> data/alerts.md
      return 1  # caller decides whether to block or warn
    fi
  fi
  return 0
}
```

**Verification for Phase 6:**
- Run a scout crewmate, confirm findings appear in `data/knowledge.md`
- Dispatch a ship crewmate, confirm `KNOWLEDGE.md` is present in the worktree
- Manually create two scope files with overlapping paths, confirm alert is written to `data/alerts.md`

---

## Phase 7 — Lens Enhancements

**Repo:** `GaganGoswami/Lens`  
**Files to modify:** The annotation server handler and the SDK JavaScript file injected into artifacts

### Step 7.1 — Annotation-to-prompt canonical template

Find where annotations are returned to the agent (the poll endpoint or callback). Add a transformation layer that converts raw annotation JSON to a structured prompt fragment:

```python
# In the Lens server (Python/Node — adapt to whatever language Lens uses)

def annotation_to_prompt_fragment(annotation: dict) -> str:
    """Convert a Lens annotation to a structured prompt fragment for the agent."""
    ann_type = annotation.get("type")  # "text_selection" | "element_highlight" | "comment"
    
    if ann_type == "text_selection":
        return (
            f"FEEDBACK [text-selection]:\n"
            f"  Selected text: \"{annotation.get('selected_text', '')}\"\n"
            f"  Comment: {annotation.get('comment', '(none)')}\n"
            f"  CSS selector: {annotation.get('selector', 'unknown')}\n"
        )
    elif ann_type == "element_highlight":
        return (
            f"FEEDBACK [element]:\n"
            f"  Element: {annotation.get('selector', 'unknown')}\n"
            f"  Bounding box: {annotation.get('bbox', {})}\n"
            f"  Comment: {annotation.get('comment', '(none)')}\n"
        )
    elif ann_type == "comment":
        return (
            f"FEEDBACK [general-comment]:\n"
            f"  {annotation.get('comment', '')}\n"
        )
    else:
        return f"FEEDBACK: {annotation}\n"


def build_agent_prompt_from_annotations(annotations: list, artifact_path: str) -> str:
    """Build a complete structured prompt from all pending annotations."""
    fragments = [annotation_to_prompt_fragment(a) for a in annotations if not a.get("resolved")]
    if not fragments:
        return ""
    return (
        f"You are revising the artifact: {artifact_path}\n"
        f"The following feedback was provided by a human reviewer:\n\n"
        + "\n".join(fragments)
        + "\nAddress each piece of feedback. Mark your understanding of each point before making changes."
    )
```

### Step 7.2 — Annotation resolution tracking

Add a `resolved` flag to the annotation schema. When the agent polls for annotations and acts on them, the agent must mark each annotation as resolved by calling a new endpoint:

```
POST /annotations/<annotation_id>/resolve
Body: { "addressed_in": "revision-2", "summary": "Removed the broken table" }
```

In the Lens server, store `resolved: true` and `resolved_at` on the annotation. When the agent polls next, filter out resolved annotations so they are not re-processed.

The annotation list returned to the agent should include a count summary:
```json
{
  "pending": 3,
  "resolved": 7,
  "annotations": [ ...only pending... ]
}
```

### Step 7.3 — Lens token budget for revision loop

Add a `X-Lens-Token-Budget` header or query parameter to the agent's poll request. The Lens server records this and includes it in the event log:

```
GET /annotations?session=abc123&token_budget=8000
```

Lens emits: `emit_event "lens.annotation.received" '{"annotation_count": 3, "token_budget": 8000}'`

**Verification for Phase 7:**
- Open an artifact in Lens, add a text-selection annotation
- Poll the annotations endpoint, confirm response contains the structured prompt fragment format
- Call the resolve endpoint, confirm the annotation no longer appears in subsequent polls
- Confirm `events.jsonl` contains `lens.annotation.received`

---

## Phase 8 — Lens Cost Dashboard (Ties Token Economy to Human Review)

**Repo:** `GaganGoswami/Lens`

### Step 8.1 — Session cost HTML dashboard

Create a new artifact template `templates/cost-dashboard.html`. The Lens server generates this by reading `~/.auroraops/events.jsonl` and `data/session-cost.md` when requested:

The HTML template must include:
- A table of crewmates with columns: `crewmate_id`, `task`, `model`, `tokens_budgeted`, `tokens_used`, `variance`
- A simple bar chart (use `<meter>` HTML element — no JavaScript library needed) showing budget utilization per crewmate
- A fleet total row at the bottom
- A Checkpoint pipeline timing table showing each stage's `duration_ms`
- Color coding: green if `tokens_used < 0.8 * tokens_budgeted`, yellow if 80-100%, red if over budget

This dashboard should be renderable via `lens --dashboard` as a CLI command, which generates `cost-dashboard.html` in the current directory and opens it in the browser (using the existing Lens open mechanism).

**Verification for Phase 8:**
- Run `lens --dashboard` after a session with at least two crewmates
- Confirm HTML file is generated with real data from `events.jsonl`
- Confirm over-budget crewmates show in red

---

## Final Verification: End-to-End Smoke Test

Run the following scenario after all phases are implemented:

1. Create a test repo with ~500 LOC
2. From `Mission-Control`, dispatch one scout task (model: haiku) and one ship task (model: sonnet) with `token_budget: 20000` each
3. Confirm `data/tasks.md` has `model` and `tokens_budgeted` populated
4. Let Orbit run 3 iterations on the ship task
5. Push the result through `Checkpoint` — confirm secrets stage runs first, caching works on second attempt
6. Open the Orbit output as a Lens artifact, add one annotation, confirm structured prompt is returned, resolve it
7. Run `lens --dashboard` — confirm cost summary renders with all crewmates, token usage, and pipeline timings
8. Check `~/.auroraops/events.jsonl` — confirm all 12 event types are present

---

**Relevant files to locate before starting (agent must discover exact paths):**

- `GaganGoswami/Orbit` — main loop entry script
- `GaganGoswami/Mission-Control` — dispatcher script, AFK daemon script, `data/tasks.md`, `data/projects.md`
- `GaganGoswami/Checkpoint` — pipeline runner, individual stage scripts
- `GaganGoswami/Launchpad` — main allocation script, hooks directory
- `GaganGoswami/Lens` — annotation server, poll endpoint, browser open logic

**Decisions:**
- Token accounting lives in `~/.auroraops/` (global) and `data/` (Mission-Control repo) — no new repo needed
- All event emission uses append-only JSONL — no database, fully grep-able
- Secret scanning uses `detect-secrets` if installed, falls back to regex — no hard dependency
- Parallel Docs+Lint uses background processes (`&`) — no new parallel execution framework