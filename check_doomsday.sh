#!/bin/zsh
# Upgraded wrapper: checks both Star Cineplex & Jamuna Blockbuster via tracker.rb
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [[ "${1:-}" == "--test" ]]; then
  exec /usr/bin/ruby "$SCRIPT_DIR/tracker.rb" --test-notify
fi

exec /usr/bin/ruby "$SCRIPT_DIR/tracker.rb" --notify
