# AuroraOps

**A tmux-based multi-agent engineering framework.**

AuroraOps gives you a fleet of AI crewmates that can work in parallel on your codebase — each in its own clean git worktree, each tracked against a token budget, each supervised by a quality pipeline before pushing code.

```
AuroraOps/
  Launchpad/    ← Git worktree pool (instant clean workspaces for agents)
  Orbit/        ← Token-aware agent iteration loop (runs the actual AI work)
  Checkpoint/   ← Pre-push quality gate (secrets, review, test, lint, docs)
  Mission-Control/  ← Fleet manager (dispatch, supervise, AFK mode)
  Lens/         ← Browser artifact annotator (human feedback → agent prompts)
```

---

## Quick Start: Ship your first mission

### Prerequisites

```bash
# Required
brew install tmux git node
# Install an AI agent CLI (one or more):
#   claude    — https://docs.anthropic.com/claude-code
#   copilot   — https://github.com/github/copilot-cli
#   codex     — https://github.com/openai/codex-cli
#   opencode  — https://github.com/sst/opencode

# Optional but recommended
brew install gh detect-secrets shellcheck
```

### 1. Initialize Launchpad for your repo

```bash
cd AuroraOps
Launchpad/launchpad init git@github.com:you/your-repo.git --slots 3
```

This clones the repo into `~/.launchpad/your-repo/` and pre-warms 3 worktree slots.

### 2. Add your project to Mission-Control

```bash
cat >> Mission-Control/data/projects.md <<'EOF'

## your-repo
- repo: git@github.com:you/your-repo.git
- local_path: projects/your-repo
- delivery_mode: no-mistakes
- model_tier: standard
- token_budget_per_task: 50000
EOF
```

### 3. Bootstrap Mission-Control

```bash
cd Mission-Control
MC_HOME="$(pwd)" bin/mc-bootstrap.sh
```

### 4. Start a tmux session

```bash
tmux new-session -s mission-control
```

### 5. Write a brief and dispatch a crewmate

```bash
# Create the brief
MC_HOME="$(pwd)" bin/mc-brief.sh task-001 \
  "Add rate limiting to POST /api/login — max 5 attempts per IP per minute" \
  projects/your-repo

# Dispatch the crewmate
MC_HOME="$(pwd)" bin/mc-spawn.sh task-001 --token-budget 40000
```

A new tmux window `mc-task-001` appears with Orbit running the agent.

### 6. Monitor the fleet

```bash
# Fleet status table
MC_HOME="$(pwd)" bin/mc-status.sh

# Peek at a crewmate's terminal
MC_HOME="$(pwd)" bin/mc-peek.sh task-001

# Send a message to a crewmate
MC_HOME="$(pwd)" bin/mc-send.sh task-001 "Focus on the middleware layer, not the controller"
```

### 7. When the task completes

The crewmate signals completion → Checkpoint runs the pipeline → branch is pushed → PR is opened.

```bash
# Clean up
MC_HOME="$(pwd)" bin/mc-teardown.sh task-001
```

---

## How-to guides

### Run an overnight batch

```bash
# Write briefs for multiple tasks
for i in 002 003 004; do
  MC_HOME="$(pwd)" bin/mc-brief.sh "task-${i}" "Description for task ${i}" projects/your-repo
done

# Spawn all crewmates
for i in 002 003 004; do
  MC_HOME="$(pwd)" bin/mc-spawn.sh "task-${i}" --token-budget 30000
done

# Go AFK — the daemon handles routine completions and batches escalations
MC_HOME="$(pwd)" bin/mc-afk-daemon.sh "mission-control:0"
```

When you return, the AFK daemon will have sent you a `[AFK-DIGEST]` summary of everything that happened while you were away.

---

### Add a custom Checkpoint stage

