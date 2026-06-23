# Projects

<!-- Each project section defines a repo managed by Mission-Control. -->
<!-- The first mate reads this to determine delivery mode and model tier. -->

## my-app
- repo: git@github.com:your-org/my-app.git
- local_path: projects/my-app
- delivery_mode: no-mistakes
- model_tier: standard
- token_budget_per_task: 50000

## my-docs
- repo: git@github.com:your-org/my-docs.git
- local_path: projects/my-docs
- delivery_mode: direct-PR
- model_tier: economy
- token_budget_per_task: 20000

## my-local-project
- repo: git@github.com:your-org/local-project.git
- local_path: projects/local-project
- delivery_mode: local-only
- model_tier: standard
- token_budget_per_task: 30000

<!-- Delivery modes:
  no-mistakes  → push via Checkpoint gate (full pipeline)
  direct-PR    → push to origin and open PR directly (no local gate)
  local-only   → merge locally after captain approval, never push to remote

Model tiers:
  economy   → claude-haiku-3   (scout tasks, simple fixes)
  standard  → claude-sonnet-4  (ship tasks, default)
  premium   → claude-opus-4    (complex architecture work, captain must request)
-->
