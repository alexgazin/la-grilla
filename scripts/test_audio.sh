#!/bin/bash
set -euo pipefail
GRILLA_AUDIO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$GRILLA_AUDIO_ROOT"
GRILLA_AUDIO_TMP=$(mktemp -d "${TMPDIR:-/tmp}/la-grilla-audio.XXXXXX")
trap 'rm -rf "$GRILLA_AUDIO_TMP"' EXIT
GRILLA_AUDIO_CXX=${GRILLA_CXX_BIN:-c++}
FLAGS=(-std=c++17 -O2 -ffp-contract=off -Wall -Wextra -Werror -pthread -I Packages/MusicDomain/Sources/AudioDSP -I Packages/MusicDomain/Sources/AudioDSP/include -I Packages/MusicDomain/Sources/VoiceCorpus/include -I Packages/MusicDomain/Sources/AudioDSP/ThirdParty/world/src)
# 59: every kernel test links the stream engine and pack install (group A) and the voice DSP
# (group E) next to the kernel.
DSP=Packages/MusicDomain/Sources/AudioDSP
# 60: take files and streaming SHA-256 (group K), offline resynthesis (group T) and the latency
# analysis (group L) join them: the tune analysis (PSOLA.cpp: lg_pitch_marks, lg_formants) links with
# every kernel test; the engines (TuneRender.cpp) with WORLD and Signalsmith Stretch (vendored, group T)
# link only into the tune tests.
# 61: the hosted instrument slots (group A) and the mastering 2.0 stage (group M) are called by the kernel, so they
# link with every kernel test; the render front (group P) only into its own test; the stems engine (group S) is its
# own target (Sources/StemsDSP) and links only into the stems tests.
KERNEL=("$DSP/GrillaKernel.cpp" "$DSP/MIDIHub.cpp" "$DSP/StreamEngine.cpp" "$DSP/PackDecode.cpp" "$DSP/VoiceDSP.cpp" "$DSP/BasicPitch.cpp"
        "$DSP/AssetHash.cpp" "$DSP/TakeFile.cpp" "$DSP/PSOLA.cpp" "$DSP/LatencyLab.cpp" "$DSP/HostedInstruments.cpp" "$DSP/Master2.cpp")
STEMS=Packages/MusicDomain/Sources/StemsDSP
THIRD_PARTY=("$DSP/TuneRender.cpp" "$DSP"/ThirdParty/world/src/*.cpp "$DSP/ThirdParty/signalsmith/signalsmith-stretch.cpp")
# GRILLA_AUDIO_FROM=<test> starts at that test (a focused rerun after a failure); GRILLA_AUDIO_KEEP_GOING=1 runs
# every test, lists the failures and fails at the end (the macOS audio workflow).
GRILLA_AUDIO_SKIP=${GRILLA_AUDIO_FROM:+1}
GRILLA_AUDIO_FAILED=""
for TEST in kernel kernel_allocation_failure performance_control performance_fx midi_hub midi_kernel midi_output midi_layout repeat_freeze mix_snapshot live_snapshot output_timing input_buffer instrument_version sound_palette voice_retirement keyboard_level studio_dynamics note_repeat midi_clock live_arp synth glide pad_layers automation mpe convolution sampler_pitch voice_chain pad_activity audio_tracks render_stress sound_contract sampler_release track_feel velocity_layers \
  sampler_v3 release_samples expression instrument_realism kit_choke note_curves stream stream_underrun pack_decode instrument_contract \
  voice_dsp voice_accuracy voice_live basic_pitch \
  audio_lanes audio_strip vocal_presets take_file take_stream monitor adt tune_live tune_render harmony_render latency_lab render_load vocoder \
  singing_synth \
  hosted_instrument hosted_pdc hosted_parity hosted_rt tempo_trim render_front master2 \
  stems_lgdm stems_stft stems_layers stems_tiny stems_gemm stems_memory stems_resume stems_resample stems_caf; do
  if [ -n "$GRILLA_AUDIO_SKIP" ]; then [ "$TEST" = "$GRILLA_AUDIO_FROM" ] && GRILLA_AUDIO_SKIP= || continue; fi
  SOURCES=("Tests/${TEST}_test.cpp")
  case "$TEST" in
    performance_fx|repeat_freeze) ;;
    midi_hub) SOURCES+=(Packages/MusicDomain/Sources/AudioDSP/MIDIHub.cpp);;
    input_buffer) SOURCES+=(Packages/MusicDomain/Sources/AudioDSP/LiveInputBuffer.cpp);;
    # 59: the voice tests also link the synthetic corpus (Sources/VoiceCorpus, test-only).
    voice_dsp|voice_accuracy|voice_live|basic_pitch) SOURCES+=("${KERNEL[@]}" Packages/MusicDomain/Sources/VoiceCorpus/*.cpp);;
    # 60: the tune tests link the corpus and the vendored engines too.
    tune_live|tune_render|harmony_render|vocal_presets) SOURCES+=("${KERNEL[@]}" "${THIRD_PARTY[@]}" Packages/MusicDomain/Sources/VoiceCorpus/*.cpp);;
    latency_lab) SOURCES+=("${KERNEL[@]}" Packages/MusicDomain/Sources/VoiceCorpus/*.cpp);;
    # 60 · Voice 2.0 (group G): the guide singer is standalone DSP.
    singing_synth) SOURCES+=("$DSP/SingingSynth.cpp");;
    # 61 · the render front (group P) wraps the kernel (render_stress drives it in P8, group A); the stems engine
    # (group S) stands alone. Its tests also use the engine's internal headers; the full-model checks run when
    # ~/.cache/la-grilla/stems holds the model (scripts/stems/README.md), the parity gate in scripts/stems/parity.sh.
    render_front|render_stress) SOURCES+=("${KERNEL[@]}" "$DSP/RenderFront.cpp");;
    stems_*) SOURCES+=("$STEMS"/*.cpp -I "$STEMS" -I "$STEMS/include"); if [ "$(uname)" = Darwin ]; then SOURCES+=(-framework Accelerate); fi;;
    *) SOURCES+=("${KERNEL[@]}");;
  esac
  if [ "${GRILLA_AUDIO_KEEP_GOING:-0}" = 1 ]; then
    { "$GRILLA_AUDIO_CXX" "${FLAGS[@]}" "${SOURCES[@]}" -o "$GRILLA_AUDIO_TMP/$TEST" && "$GRILLA_AUDIO_TMP/$TEST"; } || { echo "FAILED: $TEST" >&2; GRILLA_AUDIO_FAILED="$GRILLA_AUDIO_FAILED $TEST"; }
  else
    "$GRILLA_AUDIO_CXX" "${FLAGS[@]}" "${SOURCES[@]}" -o "$GRILLA_AUDIO_TMP/$TEST"
    "$GRILLA_AUDIO_TMP/$TEST"
  fi
done
if [ -n "$GRILLA_AUDIO_FAILED" ]; then echo "Audio tests failed:$GRILLA_AUDIO_FAILED" >&2; exit 1; fi
