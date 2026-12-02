// 61 · Hosted instrument slots (BUILD61_ARCHITECT §A3.2, §B1; group A). Step 0 holds the contract every later
// version keeps: with no slot attached nothing is delayed (D = 0), a slot that was never attached is released,
// attach refuses invalid slots, identities, latencies and render functions, and a kernel whose hosted API was
// only asked renders exactly like one that never heard of it. Group A adds the fake synth through the callback:
// note-ons at the exact frame across sub-blocks, note-offs, sustain, all notes off, GM pads, overflow counted.
#include "GrillaHosted.h"
#include "kernel61_common.hpp"
#include <cstdio>

namespace {
int silent(void *, int32_t, const LGHostedTransport *, const LGHostedEvent *, int32_t, float *left, float *right, int32_t frames) {
    for (int i = 0; i < frames; i++) { left[i] = 0; right[i] = 0; }
    return 1;
}
}

int main() {
    LGKernel *k = lg_create(kernel61::Rate);
    assert(k);
    assert(lg_hosted_compensation(k) == 0);
    for (int slot = 0; slot < LG_HOSTED_SLOTS; slot++) assert(lg_hosted_released(k, slot) == 1);
    assert(!lg_hosted_released(k, -1) && !lg_hosted_released(k, LG_HOSTED_SLOTS));
    assert(!lg_hosted_attach(k, -1, 7, 0, 0, silent, nullptr) && !lg_hosted_attach(k, LG_HOSTED_SLOTS, 7, 0, 0, silent, nullptr));
    assert(!lg_hosted_attach(k, 0, 0, 0, 0, silent, nullptr));                                // no track identity
    assert(!lg_hosted_attach(k, 0, 7, LG_HOSTED_MAX_LATENCY + 1, 0, silent, nullptr));        // latency out of range
    assert(!lg_hosted_attach(k, 0, 7, 0, 0, nullptr, nullptr));                               // no render function
    LGHostedStats stats{};
    stats.calls = 9;
    lg_hosted_stats(k, 0, &stats);
    assert(stats.calls == 0 && stats.failures == 0);
    assert(lg_hosted_compensation(k) == 0);
    lg_destroy(k);
    const auto plain = kernel61::render(nullptr);
    const auto asked = kernel61::render([](LGKernel *kernel) { assert(lg_hosted_compensation(kernel) == 0); (void)lg_hosted_detach(kernel, 0); });
    assert(kernel61::peak(plain) > 0.01f && kernel61::identical(plain, asked));
    std::printf("hosted_instrument: no slot = D 0 and bit-identical; invalid attaches refused; never-attached slots released\n");
}
