// 59 · Step-0 placeholder: group A replaces this file with the real test
// (release samples (kind 1 zones) triggered from the note-off queue, never inside the voice loop).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_sample_alloc_v3; linked += entry != nullptr; }
    std::printf("release_samples: placeholder until group A lands (%d entry points linked)\n", linked);
}
