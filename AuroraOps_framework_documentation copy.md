# AuroraOps Agentic SDLC Framework — Deep Technical Documentation

## Scope

This document explains how the five repositories by `GaganGoswami` work as a unified framework for agentic software development: `Mission-Control`, `Launchpad`, `Orbit`, `Checkpoint`, and `Lens`.

It is written as a framework manual rather than a repo summary. The goal is to explain the operating model, moving parts, control flow, data flow, integration points, and an adoption plan for engineering teams.

## Framework summary

The five repositories form a layered system for autonomous and semi-autonomous software delivery:

- `Launchpad` provides isolated, reusable git worktrees so multiple agents can work in parallel without stepping on each other.
- `Orbit` provides an iterative autonomous execution loop that runs a coding agent repeatedly, committing progress incrementally and rolling back failures.
- `Checkpoint` provides a gated push and pull-request pipeline so code written by agents passes through review, test, docs, lint, and CI checks before it lands.
- `Mission-Control` provides the supervisory orchestration layer so one “captain” can manage a crew of agents through a single lead agent.
- `Lens` provides the human feedback surface for HTML artifacts, letting humans annotate generated deliverables directly in the browser.

In practice, the system treats software delivery like a managed fleet:

```mermaid
flowchart TD
    H[Human Captain] --> F[Mission-Control]
    F --> G[Orbit loops]
    F --> N[Checkpoint]
    F --> T[Launchpad]
    G --> T
    N --> T
    F --> L[Lens]
```

## Architectural interpretation

The most important design idea is separation of responsibilities:

| Layer | Repo | Responsibility |
|---|---|---|
| Environment isolation | `Launchpad` | Creates warm, reusable workspaces for agents |
| Autonomous execution | `Orbit` | Runs agents in repeated goal-seeking loops |
| Delivery guardrail | `Checkpoint` | Prevents unvetted pushes from reaching the real remote |
| Team orchestration | `Mission-Control` | Coordinates multiple agent workers and escalations |
| Human review UX | `Lens` | Turns HTML artifacts into reviewable, annotatable interfaces |

This separation matters because each layer can fail independently without collapsing the whole system. If `Lens` is absent, coding still works. If `Mission-Control` is absent, a single engineer can still use `Orbit` and `Checkpoint`. If `Launchpad` is absent, the framework still works, but parallelism gets slower and less safe.

## 1. Launchpad

### Purpose

`Launchpad` exists to solve the practical problem of parallel AI development on one repository. Standard git worktrees give isolation, but each new worktree is usually cold. Dependency reinstall, tool bootstrap, and environment setup make repeated agent runs slow. `Launchpad` introduces a pool of reusable worktrees so agents get isolation without paying full setup cost every time.

### Operating model

At a high level, `Launchpad` manages a pool under a user-owned directory and hands out a ready workspace to the next consumer.

```mermaid
flowchart TD
    A[Request worktree] --> B{Reusable slot available?}
    B -- Yes --> C[Reset existing warm worktree]
    B -- No --> D[Create new git worktree]
    C --> E[Reserve slot]
    D --> E
    E --> F[Run hook/setup]
    F --> G[Open subshell or hand off to caller]
    G --> H[Release slot back to pool]
```

### How it works internally

The tool keeps a persistent worktree pool in `~/.Launchpad/`. A worktree is not disposable by default. Instead, it is reset and reused. This is the key performance optimization.

Important implementation ideas:

- Detached HEAD usage avoids branch name collisions between concurrent runs.
- Per-worktree metadata tracks whether the worktree is currently reserved or in use.
- Reservation tokens reduce races where two agents try to claim the same worktree simultaneously.
- Hooks allow environment bootstrapping at create time and cleanup at release time.

### Why detached HEAD matters

If multiple agents each used named local branches inside pooled worktrees, branch references would quickly become a conflict source. Detached HEAD avoids that. The orchestration layer decides later whether commits become a named branch, a PR branch, or a locally merged result.

### Safety model

`Launchpad` is intentionally conservative:

- It detects active use through metadata and process state.
- It supports pruning stale worktrees only after checking merge safety.
- It does not own your remote workflow; it only owns environment provisioning.

### What it enables for the rest of the framework

Without `Launchpad`, `Orbit` parallel runs and `Mission-Control` crew dispatch would still be possible, but slower and riskier. `Launchpad` is what turns repeated agent execution into a practical operational pattern rather than an experiment.

