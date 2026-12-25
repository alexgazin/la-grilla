#!/bin/bash
# 84 · Does the app stay open on this simulator? Run 51672965015, machine 3: the simulator's Metal service was broken, Apple's
# renderer stopped the app a few seconds after every launch ("renderbox: precondition failure: unable to create index buffer"),
# and 23 cases failed twice each for 95 minutes. This looks before the cases start, restarts the simulator once, and says
# `broken=1` in $GITHUB_OUTPUT only when the app was seen to close by itself after the restart too. Any other trouble says nothing.
# simulator_draws.sh <device> [seconds to watch]
DEVICE=$1; WATCH=${2:-20}; APP=com.alexgazin.LaGrilla
for TRY in 1 2; do
  LAUNCHED=$(xcrun simctl launch --terminate-running-process "$DEVICE" "$APP" --uitesting --screen grid) || { echo "The app could not be launched here; the cases decide."; exit 0; }
  PID=${LAUNCHED##*: }
  [[ "$PID" =~ ^[0-9]+$ ]] || { echo "No process id in: $LAUNCHED"; exit 0; }
  sleep "$WATCH"
  # A simulator's app is a process of this Mac.
  if kill -0 "$PID" 2>/dev/null; then
    echo "The app stays open (try $TRY)."
    xcrun simctl terminate "$DEVICE" "$APP" || true
    exit 0
  fi
  echo "The app closed by itself within $WATCH seconds (try $TRY). Its last errors:"
  xcrun simctl spawn "$DEVICE" log show --last 1m --style compact --predicate 'process == "LaGrilla" AND messageType >= 16' 2>/dev/null | tail -5
  if [ "$TRY" = 1 ]; then
    xcrun simctl shutdown "$DEVICE"; xcrun simctl boot "$DEVICE"
    xcrun simctl bootstatus "$DEVICE" -b || { echo "The simulator did not come back; the cases decide."; exit 0; }
  fi
done
echo "broken=1" >> "${GITHUB_OUTPUT:-/dev/null}"
echo "::error::The app closes by itself on this machine's simulator, after a restart of the simulator too. The cases are not started."
