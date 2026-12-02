#pragma once
// 61 · The mastering 2.0 stage on the mix bus (BUILD61_ARCHITECT §A5.2; group M owns this file, Master2.cpp and
// GrillaMaster2.h).
//
// GrillaKernel.cpp owns a `Stage *` (made in lg_create, freed in lg_destroy), forwards the C API of
// GrillaMaster2.h to the functions below and, per block and per sample, runs:
//
//     master2On = blockStart(stage)                       // block start (adopt settings, crossfades)
//     ... master EQ ...
//     if (master2On) process(stage, left, right)          // in place of the 58 glue
//     else if (glue on) glue(left, right)
//     ... cue, master fader, layout fade ...
//     if (!master2On) limiter(left, right)                // the stage ends in its own true-peak ceiling
//     ... clamp ±0.98 ...
//
// so a stage that is not engaged leaves the classic chain untouched (bit-identical). Render-thread functions
// never allocate, lock or do I/O; the stage keeps its own crossfade when it engages or lets go.
//
// Step 0: create returns nullptr; set accepts only a disabled setting; blockStart answers false.
#include "GrillaMaster2.h"

namespace grilla::master2 {

struct Stage;

// Control thread.
Stage *create(double sampleRate);
void destroy(Stage *stage);
// lg_master2: settings adopted at the next block (20 ms crossfade). 1 = accepted.
int set(Stage *stage, const LGMaster2 *settings);
// lg_master2_bypass: live A/B, attenuate-only match gain, 30 ms crossfade.
int bypass(Stage *stage, int bypassed, float matchGainDB);
// Frames the stage adds to the master's look-ahead while enabled (the true-peak stage); 0 when off.
int latency(const Stage *stage);
// lg_master2_meter (30 Hz snapshot; zeros while off).
int meter(const Stage *stage, LGMaster2Meter *out);

// Render thread.
bool blockStart(Stage *stage);
void process(Stage *stage, float &left, float &right);

}
