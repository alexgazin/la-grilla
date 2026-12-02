// 60 · Step-0 placeholder: group K replaces this file with the real test
// (HPF, EQ against lg_eq_response, the compressor static curve, the de-esser on a 7 kHz burst, saturation aliasing under -60 dB).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_audio_submit2; linked += entry != nullptr; }
    { auto volatile entry = &lg_audio_lane_meter; linked += entry != nullptr; }
    { auto volatile entry = &lg_eq_response; linked += entry != nullptr; }
    std::printf("audio_strip: placeholder until group K lands (%d entry points linked)\n", linked);
}
