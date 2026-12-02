// 61 · Step 0 stubs of the hosted instrument slots (HostedInstruments.hpp; group A replaces this file).
// No slot can attach, so the kernel never leaves its classic path.
#include "HostedInstruments.hpp"
#include <cstring>

namespace grilla::hosted {

Slots *create(double) { return nullptr; }
void destroy(Slots *) {}
int attach(Slots *, int32_t, uint64_t, int32_t, int32_t, LGHostedRender, void *) { return 0; }
int detach(Slots *, int32_t) { return 0; }
int released(const Slots *, int32_t slot) { return slot >= 0 && slot < LG_HOSTED_SLOTS ? 1 : 0; }
int compensation(const Slots *) { return 0; }
int stats(const Slots *, int32_t, LGHostedStats *out) { if (out) std::memset(out, 0, sizeof(*out)); return 0; }
bool blockStart(Slots *, const uint64_t *, int) { return false; }
bool owns(const Slots *, int) { return false; }
void noteOn(Slots *, int, int, int, int, double, int64_t) {}
void midi(Slots *, int, uint8_t, uint8_t, uint8_t, int64_t) {}
void allNotesOff(Slots *) {}
void subBlock(Slots *, const LGHostedTransport &, int64_t) {}
void mix(Slots *, float &, float &, float &) {}

}
