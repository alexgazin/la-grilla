// 59 · Step-0 placeholder: group S replaces this file with the real test
// (GRILLA_STREAM_DEBUG delay and failure injection; the 5 ms fade; counters; 0 underruns at 20 ms).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaStream.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_stream_stats; linked += entry != nullptr; }
    std::printf("stream_underrun: placeholder until group S lands (%d entry points linked)\n", linked);
}
