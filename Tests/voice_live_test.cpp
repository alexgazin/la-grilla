// 59 · Step-0 placeholder: group E replaces this file with the real test
// (the causal live follower: latency, hysteresis, MPE bends).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaVoice.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_voice_follow_create; linked += entry != nullptr; }
    { auto volatile entry = &lg_voice_follow_push; linked += entry != nullptr; }
    { auto volatile entry = &lg_voice_follow_destroy; linked += entry != nullptr; }
    std::printf("voice_live: placeholder until group E lands (%d entry points linked)\n", linked);
}
