#!/usr/bin/env bash
# bin/mc-cost.sh — Generate session cost summary from events.jsonl
MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=../lib/events.sh
source "${MC_HOME}/lib/events.sh" 2>/dev/null || true

OUTPUT="${MC_HOME}/data/session-cost.md"
EVENTS="${HOME}/.auroraops/events.jsonl"

{
  echo "# Session Cost Summary"
  echo "Generated: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  echo ""
  echo "## Token Usage by Crewmate"
  echo ""

  if [[ -f "$EVENTS" ]]; then
    python3 - "$EVENTS" <<'PYEOF'
import sys, json
rows = []
with open(sys.argv[1]) as f:
    for line in f:
        try:
            d = json.loads(line)
            if d.get('type') == 'mission.crewmate.dispatched':
                p = d.get('payload', {})
                rows.append({'id': p.get('crewmate_id','?'), 'type': p.get('type','?'),
                             'model': p.get('model','?'), 'budget': p.get('token_budget',0), 'used': 0})
            elif d.get('type') == 'orbit.loop.end':
                p = d.get('payload', {})
                for r in rows:
                    if r['id'] in (p.get('branch','') or ''):
                        r['used'] = p.get('total_tokens', 0)
        except Exception:
            pass

if not rows:
    print("(no completed crewmate runs found)")
else:
    print(f"| Crewmate | Type | Model | Budget | Used | Variance |")
    print(f"|----------|------|-------|--------|------|----------|")
    total_used = 0
    for r in rows:
        variance = r['used'] - r['budget']
        flag = "🔴" if r['used'] > r['budget'] else "🟡" if r['used'] > r['budget']*0.8 else "🟢"
        print(f"| {r['id']} | {r['type']} | {r['model']} | {r['budget']:,} | {r['used']:,} | {flag} {variance:+,} |")
        total_used += r['used']
    print(f"")
    print(f"**Fleet Total: {total_used:,} tokens**")
PYEOF
  else
    echo "(no events log found at ${EVENTS})"
  fi

  echo ""
  echo "## Checkpoint Pipeline Timings"
  echo ""
  if [[ -f "$EVENTS" ]]; then
    python3 - "$EVENTS" <<'PYEOF'
import sys, json
stages = {}
with open(sys.argv[1]) as f:
    for line in f:
        try:
            d = json.loads(line)
            p = d.get('payload', {})
            if d.get('type') == 'checkpoint.stage.end':
                sname = p.get('stage','?')
                dur = p.get('duration_ms', 0)
                res = p.get('result','?')
                stages[sname] = {'duration_ms': dur, 'result': res}
        except Exception:
            pass
if stages:
    print("| Stage | Result | Duration |")
    print("|-------|--------|----------|")
    for s, v in sorted(stages.items()):
        flag = "✓" if v['result'] == 'pass' else "✗"
        print(f"| {s} | {flag} {v['result']} | {v['duration_ms']}ms |")
else:
    print("(no checkpoint events found)")
PYEOF
  fi
} > "$OUTPUT"

echo "mc-cost: session cost written to ${OUTPUT}" >&2
cat "$OUTPUT"
