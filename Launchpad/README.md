# Launchpad

**Git worktree pool manager for AuroraOps.**

Launchpad manages a pool of pre-cloned, pre-reset git worktrees so that agents can grab a clean workspace instantly, without waiting for `git clone` or `git checkout`.

## How it works

```
~/.launchpad/<repo-slug>/
  slot-0/   ← idle worktree (checked out, hooks run, ready)
  slot-1/   ← active (held by mission-abc task)
  slot-2/   ← idle
  meta/
    slot-0.json   ← { "state": "idle" }
    slot-1.json   ← { "state": "active", "holder": "task-abc", "ts": "..." }
```

When a caller requests a worktree with `launchpad get`, Launchpad atomically claims the first idle slot, runs `git reset --hard`, runs any configured post-reset hooks, then returns the path. When the caller is done, `launchpad return <path>` marks it idle again.

## Installation

```bash
# Add Launchpad/launchpad to your PATH, or symlink:
ln -sf "$(pwd)/Launchpad/launchpad" /usr/local/bin/launchpad
```

## Commands

```
launchpad init <repo_url> [--slots N]   Clone repo and pre-warm N worktree slots (default: 3)
launchpad get [--lease] [--holder ID]   Get a worktree
launchpad return <path>                 Return a worktree to the pool
launchpad status                        Show pool status
launchpad prune [--yes]                 Remove stale active slots
```

### `launchpad get` — interactive mode

Without `--lease`, `launchpad get` drops you into a subshell inside the worktree. The worktree is automatically returned to the pool when you `exit`.

```bash
$ launchpad get
# You are now in /Users/you/.launchpad/my-app/slot-1
# Type 'exit' to return this worktree to the pool.
$ git checkout -b my-branch
$ # ... make changes ...
$ exit
# Worktree returned.
```

### `launchpad get --lease` — automation mode

With `--lease`, prints the worktree path to stdout and returns immediately. The caller is responsible for calling `launchpad return`.

```bash
WORKTREE=$(launchpad get --lease --holder "task-001")
echo "Working in: $WORKTREE"
# ... do work ...
launchpad return "$WORKTREE"
```

## Hooks

Configure hooks via `~/.config/launchpad/config.sh`:

```bash
# ~/.config/launchpad/config.sh
export LAUNCHPAD_HOOK_POST_CREATE="/path/to/post_create.sh"
export LAUNCHPAD_HOOK_PRE_RESET="/path/to/pre_reset.sh"
```

See `hooks/post_create.sh.example` for a template.

## Environment

| Variable | Default | Description |
|---|---|---|
| `LAUNCHPAD_POOL_DIR` | `~/.launchpad` | Root directory for worktree pool |
| `LAUNCHPAD_SLOTS` | `3` | Default number of slots per repo |
| `LAUNCHPAD_HOOK_POST_CREATE` | _(none)_ | Hook run after slot creation |
| `LAUNCHPAD_HOOK_PRE_RESET` | _(none)_ | Hook run before slot reset |

## Events emitted

- `launchpad.worktree.allocated` — when a slot is claimed
- `launchpad.worktree.released` — when a slot is returned
- `launchpad.pool.initialized` — when `launchpad init` completes

Events are written to `~/.auroraops/events.jsonl`.
