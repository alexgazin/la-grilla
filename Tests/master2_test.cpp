// 61 · Mastering 2.0 (BUILD61_ARCHITECT §A5.2, §B1; group M). Step 0 holds the contract the stage keeps: a
// disabled setting is accepted and renders bit-identically to a kernel that never set one, the master's
// look-ahead equals the limiter's while mastering is off, and the meters read without an engaged stage. Group M
// adds the flat crossover (±0.05 dB), width 0 = mono, bass mono below 120 Hz, LUFS targets within ±0.5 LU, true
// peak ≤ −1.0 dBTP 4× oversampled and the exact lg_master_latency.
#include "GrillaMaster2.h"
#include "kernel61_common.hpp"
#include <cstdio>

int main() {
    LGMaster2 off{};
    off.lowHz = 200; off.highHz = 3000; off.width = 1; off.ceilingDBTP = -1; off.enabled = 0;
    const auto plain = kernel61::render(nullptr);
    const auto disabled = kernel61::render([&off](LGKernel *k) {
        assert(lg_master2(k, &off) == 1);
        assert(lg_master_latency(k) == lg_limiter_latency(k));
        LGMaster2Meter meter{};
        assert(lg_master2_meter(k, &meter) == 1);
    });
    assert(kernel61::peak(plain) > 0.01f && kernel61::identical(plain, disabled));
    LGKernel *k = lg_create(kernel61::Rate);
    assert(lg_master_latency(k) == lg_limiter_latency(k));
    assert(!lg_master2(k, nullptr) && !lg_master2(nullptr, &off));
    lg_destroy(k);
    std::printf("master2: disabled is bit-identical; master latency = limiter latency while off\n");
}
