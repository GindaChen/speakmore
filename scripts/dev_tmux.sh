#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SESSION="${1:-speakmore-dev}"
LOG_FILE="$ROOT/.tmp/speakmore-dev.log"

mkdir -p "$ROOT/.tmp"
: > "$LOG_FILE"

tmux kill-session -t "$SESSION" 2>/dev/null || true

tmux new-session -d -s "$SESSION" -c "$ROOT" "swift run 2>&1 | tee '$LOG_FILE'"
tmux split-window -h -t "$SESSION":0 -c "$ROOT" "tail -f '$LOG_FILE'"
tmux select-layout -t "$SESSION":0 even-horizontal

echo "Session: $SESSION"
echo "Attach: tmux attach -t $SESSION"
echo "Log: $LOG_FILE"
