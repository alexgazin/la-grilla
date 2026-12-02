// 61 · Plug-in delay compensation (BUILD61_ARCHITECT §A3.2, §B1; group A). Step 0: with no slot attached D = 0
// and every source plays undelayed, bit-identical to build 60 (the build-60 goldens pin the WAVs). Group A adds
// the alignment of an internal and a hosted kick for L = 0, 37 and 1,000, two slots with different latencies,
// and the crossfade when D changes while stopped and at a loop seam.
#include "GrillaHosted.h"
#include "kernel61_common.hpp"
#include <cstdio>

int main() {
    const auto plain = kernel61::render(nullptr);
    const auto checked = kernel61::render([](LGKernel *k) { assert(lg_hosted_compensation(k) == 0); });
    assert(kernel61::identical(plain, checked));
    std::printf("hosted_pdc: D 0 without slots, bit-identical\n");
}
