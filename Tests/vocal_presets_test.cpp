// 60 · Step-0 placeholder: group T replaces this file with the real test
// (the six presets (group V's tables) on corpus SUNG voices: within 1 LU of Clean, true peak <= -1 dBTP through the ceiling).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_audio_submit2; linked += entry != nullptr; }
    std::printf("vocal_presets: placeholder until group T lands (%d entry points linked)\n", linked);
}
