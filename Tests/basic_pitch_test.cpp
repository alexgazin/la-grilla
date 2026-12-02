// 59 · Step-0 placeholder: group E replaces this file with the real test
// (Basic Pitch C++ port posteriorgram parity (only if the day-5 gate says go)).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaVoice.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_voice_create; linked += entry != nullptr; }
    std::printf("basic_pitch: placeholder until group E lands (%d entry points linked)\n", linked);
}
