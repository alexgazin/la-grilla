// 61 · The room's tempo trim and the transport sample (BUILD61_ARCHITECT §A2.6, §B1; group A). Step 0 holds:
// a trim of exactly 1 is accepted and renders bit-identically; the transport sample names the host time of the
// last block, the tick it started on and whether it played. Group A adds ±0.2 % trims that re-base without a
// tick jump, with audio clips following.
#include "GrillaHosted.h"
#include "kernel61_common.hpp"
#include <cstdio>

int main() {
    const auto plain = kernel61::render(nullptr);
    const auto trimmed = kernel61::render([](LGKernel *k) { assert(lg_tempo_trim(k, 1.0) == 1); });
    assert(kernel61::identical(plain, trimmed));
    assert(!lg_tempo_trim(nullptr, 1.0));
    LGKernel *k = lg_create(kernel61::Rate);
    const auto notes = kernel61::song();
    assert(lg_submit(k, notes.data(), int(notes.size()), 120, 0, 4 * 3840, 1, 1));
    LGTransportSample sample{};
    assert(lg_transport_sample(k, &sample) == 1 && sample.playing == 0 && sample.hostTime == 0);
    lg_seek(k, 0);
    lg_play(k, 1);
    float l[256], r[256];
    uint64_t host = 1000000;
    for (int block = 0; block < 20; block++) { lg_render_midi(k, nullptr, host, 24000000, l, r, 256); host += 128000; }
    assert(lg_transport_sample(k, &sample) == 1);
    assert(sample.hostTime == host - 128000 && sample.playing == 1);
    const double expected = 19 * 256 * (120.0 * 960 / 60 / kernel61::Rate);   // the tick the 20th block started on
    assert(sample.tick > expected - 1 && sample.tick < expected + 1);
    lg_destroy(k);
    std::printf("tempo_trim: trim 1 bit-identical; transport sample at the block start (tick %.1f)\n", sample.tick);
}
