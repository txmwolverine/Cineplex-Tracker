#!/bin/zsh
# Double-click to stop the silent background tracker.

PLIST_PATH="$HOME/Library/LaunchAgents/com.cineplex.doomsday-tracker.plist"

if [[ -f "$PLIST_PATH" ]]; then
  launchctl unload "$PLIST_PATH" 2>/dev/null || true
  rm -f "$PLIST_PATH"
  echo "Background tracker stopped and removed."
else
  echo "Background tracker is not currently enabled."
fi
