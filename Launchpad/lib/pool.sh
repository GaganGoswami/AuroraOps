#!/usr/bin/env bash
# lib/pool.sh — Worktree pool management for Launchpad
# Manages ~/.launchpad/<repo-slug>/ pool of reusable git worktrees.

LAUNCHPAD_ROOT="${LAUNCHPAD_ROOT:-${HOME}/.launchpad}"
LAUNCHPAD_MAX_POOL="${LAUNCHPAD_MAX_POOL:-8}"

# Derive a safe slug from a repo path
_repo_slug() {
  local repo_root="$1"
  basename "$repo_root" | tr -cs '[:alnum:]-_' '-' | sed 's/-*$//'
}

# Return the pool directory for the current repo
_pool_dir() {
  local repo_root
  repo_root=$(git rev-parse --show-toplevel 2>/dev/null) || {
    echo "launchpad: not inside a git repository" >&2; return 1
  }
  local slug
  slug=$(_repo_slug "$repo_root")
  echo "${LAUNCHPAD_ROOT}/${slug}"
}

# List all pool slots: <slot_path> <state>
pool_list() {
  local pool_dir
  pool_dir=$(_pool_dir) || return 1
  [[ -d "$pool_dir" ]] || { echo "No pool yet."; return 0; }

  printf "%-60s %-12s %s\n" "PATH" "STATE" "HOLDER"
  for meta in "${pool_dir}"/*/meta.json; do
    [[ -f "$meta" ]] || continue
    local slot_path state holder
    slot_path=$(dirname "$meta")
    state=$(python3 -c "import json,sys; d=json.load(open('$meta')); print(d.get('state','idle'))" 2>/dev/null || echo "idle")
    holder=$(python3 -c "import json,sys; d=json.load(open('$meta')); print(d.get('holder',''))" 2>/dev/null || echo "")
    printf "%-60s %-12s %s\n" "$slot_path" "$state" "$holder"
  done
}

# Acquire a worktree slot. Prints the worktree path to stdout.
# pool_get [--lease] [--holder <label>]
pool_get() {
  local lease=0
  local holder="$$"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --lease)    lease=1; shift ;;
      --holder)   holder="$2"; shift 2 ;;
      *)          shift ;;
    esac
  done

  local repo_root
  repo_root=$(git rev-parse --show-toplevel 2>/dev/null) || {
    echo "launchpad: not inside a git repository" >&2; return 1
  }
  local pool_dir
  pool_dir="${LAUNCHPAD_ROOT}/$(_repo_slug "$repo_root")"
  mkdir -p "$pool_dir"

  # Find an idle, unlocked slot
  local slot_path=""
  for meta in "${pool_dir}"/*/meta.json; do
    [[ -f "$meta" ]] || continue
    local state
    state=$(python3 -c "import json; d=json.load(open('$meta')); print(d.get('state','idle'))" 2>/dev/null || echo "idle")
    if [[ "$state" == "idle" ]]; then
      slot_path=$(dirname "$meta")
      break
    fi
  done

  # No idle slot found — create a new one
  if [[ -z "$slot_path" ]]; then
    local count
    count=$(find "$pool_dir" -name meta.json 2>/dev/null | wc -l | tr -d ' ')
    if [[ "$count" -ge "$LAUNCHPAD_MAX_POOL" ]]; then
      echo "launchpad: pool is full (${LAUNCHPAD_MAX_POOL} slots). Run 'launchpad prune' to reclaim." >&2
      return 1
    fi
    local slot_id
    slot_id=$(printf "%04d" $((count + 1)))
    slot_path="${pool_dir}/${slot_id}"
    _create_worktree "$repo_root" "$slot_path" || return 1
  else
    # Reset existing warm worktree to latest default branch
    _reset_worktree "$repo_root" "$slot_path" || return 1
  fi

  # Mark as reserved
  local new_state
  new_state=$([ "$lease" -eq 1 ] && echo "leased" || echo "active")
  _write_meta "$slot_path" "$new_state" "$holder"

  emit_event "launchpad.worktree.allocated" \
    "{\"worktree_path\":\"${slot_path}\",\"state\":\"${new_state}\",\"holder\":\"${holder}\"}"

  echo "$slot_path"
}

# Release a slot back to pool
pool_return() {
  local slot_path="$1"
  [[ -d "$slot_path" ]] || { echo "launchpad: path not found: $slot_path" >&2; return 1; }
  local meta="${slot_path}/meta.json"
  [[ -f "$meta" ]] || { echo "launchpad: not a managed slot: $slot_path" >&2; return 1; }

  # Kill any lingering processes in the worktree
  _kill_worktree_processes "$slot_path"

  # Reset to clean state
  local repo_root
  repo_root=$(git -C "$slot_path" rev-parse --show-toplevel 2>/dev/null || git rev-parse --show-toplevel)
  (cd "$slot_path" && git reset --hard HEAD 2>/dev/null; git clean -fd 2>/dev/null) || true

  _write_meta "$slot_path" "idle" ""
  emit_event "launchpad.worktree.released" "{\"worktree_path\":\"${slot_path}\"}"
  echo "launchpad: returned ${slot_path} to pool." >&2
}

