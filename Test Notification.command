#!/bin/zsh
# Double-click to verify macOS notifications work.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
"$SCRIPT_DIR/check_doomsday.sh" --test
