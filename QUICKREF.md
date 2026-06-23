# AuroraOps Quick Reference

One-page reference for common patterns and commands in AuroraOps. Print it out. Bookmark it. Use it.

---

## Crewmate Quick Start (3 minutes)

```bash
# 1. Read what you're supposed to do
cat BRIEF.md

# 2. Check your working memory
cat notes.md

# 3. Understand the codebase
ls -la
find . -name "README*" | head -3

# 4. Make one change
# ... edit files ...

# 5. Test it
npm test || make test || python -m pytest

# 6. Commit it
git add -A && git commit -m "Your change"

# 7. Update your notes
# (Tell future iterations what you did)
echo "## Latest Step
- Implemented feature X
- Tests passing
- Ready for next step" >> notes.md

# 8. Tell Orbit you're done (or not)
echo '{"status": "success", "summary": "X is working", "stop": false}'
```

---

## File Locations Cheat Sheet

| What | Where | Access |
|-----|-------|--------|
| My working memory | `./notes.md` | Read/write |
| Task description | `./BRIEF.md` | Read-only |
| Framework knowledge | `KNOWLEDGE.md` (if in worktree) | Read-only |
| My token budget | `$TOKEN_BUDGET` env var | Read-only |
| Event log | `~/.auroraops/events.jsonl` | Read-only (append-only) |
| My work | `git log --oneline` | Read |
| Framework docs | `AuroraOps/` root + component READMEs | Read |

---

## Status Output (Last Line of Crewmate Session)

Copy one of these as your final line:

**Success, more work to do:**
```json
{"status": "success", "summary": "Implemented feature X, tests pass", "stop": false}
```

**Success, all done:**
```json
{"status": "success", "summary": "All tasks complete, code validated", "stop": true}
```

**Failure, can't continue:**
```json
{"status": "failure", "error": "Build failed with error Y", "stop": true}
```

**Blocked (need captain input):**
```json
{"status": "blocked", "blocker": "Missing API key for service Z", "stop": true}
```

---

## First Mate Quick Commands

```bash
# Start session
MC_HOME="$(pwd)" bin/mc-bootstrap.sh

# Dispatch a crewmate
MC_HOME="$(pwd)" bin/mc-brief.sh task-001 "Add rate limiting" projects/my-repo
MC_HOME="$(pwd)" bin/mc-spawn.sh task-001

# Check fleet
MC_HOME="$(pwd)" bin/mc-status.sh

# Peek at a crewmate's terminal
MC_HOME="$(pwd)" bin/mc-peek.sh task-001

# Send a message
MC_HOME="$(pwd)" bin/mc-send.sh task-001 "Focus on the API layer"

# When woken from AFK
MC_HOME="$(pwd)" bin/mc-wake-drain.sh

# Tear down task
MC_HOME="$(pwd)" bin/mc-teardown.sh task-001
```

---

## Checkpoint (Code Review Pipeline)

```bash
# Initialize your repo for Checkpoint
checkpoint init

# Run the full pipeline on your branch
checkpoint run my-feature

# Check status
checkpoint status

# Clear cache for a commit
checkpoint cache clear
```

**Stages (in order):**
1. **Secrets** — Blocks if API key/password detected
2. **Review** — AI reviews your code (advisory on HIGH severity)
3. **Tests** — Fails if tests fail
4. **Docs** — Advisory only (README, CHANGELOG, broken links)
5. **Lint** — Fails if lint errors found

**What happens on success:**
- Branch is pushed to origin
- PR is opened automatically via `gh pr create`

---

## Launchpad (Worktree Pool)

```bash
# Initialize pool for a repo
launchpad init git@github.com:user/repo.git --slots 3

# Get a worktree (interactive, auto-returns on exit)
launchpad get

# Get a worktree (automation, you return it)
WORKTREE=$(launchpad get --lease --holder "task-001")
# ... do work ...
launchpad return "$WORKTREE"

# Check pool status
launchpad status

# Remove stale slots
launchpad prune --yes
```

---

## Orbit (Iteration Loop)

```bash
# Run agent in a loop (simplified)
orbit --token-budget 50000 --max-iterations 10 --worktree /path/to/wt

# What Orbit does:
# 1. Runs agent
# 2. Parses status JSON from last line
# 3. Commits on success
# 4. Rolls back on failure, retries
# 5. Tracks token usage
# 6. Stops when budget exhausted or status.stop=true
```

**Orbit Output:**
- Commits to `orbit/<slug>-<timestamp>` branch (auto-created)
- Updates `notes.md` with progress
- Writes iteration details to `.orbit/runs/<id>/`
- Emits events to `~/.auroraops/events.jsonl`

---

## Lens (Annotation Server)

```bash
# Start server and open artifact
lens path/to/artifact.html

# Poll for human feedback
FEEDBACK=$(lens poll path/to/artifact.html)
if [[ -n "$FEEDBACK" ]]; then
  # Use feedback in next iteration
  echo "$FEEDBACK" >> notes.md
fi

# Resolve an annotation
lens resolve path/to/artifact.html ann-1234 "Fixed per feedback"

# Close session
lens end path/to/artifact.html
```

---

## Events & Telemetry

