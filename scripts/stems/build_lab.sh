#!/bin/bash
# 61 · Builds Tools/StemsLab (group S): the stems gate's mixer, separator and benchmark, with the engine, our kernel
# (for the synthetic stems) and the VoiceCorpus singer. Never part of the app.
#
#   scripts/stems/build_lab.sh <output binary> [extra compiler flags…]
#
# The gate's speed numbers are taken with -O3 -march=native (scripts/stems/parity.sh passes them); without extra
# flags this is the portable -O2 build every test uses.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
OUT=$1
shift
CXX_BIN=${GRILLA_CXX_BIN:-c++}
DSP=Packages/MusicDomain/Sources/AudioDSP
STEMS=Packages/MusicDomain/Sources/StemsDSP
KERNEL=("$DSP/GrillaKernel.cpp" "$DSP/MIDIHub.cpp" "$DSP/StreamEngine.cpp" "$DSP/PackDecode.cpp" "$DSP/VoiceDSP.cpp" "$DSP/BasicPitch.cpp"
        "$DSP/AssetHash.cpp" "$DSP/TakeFile.cpp" "$DSP/PSOLA.cpp" "$DSP/LatencyLab.cpp")
for optional in HostedInstruments.cpp Master2.cpp; do
  if [ -f "$DSP/$optional" ]; then KERNEL+=("$DSP/$optional"); fi
done
"$CXX_BIN" -std=c++17 -O2 -Wall -Wextra -Werror -pthread "$@" \
  -I "$DSP" -I "$DSP/include" -I "$STEMS" -I "$STEMS/include" -I Packages/MusicDomain/Sources/VoiceCorpus/include \
  Tools/StemsLab/StemsLab.cpp "$STEMS"/*.cpp "${KERNEL[@]}" Packages/MusicDomain/Sources/VoiceCorpus/*.cpp -o "$OUT"
