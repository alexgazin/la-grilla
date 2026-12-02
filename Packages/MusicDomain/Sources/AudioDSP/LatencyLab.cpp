// 60 · Latency lab analysis (GrillaLatency.h, group L): GCC-PHAT against the kernel's probe and the
// acoustic tap pairs. Step-0 stubs: nothing is found, so no measurement is ever accepted.
#include "GrillaLatency.h"

int lg_latency_find(const float *, int, double, int, int, int, LGLatencyHit *, int) { return 0; }
int lg_latency_tap_pairs(const float *, int, double, float, LGTapPair *, int) { return 0; }
