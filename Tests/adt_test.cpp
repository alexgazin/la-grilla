// 60 · Step-0 placeholder: group K replaces this file with the real test
// (artificial double: detune RMS 8-15 cents, delay 15-30 ms, byte-identical after a seek).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_audio_submit2; linked += entry != nullptr; }
    std::printf("adt: placeholder until group K lands (%d entry points linked)\n", linked);
}
