#!/bin/bash
set -euo pipefail
GRILLA_AUDIO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$GRILLA_AUDIO_ROOT"
GRILLA_AUDIO_TMP=$(mktemp -d "${TMPDIR:-/tmp}/la-grilla-audio.XXXXXX")
trap 'rm -rf "$GRILLA_AUDIO_TMP"' EXIT
GRILLA_AUDIO_CXX=${GRILLA_CXX_BIN:-c++}
FLAGS=(-std=c++17 -O2 -Wall -Wextra -Werror -pthread -I Packages/MusicDomain/Sources/AudioDSP -I Packages/MusicDomain/Sources/AudioDSP/include -I Packages/MusicDomain/Sources/VoiceCorpus/include -I Packages/MusicDomain/Sources/AudioDSP/ThirdParty/world/src)
# 59: every kernel test links the stream engine and pack install (group A) and the voice DSP
# (group E) next to the kernel.
DSP=Packages/MusicDomain/Sources/AudioDSP
# 60: take files and streaming SHA-256 (group K), offline resynthesis (group T) and the latency
# analysis (group L) join them: the tune analysis (PSOLA.cpp: lg_pitch_marks, lg_formants) links with
# every kernel test; the engines (TuneRender.cpp) with WORLD and Signalsmith Stretch (vendored, group T)
# link only into the tune tests.
KERNEL=("$DSP/GrillaKernel.cpp" "$DSP/MIDIHub.cpp" "$DSP/StreamEngine.cpp" "$DSP/PackDecode.cpp" "$DSP/VoiceDSP.cpp" "$DSP/BasicPitch.cpp"
        "$DSP/AssetHash.cpp" "$DSP/TakeFile.cpp" "$DSP/PSOLA.cpp" "$DSP/LatencyLab.cpp")
THIRD_PARTY=("$DSP/TuneRender.cpp" "$DSP"/ThirdParty/world/src/*.cpp "$DSP/ThirdParty/signalsmith/signalsmith-stretch.cpp")
for TEST in kernel kernel_allocation_failure performance_control performance_fx midi_hub midi_kernel midi_output midi_layout repeat_freeze mix_snapshot live_snapshot output_timing input_buffer instrument_version sound_palette voice_retirement keyboard_level studio_dynamics note_repeat midi_clock live_arp synth glide pad_layers automation mpe convolution sampler_pitch voice_chain pad_activity audio_tracks render_stress sound_contract sampler_release track_feel velocity_layers \
  sampler_v3 release_samples expression kit_choke note_curves stream stream_underrun pack_decode instrument_contract \
  voice_dsp voice_accuracy voice_live basic_pitch \
  audio_lanes audio_strip vocal_presets take_file take_stream monitor adt tune_live tune_render harmony_render latency_lab render_load vocoder \
  singing_synth; do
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
    *) SOURCES+=("${KERNEL[@]}");;
  esac
  "$GRILLA_AUDIO_CXX" "${FLAGS[@]}" "${SOURCES[@]}" -o "$GRILLA_AUDIO_TMP/$TEST"
  "$GRILLA_AUDIO_TMP/$TEST"
done
