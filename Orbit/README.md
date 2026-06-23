# Orbit

**Token-aware agentic iteration loop for AuroraOps.**

Orbit runs an agent (Claude Code, Codex, OpenCode, etc.) in a loop inside a git worktree, tracking token usage against a budget, maintaining a structured `notes.md` working memory, and stopping cleanly on success, budget exhaustion, or error.

## How it works

```
orbit --token-budget 50000 --max-iterations 10 --worktree /tmp/wt-abc
  │
  ├─ notes.md ─────── ## Budget
  │                   Spent: 0 / 50,000 | Iterations: 0/10
  │                   
  │                   ## Active Plan
  │                   (agent fills this in)
  │                   
  │                   ## Completed Steps
  │                   (archived summaries)
  │
  ├─ .orbit/runs/<run_id>/
  │   ├─ prompt-1.md    ← what Orbit sent to the agent
  │   ├─ output-1.txt   ← raw agent output
  │   ├─ prompt-2.md
  │   └─ output-2.txt
  │
  └─ [branch: orbit/<slug>-<ts>] ← git branch created automatically
```

Each iteration, Orbit:
1. Writes the current prompt to `.orbit/runs/<id>/prompt-N.md`
2. Runs the agent
3. Parses the last JSON line of output for `{"status": "success|failure", "summary": "...", "stop": true|false}`
4. Extracts token usage from JSON output (falls back to char-count estimate)
5. Updates `notes.md` budget section
6. Commits the work to the branch
7. Checks stop conditions (budget, max iterations, `stop: true`, consecutive failures)

## Installation

```bash
ln -sf "$(pwd)/Orbit/orbit" /usr/local/bin/orbit
```

## Usage

```bash
orbit [OPTIONS]
```

### Core options

| Option | Default | Description |
|---|---|---|
| `--token-budget N` | _(none)_ | Hard token budget (stops loop when exceeded) |
| `--max-iterations N` | `10` | Maximum loop iterations |
| `--worktree PATH` | _current dir_ | Git worktree to operate in |
| `--agent AGENT` | `claude` | Agent CLI to invoke (`claude`, `codex`, `opencode`) |
| `--model MODEL` | _(agent default)_ | Model to use |
| `--stop-when CONDITION` | _(none)_ | Additional stop condition |
| `--push` | false | Push branch to origin after completion |
| `--resume` | false | Resume an existing run (don't start a new branch) |
| `--current-branch` | false | Use the current branch instead of creating a new one |

### Example: Basic ship task

```bash
orbit \
  --token-budget 40000 \
  --max-iterations 8 \
  --worktree /tmp/wt-abc \
  --agent claude \
  --push
```

### Example: Economy scout task

```bash
orbit \
  --token-budget 10000 \
  --max-iterations 3 \
  --agent claude \
  --model claude-haiku-3 \
  --current-branch
```

## Agent contract

Your agent must print a JSON object as the **last line** of its output:

```json
{"status": "success", "summary": "Added validation to login form", "stop": true}
```

- `status`: `"success"` | `"failure"` | `"partial"`
- `summary`: one-line description of what was done this iteration
- `stop`: `true` to signal that the task is complete (Orbit will stop the loop)

## Token budget

Orbit tracks token usage via:
1. **JSON output parsing**: reads `usage.input_tokens + usage.output_tokens` from Claude/Codex JSON responses
2. **Char-count fallback**: estimates `output_length / 4` if no JSON token counts are available

Budget state is stored in `notes.md`:
```markdown
## Budget
Spent: 12,400 / 50,000 | Iterations: 3/10
```

When `spent >= budget`, Orbit sets stop reason `token_budget_exhausted` and exits cleanly.

## notes.md working memory

`notes.md` is co-maintained by Orbit and the agent. Its sections:

```markdown
## Budget
Spent: ... / ... | Iterations: .../...

## Active Plan
(agent writes its current plan here)

## Completed Steps
- [summary of step 1]
- [summary of step 2]

## History Summary
(auto-generated when Completed Steps exceeds token limit)
```

When `notes.md` grows too large (default: 4000 tokens), Orbit compresses `## Completed Steps` via a summarization call to the agent.

## Events emitted

- `orbit.loop.start`
- `orbit.iteration.complete`
- `orbit.iteration.failed`
- `orbit.notes.compressed`
- `orbit.loop.end`
