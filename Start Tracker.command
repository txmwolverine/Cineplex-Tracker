#!/bin/zsh
# Double-click this file in Finder to start tracking Avengers: Doomsday.
# Close the Terminal window anytime to stop.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INTERVAL_SECONDS=900  # 15 minutes

clear
echo "=========================================="
echo "  Star Cineplex Tracker: Avengers Doomsday"
echo "=========================================="
echo "Checking: https://ticket.cineplexbd.com"
echo "Interval: Every 15 minutes"
echo "Keep this window open (or minimize it). Close it anytime to stop."
echo ""

while true; do
  "$SCRIPT_DIR/check_doomsday.sh"
  status=$?
  if [[ $status -eq 0 ]]; then
    echo ""
    echo ">>> Avengers: Doomsday was found! Opening Star Cineplex in your browser..."
    break
  fi
  echo "Next check in 15 minutes..."
  sleep "$INTERVAL_SECONDS"
done
