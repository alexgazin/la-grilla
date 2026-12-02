// 59 · Step-0 placeholder: group A replaces this file with the real test
// (lg_note_curves: per-note bends and vibrato adopted with the music revision; count 0 bit-identical).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaKernel.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_note_curves; linked += entry != nullptr; }
    std::printf("note_curves: placeholder until group A lands (%d entry points linked)\n", linked);
}