## 2. Orbit

### Purpose

`Orbit` is the autonomous execution engine. Its idea is simple: give an agent one objective, let it work in small iterations, commit each successful step, and recover automatically when a step fails.

The repo’s central abstraction is not “one prompt produces one answer.” It is “one objective is pursued through many bounded iterations.”

### Core loop

```mermaid
flowchart TD
    A[Start objective] --> B[Validate git state]
    B --> C[Load context and notes]
    C --> D[Run agent non-interactively]
    D --> E{Success?}
    E -- Yes --> F[Commit progress]
    E -- No --> G[Rollback changes]
    F --> H{Stop condition met?}
    G --> H
    H -- No --> B
    H -- Yes --> I[Exit or await resume]
```

### Execution semantics

The loop is intentionally commit-granular. That means each success becomes a recoverable checkpoint. If an agent goes off the rails later, the system can reset to the last good commit instead of losing the entire session.

Key ideas:

- `notes.md` acts as persistent in-repo memory.
- The branch naming convention makes sessions resumable and auditable.
- Token and iteration caps make autonomous runs bounded instead of open-ended.
- `--worktree` lets the loop run in an isolated environment managed by `Launchpad`.

### notes.md as working memory

This is one of the most important patterns in the framework. Rather than storing memory in a hidden database, `Orbit` stores it in versioned plain text. The agent can maintain plans, todo lists, hypotheses, known failures, and next actions inside `notes.md`.

That creates several advantages:

- Memory survives process restarts.
- Memory is inspectable by humans.
- Memory is versioned with code changes.
- Memory can be inherited by supervisors such as `Mission-Control`.

### Failure handling

`Orbit` treats failure as part of the loop, not an exceptional event. A failed agent invocation triggers rollback, logging, and either retry or escalation. This makes it resilient for overnight usage, where no human is present.

### Target abstraction

The tool is useful because it abstracts over different agent CLIs. Claude Code may be the primary target, but the loop model applies to any agent that can run non-interactively and change files in a repository. ACP support broadens that abstraction further by making the runtime more protocol-oriented than vendor-specific.

### Why Orbit matters

`Orbit` is what turns an AI coding assistant into an autonomous worker. The framework’s other pieces are guardrails and coordination; `Orbit` is the labor engine.

## 3. Checkpoint

### Purpose

`Checkpoint` is the control gate between “agent completed some code” and “code should go to the real repository.” It is effectively a programmable push firewall.

The basic idea is to push to `Checkpoint` instead of pushing straight to `origin`. That gives the tool a chance to intercept, validate, fix what is safe to fix, ask for input where necessary, and only then forward to the actual remote.

### Pipeline model

```mermaid
flowchart LR
    A[Push to Checkpoint] --> B[Review]
    B --> C[Test]
    C --> D[Docs]
    D --> E[Lint]
    E --> F[Push upstream]
    F --> G[Create PR]
    G --> H[Observe CI]
```

### Why this is different from normal CI

Traditional CI runs after code is already pushed. `Checkpoint` shifts much of the correction cycle left. It uses a local gating layer before the upstream push occurs. That changes the economics of agent-driven delivery:

- Fewer bad branches reach shared remotes.
- Small auto-fixable problems get corrected immediately.
- Agents can route their own work through the gate.
- Human reviewers spend time on judgment, not mechanical cleanup.

### The three user interfaces

The repo exposes three operating styles:

- Git remote style: `git push Checkpoint`
- Interactive style: `Checkpoint` TUI
- Agent-native style: `/Checkpoint`

This is a strong design choice because it means the same policy engine can serve humans, scripts, and agents without forking the workflow.

### Background execution approach

The gating logic benefits from running in a separate disposable worktree. That keeps the active developer workspace clean and prevents pipeline side effects from polluting the main working copy. When `Launchpad` exists, it becomes the natural substrate for this execution.

### Escalation model

A useful mental model is that `Checkpoint` sorts issues into three buckets:

1. Pass immediately.
2. Auto-fix safely.
3. Escalate because a human decision is required.

That triage is essential for agent ecosystems. Without it, either the human stays in the loop for everything, or the agent gets too much unchecked power.

### Why Checkpoint matters

This repo is the quality and governance center of the framework. For enterprise use, it is arguably the most important component because it creates a place to insert policy, documentation requirements, lint discipline, PR standards, and eventually compliance checks.

