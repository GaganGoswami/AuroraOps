# Mission-Control

**The bridge of AuroraOps.** Mission-Control is a tmux-based multi-agent fleet manager. It lets a captain (you) dispatch multiple AI crewmates to work in parallel on separate worktrees, supervise them, and receive AFK digests while you're away.

## Architecture

```
Mission-Control/
  bin/
    mc-bootstrap.sh    ← Initialize and start the fleet
    mc-spawn.sh        ← Dispatch a new crewmate
    mc-brief.sh        ← Scaffold a task brief
    mc-status.sh       ← Print fleet status table
    mc-watch.sh        ← Background event watcher (singleton)
    mc-afk-daemon.sh   ← AFK sub-supervisor (presence-gated)
    mc-send.sh         ← Send a message to a crewmate
    mc-peek.sh         ← Peek at a crewmate's terminal output
    mc-teardown.sh     ← Clean up a completed crewmate
    mc-cost.sh         ← Print session cost summary
    mc-wake-drain.sh   ← Drain the wake event queue
    mc-guard.sh        ← Check watcher liveness
    mc-scope-check.sh  ← Detect file scope overlaps
  data/
    projects.md        ← Project registry
    tasks.md           ← Task log
    knowledge.md       ← Shared knowledge board
    briefs/<id>.md     ← Per-task briefs (written by captain or mc-brief.sh)
    notes/<id>-findings.md  ← Scout task findings
  state/
    <taskid>.md        ← Per-crewmate live status
    .wake-queue        ← Incoming events (one per line)
    .watcher.lock      ← mc-watch.sh singleton lock
    .watcher.beacon    ← Updated each watcher cycle (for liveness check)
    .afk-daemon.pid    ← mc-afk-daemon.sh singleton PID
  AGENTS.md            ← First mate instructions (the "soul" of Mission-Control)
```

## Concepts

### Captain
You — the human. You direct the first mate via the AGENTS.md instruction set.

### First Mate
The AI session you run `AGENTS.md` in (typically your primary Claude/Cursor session). Reads `AGENTS.md` to understand how to dispatch crewmates, manage the wake queue, and escalate to you.

### Crewmate
An AI agent dispatched into a named tmux window (`mc-<taskid>`), running inside a Launchpad worktree, supervised by Orbit.

### Task types
- **ship** — writes code, pushes via Checkpoint, uses standard model (claude-sonnet-4)
- **scout** — researches/analyzes only, never pushes code, uses economy model (claude-haiku-3)

## Quick Start

### 1. Configure your projects

Edit `data/projects.md`:
```markdown
## my-app
- repo: git@github.com:you/my-app.git
- local_path: projects/my-app
- delivery_mode: no-mistakes
- model_tier: standard
- token_budget_per_task: 50000
```

### 2. Bootstrap the fleet

```bash
cd Mission-Control
MC_HOME="$(pwd)" bin/mc-bootstrap.sh
```

This will:
- Check for required tools (tmux, git, gh, claude/codex, launchpad, orbit, checkpoint)
- Clone/refresh all registered projects
- Initialize data files
- Start the background watcher (`mc-watch.sh`)

### 3. Dispatch a crewmate

```bash
# Write a brief first
MC_HOME="$(pwd)" bin/mc-brief.sh task-001 "Add rate limiting to the /api/login endpoint" projects/my-app

# Then spawn the crewmate
MC_HOME="$(pwd)" bin/mc-spawn.sh task-001 --token-budget 40000
```

This creates a tmux window `mc-task-001` with Orbit running the agent.

### 4. Monitor progress

```bash
MC_HOME="$(pwd)" bin/mc-status.sh        # Fleet status table
MC_HOME="$(pwd)" bin/mc-peek.sh task-001  # View crewmate terminal (last 40 lines)
```

### 5. Go AFK (optional)

```bash
# Tell Mission-Control you're stepping away
# The AFK daemon will handle routine completions and batch escalations
MC_HOME="$(pwd)" bin/mc-afk-daemon.sh "mission-control:0"
```

### 6. Clean up

```bash
MC_HOME="$(pwd)" bin/mc-teardown.sh task-001
```

## Model tiers

| Tier | Model | Used for |
|---|---|---|
| economy | `claude-haiku-3` | Scout tasks, simple fixes |
| standard | `claude-sonnet-4` | Ship tasks (default) |
| premium | `claude-opus-4` | Complex architecture work (captain must request explicitly) |

## The wake queue

`state/.wake-queue` is an append-only event bus. Scripts append events in the format `event-type:taskid`. The watcher (`mc-watch.sh`) drains this queue and dispatches to appropriate handlers.

Standard events:
- `crewmate-complete:<taskid>` — crewmate finished successfully
- `crewmate-failed:<taskid>` — crewmate hit a permanent error
- `crewmate-blocked:<taskid>` — crewmate needs captain input
- `budget-alert:<taskid>` — crewmate used >50% budget with <30% progress
- `heartbeat` — periodic watcher heartbeat

## AGENTS.md

`AGENTS.md` is the first mate's instruction set. It is read by the AI session you use to drive Mission-Control. When you ask your AI assistant to "dispatch a task", it reads `AGENTS.md` to understand:
- How to check `data/projects.md` for the project
- How to write `data/briefs/<taskid>.md`
- How to call `mc-spawn.sh`
- When to use scout vs ship task type
- How to read the wake queue and respond to events

## Environment

| Variable | Default | Description |
|---|---|---|
| `MC_HOME` | _(parent of bin/)_ | Mission-Control home directory |
| `FM_POLL` | `15` | Watcher poll interval (seconds) |
| `FM_HEARTBEAT` | `600` | Heartbeat interval (seconds) |
| `FM_STALE_ESCALATE_SECS` | `300` | Seconds before a stale crewmate escalates |
| `FM_ESCALATE_BATCH_SECS` | `90` | AFK digest batching interval |
