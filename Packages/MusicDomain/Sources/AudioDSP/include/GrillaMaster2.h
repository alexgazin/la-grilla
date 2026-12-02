#ifndef GRILLA_MASTER2_H
#define GRILLA_MASTER2_H
#include <stdint.h>
#include "GrillaKernel.h"
#ifdef __cplusplus
extern "C" {
#endif
// 61 · Mastering 2.0 on the mix bus (BUILD61_ARCHITECT §A5.2; group M owns this header, Master2.hpp and
// Master2.cpp). When enabled the stage sits after the master EQ in place of the 58 glue and the sample-peak
// limiter: a 3-band Linkwitz–Riley glue, character shelves and a mid bell, mid/side width with mono bass,
// make-up gain, and a C++ port of the Swift `TruePeakCeiling` as the last stage, live and in exports. The
// cue, the master fader and the ±0.98 clamp stay after it. Disabled (or never set) = bit-identical.
//
// Step 0: the stage never engages. lg_master2 accepts a disabled setting (and refuses an enabled one),
// lg_master2_bypass refuses, lg_master_latency equals lg_limiter_latency, lg_master2_meter writes zeros.
// GrillaKernel.cpp already calls the stage at block start and per sample; group M fills Master2.cpp.

// lowHz 120…400 and highHz 1500…6000 (the crossovers); per band threshold (dB under the band's slow
// loudness), ratio 1…3, attack and release (ms); character shelves and bell (dB); width 0…1.5 (1 = as is);
// bassMono 1 = mono below lowHz; gainDB make-up (−12…+18); ceilingDBTP (−3…−0.1); enabled 0/1.
typedef struct { float lowHz, highHz; float thresholdDB[3], ratio[3], attackMs[3], releaseMs[3];
                 float lowShelfDB, midDB, highShelfDB, width; int32_t bassMono; float gainDB, ceilingDBTP; int32_t enabled; } LGMaster2;
// Control thread: adopted at the next block with a 20 ms crossfade. Returns 1, or 0 when refused.
int lg_master2(LGKernel *k, const LGMaster2 *settings);
// Live A/B: bypass 1 plays the classic master, 0 the stage; matchGainDB only attenuates the louder side
// (StudioMixAudition's rule), 30 ms crossfade.
int lg_master2_bypass(LGKernel *k, int bypass, float matchGainDB);
// Frames of look-ahead on the master: the limiter's (lg_limiter_latency) plus the true-peak stage's while
// mastering is enabled. OfflineRenderer drops exactly this many frames.
int lg_master_latency(LGKernel *k);
// Live meters at 30 Hz (LoudnessMeterStack): momentary and short-term LUFS (K-weighting), true peak, the
// stereo correlation and the reduction per band (dB, ≥ 0). Returns 1 (zeros while the stage is off).
typedef struct { float momentaryLUFS, shortTermLUFS, truePeakDBTP, correlation, reductionDB[3]; } LGMaster2Meter;
int lg_master2_meter(LGKernel *k, LGMaster2Meter *meter);
#ifdef __cplusplus
}
#endif
#endif
