#ifndef GRILLA_LATENCY_H
#define GRILLA_LATENCY_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 60 · Latency lab analysis (LatencyLab.cpp, group L). Worker thread, no I/O.
//
// lg_latency_find matches the recording against the exact probe (lg_probe_signal in GrillaKernel.h)
// with GCC-PHAT and a parabolic peak: one hit per probe found, with its lag in frames from the
// recording's first frame and a confidence 0...1 (under 0.5 = not trusted). The app turns lags into
// round trips with the probe and input host-time stamps, and accepts a measurement when at least 6
// of 8 probes are found with confidence >= 0.5 and a spread <= 2 ms. Step 0: returns 0 hits.
typedef struct { float lagFrames, confidence; } LGLatencyHit;
int lg_latency_find(const float *recorded, int frames, double rate, int kind, int repeats, int intervalFrames, LGLatencyHit *hits, int capacity);
// Touch -> sound, acoustic method (the --single-mic method of scripts/device/pad_latency.py): each
// finger tap on the glass and the sound that follows within windowMs, in seconds from the
// recording's first frame. Returns the pairs found. Step 0: 0.
typedef struct { float contactSeconds, soundSeconds, confidence; } LGTapPair;
int lg_latency_tap_pairs(const float *recorded, int frames, double rate, float windowMs, LGTapPair *pairs, int capacity);
#ifdef __cplusplus
}
#endif
#endif
