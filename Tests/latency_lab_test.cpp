// 60 · Step-0 placeholder: group L replaces this file with the real test
// (acoustic-loop simulation at 3.1/12.7/47.3/151 ms with band-pass, room IR, pink noise, drift and inverted polarity: +-0.1 ms clean, +-0.5 ms noisy; tap pairs; no-signal confidence < 0.5).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaLatency.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_latency_find; linked += entry != nullptr; }
    { auto volatile entry = &lg_latency_tap_pairs; linked += entry != nullptr; }
    std::printf("latency_lab: placeholder until group L lands (%d entry points linked)\n", linked);
}
