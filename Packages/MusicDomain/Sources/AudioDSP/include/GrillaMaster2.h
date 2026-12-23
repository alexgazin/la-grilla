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
// cue and the master fader follow it; the ceiling is held after the fader (`faderDB`), so the ±0.98 clamp is
// never reached. Disabled (or never set) = bit-identical: the stage is never called.
//
// While the stage plays, the classic master (glue, fader, limiter) keeps running beside it on a copy, so
// engaging and letting go (20 ms) and the live A/B (30 ms) crossfade with the real classic sound; "A" is
// exactly what the song sounds like without mastering.

// lowHz 60…400 and highHz 1500…8000 (the crossovers); per band threshold (dB under the band's slow
// loudness, 0…24), ratio 1…4 (1 = no glue), attack 0.1…200 ms and release 10…3000 ms; character shelves and
// bell −8…+8 dB; width 0…1.5 (1 = as is); bassMono 1 = mono below lowHz; gainDB make-up −12…+18; ceilingDBTP
// −3…−0.1 (held after the fader); enabled 0/1; faderDB the master fader that follows the stage (−61…+6, the
// value lg_master receives). A disabled setting is always accepted whatever the other fields hold.
typedef struct { float lowHz, highHz; float thresholdDB[3], ratio[3], attackMs[3], releaseMs[3];
                 float lowShelfDB, midDB, highShelfDB, width; int32_t bassMono; float gainDB, ceilingDBTP; int32_t enabled;
                 float faderDB; } LGMaster2;
// Control thread: adopted at the next block (parameters glide over 20 ms; engaging and letting go crossfade
// with the classic master over 20 ms). Returns 1, or 0 when refused.
int lg_master2(LGKernel *k, const LGMaster2 *settings);
// 84 · The same, staged with a song: the settings are adopted together with the project of this revision (the one given to
// lg_submit_project_eq), so a song that waits for the next bar keeps its old master until its own notes and faders play. A
// later call replaces settings that still wait. Revision 0 = the next block, as above.
int lg_master2_at(LGKernel *k, const LGMaster2 *settings, int32_t revision);
// Live A/B: bypass 1 plays the classic master ("A · Before"), 0 the stage; matchGainDB = LUFS(B) − LUFS(A)
// only attenuates the louder side (StudioMixAudition's rule), 30 ms crossfade. Pass 0 to compare as is.
int lg_master2_bypass(LGKernel *k, int bypass, float matchGainDB);
// "Listen in mono": both sides summed to mono after the stage (30 ms), for the A/B too. 1 = accepted.
int lg_master2_mono(LGKernel *k, int mono);
// Frames of look-ahead on the master: the true-peak stage's while mastering is enabled (it replaces the
// limiter), else the limiter's (lg_limiter_latency). OfflineRenderer drops exactly this many frames.
int lg_master_latency(LGKernel *k);
// Live meters at 30 Hz (LoudnessMeterStack), of what plays (after the fader and the A/B): momentary and
// short-term LUFS (K-weighting, BS.1770-4), true peak (4× oversampled, the meter's interpolator), the stereo
// correlation over the short-term window and the glue's reduction per band (dB, ≥ 0). Returns 1 (zeros while
// the stage is off).
typedef struct { float momentaryLUFS, shortTermLUFS, truePeakDBTP, correlation, reductionDB[3]; } LGMaster2Meter;
int lg_master2_meter(LGKernel *k, LGMaster2Meter *meter);

// ---- Standalone pieces (no kernel; the thread that owns the object) ----
// The true-peak ceiling alone, the C++ port of the Swift `TruePeakCeiling` (TruePeakParityTests): aimDBTP is
// where it aims once it engages (−1.15 for a −1 dBTP promise). In place: `frames` in, the frames that leave
// the stage written over the start (fewer only while the look-ahead fills); returns their count. `gains`
// (optional, `frames` long) receives each written frame's gain.
typedef struct LGTruePeak LGTruePeak;
LGTruePeak *lg_true_peak_create(int32_t sampleRate, double aimDBTP);
int32_t lg_true_peak_latency(const LGTruePeak *stage);
int32_t lg_true_peak_process(LGTruePeak *stage, float *left, float *right, int32_t frames, double *gains);
// The deepest reduction so far in dB (≥ 0) and whether it ever engaged.
double lg_true_peak_max_reduction(const LGTruePeak *stage);
void lg_true_peak_destroy(LGTruePeak *stage);

// The whole stage offline, exactly as the kernel runs it fully engaged, followed by the fader (`faderDB`): the
// measurement renders the song's master input once and re-runs this per target without rendering again.
// In place; the output trails the input by `latency` frames (zeros first), so flush with `latency` zeros.
typedef struct LGMaster2Offline LGMaster2Offline;
LGMaster2Offline *lg_master2_offline_create(double sampleRate, const LGMaster2 *settings);   // NULL if refused
int32_t lg_master2_offline_latency(const LGMaster2Offline *stage);
void lg_master2_offline_process(LGMaster2Offline *stage, float *left, float *right, int32_t frames);
// The true-peak ceiling's deepest reduction so far (dB ≥ 0): above 6 dB the target needs more squeezing than
// sounds good (the "too loud" advice).
double lg_master2_offline_max_reduction(const LGMaster2Offline *stage);
void lg_master2_offline_destroy(LGMaster2Offline *stage);

// Streaming loudness analysis: integrated loudness (BS.1770-4: K-weighting, 400 ms blocks at 75 % overlap,
// −70 LUFS absolute and −10 LU relative gates), loudness range (EBU Tech 3342: 3 s short-term values every
// 100 ms, −70 absolute and −20 LU relative gates, 10th to 95th percentile), true peak (the meter's 4×
// interpolator, silence padding both ends), sample peak, stereo correlation and the loudest short-term and
// momentary values. Equal to the Swift `LoudnessMeter` within 0.01 LU.
typedef struct { double integratedLUFS, loudnessRange, truePeakDBTP, samplePeakDBFS, correlation, maxShortTermLUFS, maxMomentaryLUFS;
                 int64_t frames; } LGLoudnessResult;
typedef struct LGLoudness LGLoudness;
LGLoudness *lg_loudness_create(double sampleRate);
int lg_loudness_push(LGLoudness *meter, const float *left, const float *right, int32_t frames);
// −INFINITY loudness for silence; −200 dB peaks for silence.
int lg_loudness_result(const LGLoudness *meter, LGLoudnessResult *result);
// The K-weighted mean square (both channels summed) of every complete 100 ms block in order, for the loudest
// 8 bars; copies at most `capacity` and returns how many blocks there are.
int64_t lg_loudness_blocks(const LGLoudness *meter, float *power, int64_t capacity);
void lg_loudness_destroy(LGLoudness *meter);
#ifdef __cplusplus
}
#endif
#endif
