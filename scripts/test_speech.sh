#!/bin/bash
# 60 · Voice 2.0 (group G, architect B1 "Speech tests"): the speech recognizer's tests. The vendored whisper.cpp and
# ggml build here with their own flags (not under test_audio.sh's -Werror); our code (SpeechRecognizer.cpp,
# SpeechFront.cpp) builds with warnings on. The model and the corpus come from the cache (sha-locked in
# scripts/speech/corpus.lock.json) and are never committed.
#
#   scripts/test_speech.sh            front-end tests, and the recognizer tests when the base model is cached
#   scripts/test_speech.sh bench      also the speech gate (scripts/speech/bench.py) over the cached corpus
#
# GRILLA_SPEECH_CACHE (default ~/.cache/la-grilla/speech) holds models/ and corpus/. GRILLA_SPEECH_REQUIRE=1
# fails instead of skipping the recognizer tests when the model is missing (CI).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
CACHE=${GRILLA_SPEECH_CACHE:-$HOME/.cache/la-grilla/speech}
TMP=$(mktemp -d "${TMPDIR:-/tmp}/la-grilla-speech.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
CC_BIN=${GRILLA_CC_BIN:-cc}
CXX_BIN=${GRILLA_CXX_BIN:-c++}
SPEECH=Packages/MusicDomain/Sources/SpeechDSP
TP=$SPEECH/ThirdParty
ARCH=()
case "$(uname -m)" in
  x86_64) ARCH=(-march=x86-64-v3) ;;   # AVX2, FMA, F16C: what CI runners have
  aarch64|arm64) ARCH=(-mcpu=native) ;;
esac
DEFS=(-DNDEBUG -D_XOPEN_SOURCE=600 -D_GNU_SOURCE -DGGML_USE_CPU -DGGML_USE_LLAMAFILE '-DWHISPER_VERSION="1.9.4"')
INCS=(-I "$SPEECH" -I "$SPEECH/include" -I "$TP/ggml/include" -I "$TP/ggml/src" -I "$TP/ggml/src/ggml-cpu" -I "$TP/whisper.cpp/include")
# Vendored code: its own flags, warnings off.
VENDOR_C=(-std=gnu11 -O3 -w -pthread "${ARCH[@]}" "${DEFS[@]}" "${INCS[@]}")
VENDOR_CXX=(-std=c++17 -O3 -w -pthread "${ARCH[@]}" "${DEFS[@]}" "${INCS[@]}")
OURS=(-std=c++17 -O2 -Wall -Wextra -pthread "${ARCH[@]}" "${DEFS[@]}" "${INCS[@]}")
OBJ=$TMP/obj
mkdir -p "$OBJ"
PIDS=()
FAILED=0
# Four compiles at a time; a failure is remembered and reported after every job has finished.
compile() { "$@" & PIDS+=($!); if [ ${#PIDS[@]} -ge 4 ]; then wait "${PIDS[0]}" || FAILED=1; PIDS=("${PIDS[@]:1}"); fi; }
i=0
while IFS= read -r source; do
  i=$((i+1))
  case "$source" in
    *.c) compile "$CC_BIN" "${VENDOR_C[@]}" -c "$source" -o "$OBJ/v$i.o" ;;
    *.cpp) compile "$CXX_BIN" "${VENDOR_CXX[@]}" -c "$source" -o "$OBJ/v$i.o" ;;
  esac
done < <(find "$TP" -type f \( -name '*.c' -o -name '*.cpp' \) -not -path '*/ggml-cpu/arch/*' | sort)
compile "$CC_BIN" "${VENDOR_C[@]}" -c "$SPEECH/GgmlArchQuants.c" -o "$OBJ/arch-quants.o"
compile "$CXX_BIN" "${VENDOR_CXX[@]}" -c "$SPEECH/GgmlArchRepack.cpp" -o "$OBJ/arch-repack.o"
compile "$CXX_BIN" "${OURS[@]}" -c "$SPEECH/SpeechRecognizer.cpp" -o "$OBJ/recognizer.o"
compile "$CXX_BIN" "${OURS[@]}" -c "$SPEECH/SpeechFront.cpp" -o "$OBJ/front.o"
for pid in "${PIDS[@]}"; do wait "$pid" || FAILED=1; done
if [ "$FAILED" != 0 ]; then echo "test_speech.sh: a compile failed" >&2; exit 1; fi
LINK=("$OBJ"/*.o -pthread -lm)
FIXTURES=Packages/MusicDomain/Tests/SpeechTests/Fixtures

# 1. The front end: resampler, VAD and segments, isolated commands, the optional wake word (no model needed).
"$CXX_BIN" "${OURS[@]}" Tests/speech_front_test.cpp "${LINK[@]}" -o "$TMP/speech_front"
"$TMP/speech_front"

# 2. The recognizer on the cached base model (sha-checked): determinism, grammar mode, phrase scoring, the hands-free
#    path (lg_speech_command: whitelist ranking, pruning, clear phrases unranked), music gives no text, the
#    hallucination drop list.
MODEL=$CACHE/models/ggml-base-q8_0.bin
SHA=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1]))['models']['ggml-base-q8_0.bin']['sha256'])" scripts/speech/corpus.lock.json)
if [ -f "$MODEL" ] && [ "$(sha256sum "$MODEL" | cut -d' ' -f1)" = "$SHA" ]; then
  "$CXX_BIN" "${OURS[@]}" Tests/speech_whisper_test.cpp "${LINK[@]}" -o "$TMP/speech_whisper"
  "$TMP/speech_whisper" "$MODEL" "$FIXTURES"
elif [ "${GRILLA_SPEECH_REQUIRE:-0}" = 1 ]; then
  echo "speech_whisper_test: the base model is missing or wrong in $CACHE/models" >&2; exit 1
else
  echo "speech_whisper_test: skipped (no cached base q8_0 model; see scripts/speech/corpus.lock.json)"
fi

# 3. The gate (A11.2): the default model over the cached corpus, the dictation models over Russian dictation, the
#    real-voice set when cached, then the metrics in Swift. GRILLA_SPEECH_BENCH_THREADS=1 gives the single-thread RTF.
if [ "${1:-}" = bench ]; then
  "$CXX_BIN" "${OURS[@]}" Tests/speech_bench.cpp "${LINK[@]}" -o "$TMP/speech_bench"
  python3 -I scripts/speech/bench.py --bench "$TMP/speech_bench" --cache "$CACHE" --root "$ROOT" --threads "${GRILLA_SPEECH_BENCH_THREADS:-4}"
fi
echo "Speech tests passed"
