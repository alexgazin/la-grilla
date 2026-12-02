// 61 · The render front (BUILD61_ARCHITECT §A1.8, §B1; group P). Step 0 holds the contract the front keeps: a
// NULL front and an idle one render exactly like lg_render_midi, and the position it reports is the kernel's
// tick while idle. Group P adds the start and stop at a host time inside a block, practice at 0.5 (twice as long
// ±1 block), pitch kept within ±2 cents, transpose +3 st, the click-free seek pre-roll and 0 allocations.
#include "GrillaFront.h"
#include "kernel61_common.hpp"
#include <cstdio>

int main() {
    const auto plain = kernel61::render(nullptr);
    const auto null = kernel61::render(nullptr, 48000 * 3, [](LGKernel *k, float *l, float *r, int n) { lg_render_front_render(nullptr, k, nullptr, 0, 0, l, r, n); });
    LGRenderFront *front = lg_render_front_create(kernel61::Rate, 4096);
    assert(front);
    assert(lg_render_front_practice(front, 1, 0, 0, 0) == 1 && lg_render_front_gain(front, 0) == 1);   // "off" is always accepted
    const auto idle = kernel61::render(nullptr, 48000 * 3, [front](LGKernel *k, float *l, float *r, int n) { lg_render_front_render(front, k, nullptr, 0, 0, l, r, n); });
    assert(kernel61::peak(plain) > 0.01f && kernel61::identical(plain, null) && kernel61::identical(plain, idle));
    LGKernel *k = lg_create(kernel61::Rate);
    assert(lg_render_front_position(front, k) == lg_tick(k));
    lg_destroy(k);
    lg_render_front_destroy(front);
    assert(!lg_render_front_create(0, 256) && !lg_render_front_create(kernel61::Rate, 0) && !lg_render_front_create(kernel61::Rate, 8192));
    std::printf("render_front: a NULL and an idle front are bit-identical to lg_render_midi\n");
}
