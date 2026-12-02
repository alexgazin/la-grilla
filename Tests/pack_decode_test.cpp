// 59 · Step-0 placeholder: group S replaces this file with the real test
// (FLAC and the PCM writer into .lgs3; exact pcmSha256; damaged caches refused).
// It already builds and links the step-0 contract in scripts/test_audio.sh.
#include "GrillaPack.h"
#include <cstdio>

int main(){
    int linked = 0;
    { auto volatile entry = &lg_pack_decode; linked += entry != nullptr; }
    { auto volatile entry = &lg_pack_write_begin; linked += entry != nullptr; }
    { auto volatile entry = &lg_pack_write_zone; linked += entry != nullptr; }
    { auto volatile entry = &lg_pack_write_end; linked += entry != nullptr; }
    { auto volatile entry = &lg_pack_write_cancel; linked += entry != nullptr; }
    { auto volatile entry = &lg_pack_check; linked += entry != nullptr; }
    { auto volatile entry = &lg_pack_load; linked += entry != nullptr; }
    std::printf("pack_decode: placeholder until group S lands (%d entry points linked)\n", linked);
}