```bash
# Emit an event (from any repo)
source lib/events.sh
emit_event "event.type" '{"key":"value"}'

# Examples:
emit_event "orbit.iteration.complete" '{"iteration":2,"tokens_used":1500}'
emit_event "task.milestone.reached" '{"milestone":"schema-migration"}'

# View recent events
tail -20 ~/.auroraops/events.jsonl | jq .

# Filter events
jq 'select(.type == "orbit.iteration.complete")' ~/.auroraops/events.jsonl
```

---

## Common Patterns

### Crewmate: Plan → Implement → Test → Commit Cycle

```bash
# Iteration 1: Planning
cat > notes.md <<'EOF'
## Active Plan
- [ ] Read existing code
- [ ] Implement feature
- [ ] Write tests
- [ ] Update docs
EOF
git add notes.md && git commit -m "docs: initial plan"

# Iterations 2-N: Execute plan items
# For each item:
#   1. Edit files
#   2. Test
#   3. git commit
#   4. Update notes.md with [ ] → [x]

# Final iteration: Report completion
echo '{"status": "success", "summary": "All plan items done", "stop": true}'
```

### First Mate: Dispatch, Wait, Handle Events

```bash
# 1. Dispatch
MC_HOME="..." bin/mc-spawn.sh task-001

# 2. Sleep (watcher handles events)
# (Don't poll; let mc-watch.sh notify you)

# 3. Woken by event
MC_HOME="..." bin/mc-wake-drain.sh
# Output: "crewmate-complete:task-001"

# 4. React
if grep -q "complete" <<< "$EVENT"; then
  # Summarize, report to captain
fi
```

### Contributor: Feature Branch → Checkpoint → PR

```bash
# Create feature branch
git checkout -b feature/my-feature

# Make changes
# ... edit files ...

# Test locally
npm test

# Checkpoint validates
checkpoint run feature/my-feature

# If Checkpoint succeeds:
#   ✓ Code is pushed to origin
#   ✓ PR is opened
# Else:
#   ✗ Checkpoint reports errors (lint, test, secret, doc)
#   → Fix and `checkpoint run` again
```

---

## Environment Variables

| Variable | Used by | Example |
|----------|---------|---------|
| `TOKEN_BUDGET` | Orbit, Agent | `50000` |
| `AURORAOPS_SESSION_ID` | All repos | `1750000000-12345` |
| `MC_HOME` | Mission-Control | `$(pwd)` (set before running scripts) |
| `CHECKPOINT_REVIEW_TOKENS` | Checkpoint | `8000` (default) |
| `CHECKPOINT_SKIP_REVIEW` | Checkpoint | `1` (skip code review stage) |
| `LAUNCHPAD_SLOTS` | Launchpad | `3` (default slots per repo) |
| `ORBIT_AGENT` | Orbit | `claude|copilot|codex|opencode` (defaults to `claude`) |

---

## Exit Codes & Meanings

| Code | Meaning | Action |
|------|---------|--------|
| 0 | Success | Orbit continues (if more iterations needed) |
| 1 | Failure | Orbit rolls back, retries |
| 2 | Error | Orbit may escalate to First Mate |

**For crewmates:** Use JSON status on last line, not exit codes.

---

## Debugging: The Top 5 Questions

**Q: Why did Checkpoint fail?**
```bash
checkpoint status
cat .checkpoint-status/<branch>.md
```

**Q: What did the agent do last iteration?**
```bash
cat .orbit/runs/<id>/output-N.txt
cat notes.md
git log --oneline -5
```

**Q: How many tokens have I spent?**
```bash
grep "^- tokens_used:" notes.md
echo $TOKEN_BUDGET  # Budget
```

**Q: Is my worktree locked?**
```bash
launchpad status   # Shows which slots are active
# (Orbit will auto-retry with next slot)
```

**Q: What happened in the session?**
```bash
tail -50 ~/.auroraops/events.jsonl | jq .
```

---

## Keyboard Shortcuts (tmux)

If running in tmux (Mission-Control):

```
Ctrl+B then:
  C       → Create new window
  N       → Next window
  P       → Previous window
  [       → Scroll mode (press Q to exit)
  $       → Rename window
  :list-windows  → Show all windows
```

---

## Common Failures & Recovery

| Symptom | Cause | Recovery |
|---------|-------|----------|
| "Worktree locked" | Another task using slot | Wait; Orbit auto-retries with next slot |
| "Test failed" | Your code broke a test | Fix it in next iteration; Orbit rolls back |
| "Lint error" | Code violates lint rules | Fix it in next iteration; Orbit rolls back |
| "Secret detected" | API key committed | Remove secret, `git rm --cached file` |
| "Token budget exceeded" | Spent too much | Orbit stops; scope next task smaller |
| "Agent CLI not found" | `claude` not installed | `brew install claude` or check PATH |

---

## Quick Links

- [AGENTS.md](AGENTS.md) — Full framework guide
- [.prompt.md](.prompt.md) — Behavior patterns
- [.instructions.md](.instructions.md) — Development setup
- [README.md](README.md) — Framework overview
- [AuroraOps_framework_documentation.md](AuroraOps_framework_documentation.md) — Deep technical manual
- Component READMEs: `Launchpad/`, `Orbit/`, `Checkpoint/`, `Mission-Control/`, `Lens/`

