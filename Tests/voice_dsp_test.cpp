// 59 · Step-0 placeholder: group E replaces this file with the real test
// (pYIN at 16 kHz, onsets, beatbox features and chroma on known signals).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaVoice.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_voice_create; linked += entry != nullptr; }
    { auto volatile entry = &lg_voice_push; linked += entry != nullptr; }
    { auto volatile entry = &lg_voice_finish; linked += entry != nullptr; }
    { auto volatile entry = &lg_voice_frames; linked += entry != nullptr; }
    { auto volatile entry = &lg_voice_onsets; linked += entry != nullptr; }
    { auto volatile entry = &lg_voice_chroma; linked += entry != nullptr; }
    { auto volatile entry = &lg_voice_destroy; linked += entry != nullptr; }
    std::printf("voice_dsp: placeholder until group E lands (%d entry points linked)\n", linked);
}