Create `Checkpoint/stages/05-custom.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
# $CHANGED_FILES is available — newline-delimited list of files in the diff

echo "[custom] running custom validation..."

# Example: check that no TODO comments were added
if echo "$CHANGED_FILES" | xargs grep -rn "TODO:" 2>/dev/null | grep -q .; then
  echo "[custom] FAIL: new TODO comments found"
  exit 1
fi

echo "[custom] PASS"
exit 0
```

Make it executable and it will be picked up automatically:
```bash
chmod +x Checkpoint/stages/05-custom.sh
```

---

### Review a Lens artifact

After an agent produces an HTML artifact:

```bash
# Open it in Lens (auto-opens browser)
Lens/lens path/to/artifact.html

# In the browser:
# - Select any text and type feedback
# - Use the composer at the bottom for general comments

# To deliver feedback to the agent, poll the session:
PROMPT=$(Lens/lens poll path/to/artifact.html)
# Inject $PROMPT into the next Orbit iteration
```

---

### Scout before you ship

Use a scout task to research before committing agent tokens to a ship task:

```bash
# Create a scout brief (read-only, no code changes)
MC_HOME="$(pwd)" bin/mc-brief.sh scout-001 --scout \
  "Audit all usages of the deprecated crypto.createCipher API and identify the safest migration path"

# Spawn with economy model
MC_HOME="$(pwd)" bin/mc-spawn.sh scout-001 --scout --token-budget 15000

# Scout findings are written to data/notes/scout-001-findings.md
# and merged into data/knowledge.md automatically on completion
```

---

### Check token costs

```bash
MC_HOME="$(pwd)" bin/mc-cost.sh
```

Or open the Lens dashboard:
```bash
Lens/lens --dashboard
```

---

## Token budget strategy

| Task type | Recommended budget | Notes |
|---|---|---|
| Simple fix (1-2 files) | 15,000 | Plenty for most targeted changes |
| Feature (3-8 files) | 40,000 | Standard ship task |
| Refactor (many files) | 80,000 | Consider splitting into multiple tasks |
| Scout / research | 10,000–20,000 | Economy model; no code changes |
| Architecture review | 30,000 | Premium model optional |

Orbit stops cleanly when budget is exhausted — it commits whatever is done and reports `stop_reason: token_budget_exhausted`. You can resume with `orbit --resume`.

---

## Architecture overview

```mermaid
graph TD
    Captain[👤 Captain] -->|writes brief| MC[Mission-Control]
    MC -->|mc-spawn| Crewmate[🤖 Crewmate tmux window]
    Crewmate -->|uses| Launchpad[🚀 Launchpad worktree pool]
    Crewmate -->|runs| Orbit[🔄 Orbit iteration loop]
    Orbit -->|calls| Agent[🧠 AI Agent CLI]
    Orbit -->|gates push via| Checkpoint[✅ Checkpoint pipeline]
    Checkpoint -->|pushes| GitHub[GitHub]
    MC -->|mc-watch| WakeQueue[📬 Wake queue]
    WakeQueue -->|escalations| Captain
    Captain -->|annotates artifacts| Lens[🔍 Lens]
    Lens -->|structured prompt| Orbit
```

---

## Permissions model

AuroraOps operates with a strict trust hierarchy:

- **Captain** (you) — full control; can override anything
- **First Mate** (your AI session) — can dispatch crewmates, manage fleet; cannot push to origin directly
- **Crewmate** (dispatched agent) — can only write to its assigned worktree; must pass Checkpoint to push
- **Scout crewmate** — read-only; writes findings to `data/notes/` only; never pushes code

---

## Files & directories

```
~/.auroraops/
  events.jsonl          ← Append-only structured event log
  cache/checkpoint/     ← Checkpoint stage cache

~/.launchpad/
  <repo-slug>/
    slot-0/             ← Worktree slot
    meta/slot-0.json    ← Slot state

~/.lens-auroraops/
  server.pid            ← Lens server PID
  server.log            ← Lens server log
```
