// 60 · Step-0 placeholder: group T replaces this file with the real test
// (live tune on detuned corpus SUNG: median <= 5 cents, p95 <= 12; vibrato kept; all 9 handpan scales; chord-follow; constant reported latency; clicks; CPU; 0 allocations).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_audio_tune; linked += entry != nullptr; }
    { auto volatile entry = &lg_tune_chords; linked += entry != nullptr; }
    { auto volatile entry = &lg_tune_latency; linked += entry != nullptr; }
    std::printf("tune_live: placeholder until group T lands (%d entry points linked)\n", linked);
}
