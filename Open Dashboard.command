#!/bin/zsh
# Double-click to launch the Dhaka Cinema Tracker web dashboard
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PORT="${PORT:-8765}"

echo "Starting Dhaka Cinema Tracker Dashboard at http://localhost:$PORT ..."
(sleep 1 && open "http://localhost:$PORT") &
exec /usr/bin/ruby "$SCRIPT_DIR/server.rb"
