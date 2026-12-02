// 60 · Step-0 placeholder: group K replaces this file with the real test
// (monitor ring RT safety with the allocation hook; cushion adaptation; punch crossfade sample-exact at the tick; playback <-> input switch).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_monitor_config; linked += entry != nullptr; }
    { auto volatile entry = &lg_monitor_push; linked += entry != nullptr; }
    { auto volatile entry = &lg_monitor_route; linked += entry != nullptr; }
    { auto volatile entry = &lg_monitor_stats; linked += entry != nullptr; }
    std::printf("monitor: placeholder until group K lands (%d entry points linked)\n", linked);
}
