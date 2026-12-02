// 60 · Step-0 placeholder: group T replaces this file with the real test
// (fixed harmony targets over a corpus lead: per-note median pitch within 10 cents, interval class correct >= 95 %).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaTune.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_tune_create; linked += entry != nullptr; }
    { auto volatile entry = &lg_tune_render; linked += entry != nullptr; }
    std::printf("harmony_render: placeholder until group T lands (%d entry points linked)\n", linked);
}
