#!/bin/bash
# 61 · Profiling La Grilla on a physical iPhone (docs/release/PERFORMANCE_PLAN.md, architect §A6.3; group M).
#
# Launches the installed app with devicectl (a fresh process), attaches xctrace with an Instruments template for a
# fixed time while the tester drives the scenario by hand, then exports the trace's table of contents and the
# `perf` signpost intervals (subsystem com.alexgazin.LaGrilla) next to the .trace file.
#
#   scripts/device/profile.sh --device <UDID> --scenario dense [--seconds 600] [--template time|allocations|vm|energy]
#                             [--out DIR] [--dry-run] [-- extra launch arguments]
#   scripts/device/profile.sh --list
#
# Needs a Mac with Xcode 26 (xcrun devicectl, xcrun xctrace) and the signed candidate installed on the iPhone.
# --dry-run prints every command without running it (works anywhere, also on Linux).
set -euo pipefail

BUNDLE_ID="com.alexgazin.LaGrilla"
PROCESS_NAME="La Grilla"
ROOT=$(cd "$(dirname "$0")/../.." && pwd)

# scenario | default seconds | default template | what to do on the iPhone
SCENARIOS=(
  "dense|600|time|Loop the dense song (8 tracks, full packs, studio mix, mastering) for 10 minutes"
  "stems|420|allocations|Separate a 3-minute song into 4 stems with the screen on"
  "auv3|300|time|Play a song with 2 plug-in tracks and 6 built-in tracks"
  "practice|300|time|Practice at 50 % with 4 stems and an 8-bar A/B loop"
  "room|1800|time|Host a room of 4 devices; two guests edit while the song plays"
  "grid|120|time|Scroll and pinch through the Grid of a 128-bar song"
  "export|180|time|Export a 4-minute song as WAV, then as aligned stems"
  "mastering|120|time|Mastering: Measure the whole song, then switch through the four targets and A/B"
)

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; }

template_name() {
  case "$1" in
    time) echo "Time Profiler" ;;
    allocations) echo "Allocations" ;;
    vm) echo "VM Tracker" ;;
    energy) echo "Energy Log" ;;
    *) echo "unknown template: $1 (time, allocations, vm or energy)" >&2; return 1 ;;
  esac
}

list() {
  echo "Scenarios (default seconds, default template):"
  for entry in "${SCENARIOS[@]}"; do
    IFS='|' read -r name seconds template what <<< "$entry"
    printf '  %-10s %5ss  %-12s %s\n' "$name" "$seconds" "$template" "$what"
  done
  echo "Templates: time (Time Profiler), allocations (Allocations), vm (VM Tracker), energy (Energy Log)"
}

DEVICE="" SCENARIO="" SECONDS_ARG="" TEMPLATE_ARG="" OUT="" DRY=0 EXTRA=()
while [ $# -gt 0 ]; do
  case "$1" in
    --device) DEVICE=${2:?--device needs a UDID or name}; shift 2 ;;
    --scenario) SCENARIO=${2:?--scenario needs a name}; shift 2 ;;
    --seconds) SECONDS_ARG=${2:?--seconds needs a number}; shift 2 ;;
    --template) TEMPLATE_ARG=${2:?--template needs a name}; shift 2 ;;
    --out) OUT=${2:?--out needs a folder}; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --list) list; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; EXTRA=("$@"); break ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -n "$SCENARIO" ] || { echo "choose a --scenario (see --list)" >&2; exit 2; }
ENTRY=""
for entry in "${SCENARIOS[@]}"; do [ "${entry%%|*}" = "$SCENARIO" ] && ENTRY=$entry; done
[ -n "$ENTRY" ] || { echo "unknown scenario: $SCENARIO (see --list)" >&2; exit 2; }
IFS='|' read -r _ DEFAULT_SECONDS DEFAULT_TEMPLATE WHAT <<< "$ENTRY"
DURATION=${SECONDS_ARG:-$DEFAULT_SECONDS}
case "$DURATION" in ''|*[!0-9]*) echo "--seconds must be a whole number" >&2; exit 2 ;; esac
TEMPLATE=$(template_name "${TEMPLATE_ARG:-$DEFAULT_TEMPLATE}")
if [ -z "$DEVICE" ]; then
  [ "$DRY" = 1 ] || { echo "choose a --device (xcrun devicectl list devices)" >&2; exit 2; }
  DEVICE="<UDID>"
fi
SAFE_DEVICE=$(printf '%s' "$DEVICE" | tr -c 'A-Za-z0-9._-' '-')
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT=${OUT:-"$ROOT/docs/evidence/61-perf-$SAFE_DEVICE-$SCENARIO"}
TRACE="$OUT/$SCENARIO-$STAMP.trace"

run() {
  if [ "$DRY" = 1 ]; then printf '+'; printf ' %q' "$@"; printf '\n'; else "$@"; fi
}

echo "Scenario $SCENARIO: $WHAT"
echo "Template: $TEMPLATE, $DURATION s, device $DEVICE"
run mkdir -p "$OUT"
# A fresh process with the scenario's launch arguments (none by default: the tester drives the app by hand).
run xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$BUNDLE_ID" ${EXTRA[@]+"${EXTRA[@]}"}
[ "$DRY" = 1 ] || sleep 3
echo "Recording. Drive the scenario on the iPhone now."
run xcrun xctrace record --template "$TEMPLATE" --device "$DEVICE" --attach "$PROCESS_NAME" --time-limit "${DURATION}s" --output "$TRACE"
# What the trace holds, and the perf intervals (Song open, Stems segment, Hosted render, Room apply, Export block,
# Master measure, Master plan) with their durations.
run xcrun xctrace export --input "$TRACE" --toc --output "$OUT/$SCENARIO-$STAMP-toc.xml"
run xcrun xctrace export --input "$TRACE" --output "$OUT/$SCENARIO-$STAMP-signposts.xml" \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="os-signpost-interval"]'
cat <<NOTE
Done. Next, in $OUT:
  - counters.txt: overloads and the worst block ratio, the peak footprint (VM Tracker), the thermal state at the end;
  - the verdict per budget in docs/release/DEVICE_ACCEPTANCE.md (build 61 table).
NOTE
