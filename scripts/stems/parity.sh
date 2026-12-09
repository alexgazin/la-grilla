#!/bin/bash
# 61 · The stems gate on Linux (group S, architect A1.6 day 7, B2): the full model against PyTorch on synthetic songs
# with known stems, plus the speed and memory numbers.
#
#   scripts/stems/parity.sh            fetch (cached by sha256), export, mix, PyTorch reference, C++ parity, bench
#
# GRILLA_STEMS_CACHE (default ~/.cache/la-grilla/stems) holds venv/ (the pinned reference, scripts/stems/README.md),
# download/, htdemucs-4s.lgdm and parity/. GRILLA_STEMS_CLIPS (10) × GRILLA_STEMS_SECONDS (30) synthetic clips;
# GRILLA_STEMS_JOBS (2) PyTorch processes; GRILLA_STEMS_THREADS (2) C++ workers; GRILLA_STEMS_ARCH (-march=native)
# the benchmark build's target flags. Nothing is written to the repository.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
CACHE=${GRILLA_STEMS_CACHE:-$HOME/.cache/la-grilla/stems}
PYTHON=${GRILLA_STEMS_PYTHON:-$CACHE/venv/bin/python}
CLIPS=${GRILLA_STEMS_CLIPS:-10}
SECONDS_PER_CLIP=${GRILLA_STEMS_SECONDS:-30}
JOBS=${GRILLA_STEMS_JOBS:-2}
THREADS=${GRILLA_STEMS_THREADS:-2}
ARCH=${GRILLA_STEMS_ARCH:--march=native}
MODEL_SHA256=6d559157107769372dbe73c4626d0d3fe7eb32e29347cc15b16642044e30d156
TMP=$(mktemp -d "${TMPDIR:-/tmp}/la-grilla-stems.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
CHECKPOINT=$CACHE/download/955717e8-8726e21a.th
MODEL=$CACHE/htdemucs-4s.lgdm

python3 -I scripts/stems/fetch.py --cache "$CACHE"
if [ ! -f "$MODEL" ] || [ "$(sha256sum "$MODEL" | cut -d' ' -f1)" != "$MODEL_SHA256" ]; then
  "$PYTHON" -I scripts/stems/export_htdemucs.py --checkpoint "$CHECKPOINT" --out "$MODEL"
fi
if [ "$(sha256sum "$MODEL" | cut -d' ' -f1)" != "$MODEL_SHA256" ]; then
  echo "htdemucs-4s.lgdm does not have the pinned sha256 $MODEL_SHA256" >&2
  exit 1
fi
bash scripts/stems/build_lab.sh "$TMP/StemsLab" -O3 $ARCH
if [ ! -f "$CACHE/parity/clip00/mix.f32" ]; then
  "$TMP/StemsLab" mix "$CACHE/parity" "$CLIPS" "$SECONDS_PER_CLIP"
fi
"$PYTHON" -I scripts/stems/parity.py --checkpoint "$CHECKPOINT" --clips "$CACHE/parity" --jobs "$JOBS"
STEMS=Packages/MusicDomain/Sources/StemsDSP
"${GRILLA_CXX_BIN:-c++}" -std=c++17 -O3 $ARCH -Wall -Wextra -Werror -pthread -I "$STEMS" -I "$STEMS/include" \
  Tests/stems_parity_test.cpp "$STEMS"/*.cpp -o "$TMP/stems_parity"
GRILLA_STEMS_REQUIRE=1 GRILLA_STEMS_MODEL="$MODEL" GRILLA_STEMS_PARITY="$CACHE/parity" GRILLA_STEMS_THREADS="$THREADS" "$TMP/stems_parity"
for threads in 1 "$THREADS"; do
  "$TMP/StemsLab" bench "$MODEL" "$threads" 4
done
