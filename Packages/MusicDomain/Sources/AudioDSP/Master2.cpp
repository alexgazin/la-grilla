// 61 · Step 0 stubs of the mastering 2.0 stage (Master2.hpp; group M replaces this file). The stage never
// engages: a disabled setting is accepted (nothing to do), an enabled one is refused.
#include "Master2.hpp"
#include <cstring>

namespace grilla::master2 {

Stage *create(double) { return nullptr; }
void destroy(Stage *) {}
int set(Stage *, const LGMaster2 *settings) { return settings && settings->enabled == 0 ? 1 : 0; }
int bypass(Stage *, int, float) { return 0; }
int latency(const Stage *) { return 0; }
int meter(const Stage *, LGMaster2Meter *out) { if (!out) return 0; std::memset(out, 0, sizeof(*out)); return 1; }
bool blockStart(Stage *) { return false; }
void process(Stage *, float &, float &) {}

}
