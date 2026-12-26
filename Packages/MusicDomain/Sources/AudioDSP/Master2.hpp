#pragma once
// 61 · The mastering 2.0 stage on the mix bus (BUILD61_ARCHITECT §A5.2; group M owns this file, Master2.cpp and
// GrillaMaster2.h).
//
// GrillaKernel.cpp owns a `Stage *` (made in lg_create, freed in lg_destroy), forwards the C API of
// GrillaMaster2.h to the functions below and, per block and per sample, runs:
//
//     master2On = blockStart(stage, applied)              // block start (adopt settings, A/B, mono)
//     ... master EQ ...
//     if (master2On) process(stage, left, right)          // in place of the 58 glue
//     else if (glue on) glue(left, right)
//     ... cue, master fader, layout fade ...
//     if (master2On) {                                    // the classic master keeps running beside the stage
//         classic = limiter(fader(cue + glue(the stage's input)))
//         blend(stage, left, right, classic)              // engage/let go 20 ms, A/B 30 ms, mono, meters
//     } else limiter(left, right)
//     ... clamp ±0.98 ...
//
// so a stage that is not engaged leaves the classic chain untouched (bit-identical). Fully engaged, without A/B
// or mono, blend leaves the stage's samples exactly as they are. Render-thread functions never allocate, lock or
// do I/O.
#include "GrillaMaster2.h"

namespace grilla::master2 {

struct Stage;

// Control thread.
Stage *create(double sampleRate);
void destroy(Stage *stage);
// lg_master2 and lg_master2_at: settings adopted at the first block start where the song of `revision` (or a later one) plays; 0 = the
// next block. 1 = accepted.
int set(Stage *stage, const LGMaster2 *settings, int revision = 0);
// lg_master2_bypass: live A/B, attenuate-only match gain, 30 ms crossfade.
int bypass(Stage *stage, int bypassed, float matchGainDB);
// lg_master2_mono: both sides summed after the stage, 30 ms.
int mono(Stage *stage, int on);
// Frames the master trails its input by while the latest accepted setting is enabled (the true-peak stage); 0
// when off (the kernel then reports the limiter's).
int latency(const Stage *stage);
// lg_master2_meter (30 Hz snapshot; zeros while off).
int meter(const Stage *stage, LGMaster2Meter *out);

// Render thread.
// `applied`: the revision of the song that plays. Also called inside a block, on the frame where a waiting song is taken.
bool blockStart(Stage *stage, int applied);
void process(Stage *stage, float &left, float &right);
void blend(Stage *stage, float &left, float &right, float classicLeft, float classicRight);

}
