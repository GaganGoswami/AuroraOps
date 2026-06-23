# Lens

**Browser-native annotation server for AuroraOps.**

Lens serves HTML artifacts in a browser chrome wrapper, lets you annotate them by selecting text and typing feedback, and delivers those annotations to the agent as structured prompt text.

## Architecture

```
Lens/
  lib/
    server.js    ← Express-style HTTP server (no dependencies except Node stdlib)
    events.sh    ← AuroraOps event emitter
  lens           ← CLI entry point
  package.json
```

The server is a single-file Node.js HTTP server with zero runtime dependencies (uses only Node.js built-ins: `http`, `fs`, `path`).

## Installation

```bash
cd Lens
# Optional: npm install (no runtime deps, but installs dev tools if needed)
ln -sf "$(pwd)/lens" /usr/local/bin/lens
```

Requires Node.js 18+.

## Usage

### Open an HTML artifact for annotation

```bash
lens path/to/artifact.html
```

This starts the server (if not already running), creates an annotation session, and prints the browser URL. If you're in an interactive terminal, it auto-opens the browser.

```
lens: server running at http://127.0.0.1:7700
http://127.0.0.1:7700/view/%2Fpath%2Fto%2Fartifact.html
```

### Poll for pending annotations (agent integration)

```bash
PROMPT=$(lens poll path/to/artifact.html)
if [[ -n "$PROMPT" ]]; then
  # Inject $PROMPT into next Orbit iteration prompt
  echo "$PROMPT" >> next-iteration.md
fi
```

Output example:
```
You are revising the artifact: /path/to/artifact.html

The following feedback was provided by a human reviewer:

FEEDBACK [text-selection]:
  Selected text: "Sign in with Google"
  Comment: This button is too small on mobile
  CSS selector: #google-signin-btn

FEEDBACK [comment]:
  The header color doesn't match the style guide
```

### Resolve an annotation

```bash
lens resolve path/to/artifact.html ann-1719123456 "Fixed button size with min-height: 44px"
```

### End a session

```bash
lens end path/to/artifact.html
```

### View the dashboard

```bash
lens --dashboard
# Opens http://127.0.0.1:7700/dashboard in your browser
# Shows: active sessions, token costs, Checkpoint timings
```

### Server lifecycle

```bash
lens start     # Start server daemon in background
lens stop      # Stop server
lens restart   # Restart server
lens status    # List active sessions (JSON)
```

## Browser annotation UI

When you open an artifact in Lens, the UI looks like:

```
┌─────────────────────────────────────────────────────────┐
│ 🔍 Lens   artifact.html   [2 annotations ●]   Waiting…  │
├─────────────────────────────────────────────────────────┤
│                                                         │
│   [Your artifact HTML is rendered here in an iframe]   │
│                                                         │
│   Select any text → annotation card appears             │
│   Type feedback → click Send                            │
│                                                         │
├─────────────────────────────────────────────────────────┤
│  [Type a message to send to the agent…]    [Send]       │
└─────────────────────────────────────────────────────────┘
```

### Text selection annotations

1. Select text in the artifact
2. An annotation card pops up
3. Type your feedback
4. Press **Enter** or click **Send**

The annotation is immediately sent to the server and queued for `lens poll`.

## Agent integration pattern (with Orbit)

```bash
#!/usr/bin/env bash
# After agent generates artifact.html in the worktree:

# Open for review
URL=$(lens "$WORKTREE/artifact.html")
echo "Review URL: $URL"

# Wait for human feedback (in your Orbit iteration loop):
PROMPT=$(lens poll "$WORKTREE/artifact.html")
if [[ -n "$PROMPT" ]]; then
  # Feed back into next Orbit iteration
  cat "$WORKTREE/.orbit/runs/$RUN_ID/prompt-next.md" >> "$WORKTREE/.orbit/runs/$RUN_ID/prompt-next.md"
  echo "$PROMPT" >> "$WORKTREE/.orbit/runs/$RUN_ID/prompt-next.md"
fi
```

## REST API

| Method | Path | Description |
|---|---|---|
| `GET` | `/` | List active sessions |
| `POST` | `/open/<file>` | Create/resume session for file |
| `GET` | `/artifact/<file>` | Serve artifact HTML with SDK injected |
| `GET` | `/view/<file>` | Serve chrome wrapper with artifact in iframe |
| `POST` | `/annotations/<file>` | Add annotation |
| `GET` | `/annotations/<file>` | Poll annotations (returns agent prompt) |
| `POST` | `/annotations/<file>/<id>/resolve` | Resolve annotation |
| `DELETE` | `/sessions/<file>` | End session |
| `GET` | `/dashboard` | HTML cost+session dashboard |

All file paths in URLs must be percent-encoded absolute paths.

## Environment

| Variable | Default | Description |
|---|---|---|
| `LENS_PORT` | `7700` | Server port |
| `LENS_HOST` | `127.0.0.1` | Bind host |
| `LENS_TOKEN_BUDGET` | _(none)_ | Token budget for annotation prompt (passed via header) |
| `LENS_IDLE_TIMEOUT_MS` | `1800000` | Auto-shutdown after 30 min idle |
| `LENS_STATE_DIR` | `~/.lens-auroraops` | State and PID file directory |

## Events emitted

- `lens.session.opened`
- `lens.annotation.added`
