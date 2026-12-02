// 60 · Step-0 placeholder: group K replaces this file with the real test
// (streamed and RAM takes identical; threaded vs synchronous identical; prime before play; loop-seam and comp-seam prefetch over 100 cycles at 20 ms simulated I/O delay with 0 underruns).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaTake.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_take_open; linked += entry != nullptr; }
    { auto volatile entry = &lg_take_close; linked += entry != nullptr; }
    { auto volatile entry = &lg_take_stream_config; linked += entry != nullptr; }
    { auto volatile entry = &lg_audio_submit2; linked += entry != nullptr; }
    std::printf("take_stream: placeholder until group K lands (%d entry points linked)\n", linked);
}
