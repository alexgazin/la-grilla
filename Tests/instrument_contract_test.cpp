// 59 · Step-0 placeholder: group B replaces this file with the real test
// (the per-instrument contract metrics (range, clipping, level, layers, tuning, loop clicks, tails, RR, kits, determinism) on a synthetic bank).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_sample_create_v2; linked += entry != nullptr; }
    std::printf("instrument_contract: placeholder until group B lands (%d entry points linked)\n", linked);
}
