// 60 · Step-0 placeholder: group K replaces this file with the real test
// (render-load counters; the low-latency flag bit-identical when off; probe and touch stamps).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_render_load; linked += entry != nullptr; }
    { auto volatile entry = &lg_low_latency; linked += entry != nullptr; }
    { auto volatile entry = &lg_latency_probe; linked += entry != nullptr; }
    { auto volatile entry = &lg_latency_probe_read; linked += entry != nullptr; }
    { auto volatile entry = &lg_probe_signal; linked += entry != nullptr; }
    { auto volatile entry = &lg_pad_at; linked += entry != nullptr; }
    { auto volatile entry = &lg_touch_stamps; linked += entry != nullptr; }
    std::printf("render_load: placeholder until group K lands (%d entry points linked)\n", linked);
}