# Prune merged/idle worktrees (dry-run by default)
pool_prune() {
  local do_delete=0
  [[ "${1:-}" == "--yes" ]] && do_delete=1

  local pool_dir
  pool_dir=$(_pool_dir) || return 1
  [[ -d "$pool_dir" ]] || { echo "No pool found."; return 0; }

  local pruned=0
  for meta in "${pool_dir}"/*/meta.json; do
    [[ -f "$meta" ]] || continue
    local slot_path
    slot_path=$(dirname "$meta")
    local state
    state=$(python3 -c "import json; d=json.load(open('$meta')); print(d.get('state','idle'))" 2>/dev/null || echo "idle")
    [[ "$state" == "idle" ]] || continue

    # Check if HEAD is merged
    local head_sha
    head_sha=$(git -C "$slot_path" rev-parse HEAD 2>/dev/null) || continue
    local default_branch
    default_branch=$(git -C "$slot_path" rev-parse --abbrev-ref origin/HEAD 2>/dev/null | sed 's|origin/||') || continue
    if git -C "$slot_path" merge-base --is-ancestor "$head_sha" "origin/${default_branch}" 2>/dev/null; then
      if [[ $do_delete -eq 1 ]]; then
        git worktree remove --force "$slot_path" 2>/dev/null || rm -rf "$slot_path"
        echo "pruned: $slot_path"
        ((pruned++))
      else
        echo "would prune: $slot_path"
        ((pruned++))
      fi
    fi
  done
  echo "launchpad: ${pruned} slot(s) $([ $do_delete -eq 1 ] && echo 'pruned' || echo 'would be pruned')."
}

# ---- Internal helpers ----

_create_worktree() {
  local repo_root="$1"
  local slot_path="$2"
  mkdir -p "$slot_path"
  local default_branch
  default_branch=$(git -C "$repo_root" rev-parse --abbrev-ref origin/HEAD 2>/dev/null | sed 's|origin/||' || echo "main")
  git -C "$repo_root" fetch origin "$default_branch" --quiet 2>/dev/null || true
  git -C "$repo_root" worktree add --detach "$slot_path" "origin/${default_branch}" 2>/dev/null \
    || git -C "$repo_root" worktree add --detach "$slot_path" HEAD 2>/dev/null \
    || { echo "launchpad: failed to create worktree at $slot_path" >&2; return 1; }
  echo '{}' > "${slot_path}/meta.json"
  _run_hook "post_create" "$slot_path"
}

_reset_worktree() {
  local repo_root="$1"
  local slot_path="$2"
  _run_hook "pre_reset" "$slot_path"
  (cd "$slot_path" \
    && git reset --hard HEAD 2>/dev/null \
    && git clean -fd 2>/dev/null \
    && git fetch origin --quiet 2>/dev/null \
    && { local db; db=$(git rev-parse --abbrev-ref origin/HEAD 2>/dev/null | sed 's|origin/||' || echo "main"); \
         git checkout --detach "origin/${db}" 2>/dev/null || true; }
  ) || true
}

_write_meta() {
  local slot_path="$1"
  local state="$2"
  local holder="$3"
  python3 -c "
import json, sys
data = {'state': '$state', 'holder': '$holder', 'ts': __import__('datetime').datetime.utcnow().isoformat()}
with open('${slot_path}/meta.json', 'w') as f:
    json.dump(data, f)
"
}

_kill_worktree_processes() {
  local worktree="$1"
  # Find and kill processes with this worktree path in their cwd
  if command -v lsof &>/dev/null; then
    lsof +D "$worktree" 2>/dev/null | awk 'NR>1 {print $2}' | sort -u | while read -r pid; do
      kill "$pid" 2>/dev/null || true
    done
  fi
}

_run_hook() {
  local hook_name="$1"
  local slot_path="$2"
  local config_file="${HOME}/.config/launchpad/config.sh"
  [[ -f "$config_file" ]] || return 0
  # shellcheck source=/dev/null
  source "$config_file"
  local hook_var="LAUNCHPAD_HOOK_$(echo "$hook_name" | tr '[:lower:]' '[:upper:]')"
  local hook_cmd="${!hook_var:-}"
  [[ -n "$hook_cmd" ]] || return 0
  # Sanitize output to avoid leaking secrets in logs
  local output
  output=$(cd "$slot_path" && eval "$hook_cmd" 2>&1 | \
    sed -E 's/(api[_-]?key|token|password|secret)[=:][[:space:]]*[^[:space:]]*/\1=***REDACTED***/gi')
  echo "launchpad [hook:${hook_name}]: $output" >&2
}
