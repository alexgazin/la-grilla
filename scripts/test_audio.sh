#!/bin/bash
set -euo pipefail
GRILLA_AUDIO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$GRILLA_AUDIO_ROOT"
GRILLA_AUDIO_TMP=$(mktemp -d "${TMPDIR:-/tmp}/la-grilla-audio.XXXXXX")
trap 'rm -rf "$GRILLA_AUDIO_TMP"' EXIT
GRILLA_AUDIO_CXX=${GRILLA_CXX_BIN:-c++}
FLAGS=(-std=c++17 -O2 -Wall -Wextra -Werror -pthread -I Packages/MusicDomain/Sources/AudioDSP -I Packages/MusicDomain/Sources/AudioDSP/include -I Packages/MusicDomain/Sources/VoiceCorpus/include)
# 59: every kernel test links the stream engine, pack install and voice DSP next to the kernel
# (groups S and E own those files). Voice DSP = the analyzer and live follower (VoiceDSP.cpp) and
# the Basic Pitch port (BasicPitch.cpp with BasicPitchWeights.inc); none of it touches the kernel.
DSP=Packages/MusicDomain/Sources/AudioDSP
KERNEL=("$DSP/GrillaKernel.cpp" "$DSP/MIDIHub.cpp" "$DSP/StreamEngine.cpp" "$DSP/PackDecode.cpp" "$DSP/VoiceDSP.cpp" "$DSP/BasicPitch.cpp")
for TEST in kernel kernel_allocation_failure performance_control performance_fx midi_hub midi_kernel midi_output midi_layout repeat_freeze mix_snapshot live_snapshot output_timing input_buffer instrument_version sound_palette voice_retirement keyboard_level studio_dynamics note_repeat midi_clock live_arp synth glide pad_layers automation mpe convolution sampler_pitch voice_chain pad_activity audio_tracks render_stress sound_contract sampler_release track_feel velocity_layers \
  sampler_v3 release_samples expression kit_choke note_curves stream stream_underrun pack_decode instrument_contract \
  voice_dsp voice_accuracy voice_live basic_pitch; do
  SOURCES=("Tests/${TEST}_test.cpp")
  case "$TEST" in
    performance_fx|repeat_freeze) ;;
    midi_hub) SOURCES+=(Packages/MusicDomain/Sources/AudioDSP/MIDIHub.cpp);;
    input_buffer) SOURCES+=(Packages/MusicDomain/Sources/AudioDSP/LiveInputBuffer.cpp);;
    # 59: the voice tests also link the synthetic corpus (Sources/VoiceCorpus, test-only).
    voice_dsp|voice_accuracy|voice_live|basic_pitch) SOURCES+=("${KERNEL[@]}" Packages/MusicDomain/Sources/VoiceCorpus/*.cpp);;
    *) SOURCES+=("${KERNEL[@]}");;
  esac
  "$GRILLA_AUDIO_CXX" "${FLAGS[@]}" "${SOURCES[@]}" -o "$GRILLA_AUDIO_TMP/$TEST"
  "$GRILLA_AUDIO_TMP/$TEST"
done
