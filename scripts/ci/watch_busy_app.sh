#!/bin/bash
# 84 · Runs beside the interface tests: when the app keeps a whole core busy for a minute, `sample` writes down what it does.
# Usage: watch_busy_app.sh <folder> (stops by itself after `GRILLA_WATCH_SECONDS`, 2 hours 10 minutes unless set).
set -u
FOLDER=${1:?folder for the samples}
mkdir -p "$FOLDER"
END=$(( $(date +%s) + ${GRILLA_WATCH_SECONDS:-7800} ))
LAST=; LOOKS=0; TAKEN=0
while [ "$(date +%s)" -lt "$END" ] && [ "$TAKEN" -lt 8 ]; do
  sleep 15
  # The app's own process in the simulator, not the test runner.
  LINE=$(ps -axo pid=,pcpu=,comm= | awk '$3 ~ /LaGrilla\.app\/LaGrilla$/ {print $1, int($2); exit}')
  PID=${LINE%% *}; BUSY=${LINE##* }
  if [ -n "$LINE" ] && [ "$BUSY" -ge 90 ] && { [ -z "$LAST" ] || [ "$PID" = "$LAST" ]; }; then
    LAST=$PID; LOOKS=$((LOOKS+1))
  else
    LAST=; LOOKS=0
  fi
  if [ "$LOOKS" -ge 4 ]; then
    TAKEN=$((TAKEN+1)); LOOKS=0
    echo "$(date -u +%H:%M:%S) pid $PID, $BUSY % of a core for a minute" >> "$FOLDER/samples.txt"
    sample "$PID" 3 -file "$FOLDER/sample-$TAKEN.txt" >/dev/null 2>&1 || true
  fi
done
