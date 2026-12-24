#!/bin/bash
# 84 · Runs beside the interface tests: when the app keeps a whole core busy for a minute, `sample` writes down what it does.
# It does the same when the test's log says that the app does not answer, however little of the core it uses: a frozen app may be waiting.
# Usage: watch_busy_app.sh <folder> (stops by itself after `GRILLA_WATCH_SECONDS`, 2 hours 10 minutes unless set).
set -u
FOLDER=${1:?folder for the samples}
mkdir -p "$FOLDER"
END=$(( $(date +%s) + ${GRILLA_WATCH_SECONDS:-7800} ))
LAST=; LOOKS=0; TAKEN=0; SILENT=0
LOG=${GRILLA_WATCH_LOG:-uitests.log}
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
  # The runner writes these lines after a minute without an answer of the app's main thread.
  NOW=$(grep -acE "idle notification not received|main thread busy" "$LOG" 2>/dev/null || true); NOW=${NOW:-0}
  WHY=
  if [ "$LOOKS" -ge 4 ]; then WHY="$BUSY % of a core for a minute"; elif [ "$NOW" -gt "$SILENT" ] && [ -n "$LINE" ]; then WHY="no answer to the test, $BUSY % of a core"; fi
  SILENT=$NOW
  if [ -n "$WHY" ]; then
    TAKEN=$((TAKEN+1)); LOOKS=0
    echo "$(date -u +%H:%M:%S) pid $PID, $WHY" >> "$FOLDER/samples.txt"
    sample "$PID" 3 -file "$FOLDER/sample-$TAKEN.txt" >/dev/null 2>&1 || true
  fi
done
