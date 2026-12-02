// 59 · Step-0 placeholder: group S replaces this file with the real test
// (temp .lgs3 files; threaded vs synchronous byte identity; epoch and stale discard; unlink while playing).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaStream.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_stream_open; linked += entry != nullptr; }
    { auto volatile entry = &lg_stream_close; linked += entry != nullptr; }
    { auto volatile entry = &lg_sample_attach_stream; linked += entry != nullptr; }
    { auto volatile entry = &lg_stream_config; linked += entry != nullptr; }
    { auto volatile entry = &lg_stream_start; linked += entry != nullptr; }
    { auto volatile entry = &lg_stream_stats; linked += entry != nullptr; }
    std::printf("stream: placeholder until group S lands (%d entry points linked)\n", linked);
}
