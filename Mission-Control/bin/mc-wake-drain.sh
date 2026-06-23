#!/usr/bin/env bash
# bin/mc-wake-drain.sh — Atomically drain the wake queue and print events
MC_HOME="${MC_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
WAKE_QUEUE="${MC_HOME}/state/.wake-queue"
[[ -f "$WAKE_QUEUE" ]] || exit 0
# Atomically move queue contents to a temp file, clear the queue
DRAIN_FILE="${WAKE_QUEUE}.drain-$$"
mv "$WAKE_QUEUE" "$DRAIN_FILE" 2>/dev/null || exit 0
touch "$WAKE_QUEUE"  # recreate empty
cat "$DRAIN_FILE"
rm -f "$DRAIN_FILE"