## 4. Mission-Control

### Purpose

`Mission-Control` is the orchestration layer that lets a human manage a fleet through one conversation. Instead of opening several terminals and babysitting each agent, the user interacts with one lead agent, the “first mate,” which dispatches and supervises worker agents.

### Conceptual model

```mermaid
flowchart TD
    H[Captain] --> F[First Mate]
    F --> C1[Crewmate 1]
    F --> C2[Crewmate 2]
    F --> C3[Crewmate 3]
    C1 --> T1[Launchpad worktree]
    C2 --> T2[Launchpad worktree]
    C3 --> T3[Launchpad worktree]
    C1 --> G1[Orbit or direct agent run]
    C2 --> G2[Orbit or direct agent run]
    C3 --> G3[scout/report run]
```

### Why tmux is central

`Mission-Control` stores operational state in a very Unix-native way: tmux windows, shell scripts, markdown files, and repo-local data directories. This gives it strong crash resilience and transparency. If the orchestrator stops, the underlying windows and files still exist.

That is important because the framework is designed for long-running and overnight activity. In that environment, state must survive terminal disconnects and process restarts.

### Task model

The repo separates tasks into two broad categories:

- Ship tasks: expected to produce code changes, branches, merges, or PRs.
- Scout tasks: expected to investigate, analyze, report, or plan without shipping code.

This distinction is strategically important. Many agent systems overuse code execution for tasks that are really information-gathering tasks. `Mission-Control` gives a clean operating mode for both.

### Event-driven supervision

The watcher scripts are one of the most interesting parts of the framework. Rather than keeping an LLM active just to monitor progress, bash processes monitor status and only wake the first mate when something meaningful happens.

That changes the cost model dramatically:

- Token use is concentrated on actual reasoning.
- Routine status monitoring is essentially free.
- Long-running supervision becomes operationally viable.

### AFK supervision

The AFK daemon adds another layer of intelligence: it handles routine wakeups automatically and batches only the important items for the captain. This is closer to a real operations center than a traditional coding assistant.

### Data organization

The `data/` directory turns the framework into a visible operating system for agents:

- `projects.md` defines managed projects and delivery modes.
- `tasks.md` defines queued and completed work.
- `status/` contains per-crewmate runtime state.
- `notes/` stores reports and session artifacts.

Because these are text files, they are inspectable, versionable, and scriptable.

### Why Mission-Control matters

If `Orbit` turns an agent into an autonomous worker, `Mission-Control` turns several workers into an organized team. It is the repo that most clearly expresses the “captain and crew” metaphor.

## 5. Lens

### Purpose

`Lens` solves a very different problem: how to review and iterate on rich HTML artifacts generated by agents. Markdown and chat are poor interfaces for reviewing diagrams, plans, comparison tables, and slides. This tool turns the browser into the feedback channel.

### Interaction model

```mermaid
sequenceDiagram
    participant A as Agent
    participant X as Lens
    participant B as Browser/Human
    A->>X: open artifact.html
    X->>B: render artifact with annotation SDK
    B->>X: click/select/add annotation
    A->>X: poll for feedback
    X->>A: return structured annotation payload
    A->>A: revise artifact
```

### Why this matters for agent systems

When humans review visual deliverables through chat alone, information gets lost:

- The exact location of a problem is unclear.
- The selected text span is ambiguous.
- The visual context is missing.
- Screenshots become manual and brittle.

`Lens` fixes this by capturing selector-level and geometry-level context.

### Layout gate

One of the cleverest design decisions is the open-time layout audit. Instead of showing the human a broken artifact and asking them to describe the defect, the tool checks for common layout failures before reveal. That creates a tighter human-feedback loop where the human reviews meaning and quality rather than obvious rendering bugs.

### Session hooks

The hook-based session discovery is also important. It means open review sessions persist as actionable context even if the agent session restarts. That is a practical answer to a common weakness in current coding agents: losing awareness of external UI state.

### Why Lens matters

This repo extends the framework beyond code generation into artifact collaboration. It is especially valuable for architecture docs, design-heavy plans, technical comparison pages, generated dashboards, or slide-based stakeholder communication.

## How the repos work together

### Integration path

A common end-to-end flow looks like this:

