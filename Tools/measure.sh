#!/bin/bash
# Run by the LaunchAgent cc.gluck.trendcloud.measure every 3 hours; removes itself after the end date.
END=1797206403   # 2026-12-13 16:00 local
OUT="$HOME/Library/Mobile Documents/com~apple~CloudDocs/llm/trends/measurements/feed_rates.jsonl"
LOG="$HOME/Library/Logs/TrendCloud/measure.log"
if [ "$(date +%s)" -ge "$END" ]; then
  echo "$(date '+%F %T') measurement week over; removing the LaunchAgent" >> "$LOG"
  rm -f "$HOME/Library/LaunchAgents/cc.gluck.trendcloud.measure.plist"
  launchctl bootout "gui/$(id -u)/cc.gluck.trendcloud.measure"
  exit 0
fi
echo "$(date '+%F %T') run" >> "$LOG"
"$HOME/Development/TrendCloud/bin/trendcloud-cli" --lang en --measure "$OUT" >> "$LOG" 2>&1