1. The captain gives a high-level objective to `Mission-Control`.
2. `Mission-Control` decomposes it into one or more ship/scout tasks.
3. Each ship task gets a worktree from `Launchpad`.
4. A crewmate uses `Orbit` or a direct agent run inside that worktree.
5. When the work is ready, the branch goes through `Checkpoint`.
6. If the work product includes HTML artifacts, review happens through `Lens`.
7. The captain receives only meaningful status updates and decision requests.

```mermaid
flowchart TD
    A[Captain objective] --> B[Mission-Control decomposition]
    B --> C[Launchpad allocates workspace]
    C --> D[Orbit autonomous work]
    D --> E[Checkpoint gate]
    E --> F[PR or local merge]
    D --> G[HTML artifact?]
    G -- Yes --> H[Lens review loop]
    H --> D
```

### Shared design patterns

The repos share several patterns that make the framework cohesive:

- Plain-text state over opaque databases.
- Git-native persistence and auditability.
- Supervisor/worker separation.
- Bounded autonomy with explicit stop conditions.
- Human escalation by exception, not by default.
- Tooling that is useful standalone but stronger together.

## Practical framework interpretation

From an enterprise architecture perspective, this is best understood as an **agent operations framework** rather than just a set of coding tools.

It provides:

- A compute/workspace plane: `Launchpad`
- An execution plane: `Orbit`
- A governance plane: `Checkpoint`
- A control plane: `Mission-Control`
- A human experience plane: `Lens`

That layering makes the framework unusually suitable for AI-driven SDLC automation, especially where auditability, repeatability, and parallel execution matter.

## Strengths

### 1. Composable architecture

Each repo solves one problem well and exposes clean seams for the others.

### 2. Git-native state model

The system relies on branches, commits, worktrees, markdown files, and scripts. That makes it inspectable and ops-friendly.

### 3. Low hidden magic

Most of the framework’s state is visible in the filesystem or tmux. This is good for debugging and governance.

### 4. Human attention efficiency

Supervision is event-driven and exception-based, which is much more scalable than permanent human monitoring.

### 5. Strong fit for real engineering teams

Because `Checkpoint` and `Mission-Control` create natural insertion points for policy and delivery controls, the framework is more production-oriented than many single-agent demos.

## Risks and constraints

### 1. Operational complexity

This is not a beginner toolchain. Teams must be comfortable with git internals, tmux, shell scripting, and agent CLI behavior.

### 2. Unix-centric assumptions

The architecture leans on bash, tmux, local hooks, and filesystem conventions. Windows users will likely need WSL.

### 3. Policy quality depends on configuration

`Checkpoint` is powerful, but the real quality of the gate depends on how well stages, linters, tests, PR templates, and escalation rules are configured.

### 4. Agent reliability still matters

The framework improves control, but it does not eliminate underlying model quality issues. Poor agent performance still creates churn; the framework just contains it better.

## Recommended adoption plan

### Phase 1: Environment substrate

Start with `Launchpad` alone. Validate that warm worktrees save setup time in the repos your team uses most.

### Phase 2: Guardrails

Introduce `Checkpoint` next. Make it the default path for AI-generated branches so all agent output crosses a local validation gate.

### Phase 3: Single-agent autonomy

Add `Orbit` for bounded overnight work. Start with test coverage, documentation refresh, dependency cleanup, and narrowly scoped refactors.

### Phase 4: Visual artifact workflows

Adopt `Lens` for architecture pages, implementation plans, dashboard views, and generated HTML reports.

### Phase 5: Fleet orchestration

Bring in `Mission-Control` when the team is ready to run several parallel tasks and wants one-command supervision instead of manual terminal management.

## Suggested enterprise usage patterns

For a technical leadership or architecture team, the strongest use cases are:

- Parallel modernization tasks across several repos.
- Overnight bug-fix and test-hardening campaigns.
- Large review gates for AI-generated pull requests.
- Architecture proposal generation with browser-native annotation feedback.
- Multi-agent solutioning on epics where some tasks ship code and others gather evidence.

## Final interpretation

The `AuroraOps` repositories are best viewed not as isolated utilities but as a coherent operating model for AI-native software delivery. `Launchpad` provides safe execution spaces, `Orbit` provides autonomous progress loops, `Checkpoint` provides delivery governance, `Mission-Control` provides team-style orchestration, and `Lens` closes the human feedback loop for rich artifacts.

For teams building agentic SDLC systems, the framework is especially interesting because it addresses not just code generation, but the harder production questions: coordination, supervision, state persistence, review ergonomics, and policy enforcement.
