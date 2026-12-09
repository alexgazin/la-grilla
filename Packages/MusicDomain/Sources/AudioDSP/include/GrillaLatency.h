#ifndef GRILLA_LATENCY_H
#define GRILLA_LATENCY_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 60 · Latency lab analysis (LatencyLab.cpp, group L). Worker thread only: these functions allocate
// their scratch memory, so never call them from the audio thread or the input callback.
//
// The probes themselves are defined in LatencyProbe.hpp (LG_PROBE_CHIRP: a 40 ms log sweep from
// 200 Hz to 8 kHz; LG_PROBE_CLICK: a 2 ms pulse around 3 kHz). The kernel plays them with
// lg_latency_probe and returns them with lg_probe_signal (GrillaKernel.h); both use that header, so
// what is played is exactly what is matched here.
//
// lg_latency_find locates `repeats` probes, `intervalFrames` apart, in a recording. A matched filter
// over the whole recording finds the row of probes (robust to a missing or buried one), then a
// GCC-PHAT search around each probe finds its first arrival (the direct sound, ahead of room
// reflections) with a parabolic peak, whatever its polarity. It writes one hit per probe, in order,
// up to `capacity`: lagFrames is where that probe starts in the recording (fractional frames from
// the recording's first frame), and confidence (0...1) is the peak's height over the noise before
// it; under 0.5 the hit is not trusted. A probe whose search window falls outside the recording has
// lagFrames -1 and confidence 0. Returns the hits written, or 0 for invalid arguments or a recording
// shorter than the row of probes.
//
// The app turns each lag into a round trip with the probe's output host time and the recording's
// first input host time, and accepts a measurement when at least 6 of 8 probes reach confidence 0.5
// and their round trips lie within 2 ms (MusicDomain LatencyLab.evaluate).
typedef struct { float lagFrames, confidence; } LGLatencyHit;
int lg_latency_find(const float *recorded, int frames, double rate, int kind, int repeats, int intervalFrames, LGLatencyHit *hits, int capacity);

// Touch -> sound, acoustic method (the --single-mic method of scripts/device/pad_latency.py): the
// microphone hears a quiet finger tap on the glass, then the much louder pad sound. Each pad-sound
// onset is paired with the sharpest quiet transient in the `windowMs` before it. contactSeconds and
// soundSeconds count from the recording's first frame; confidence (0...1) grows with how far the
// tap rises over what came before it (under 0.5 the pair is not trusted). Writes the pairs in time
// order up to `capacity` and returns how many it wrote.
typedef struct { float contactSeconds, soundSeconds, confidence; } LGTapPair;
int lg_latency_tap_pairs(const float *recorded, int frames, double rate, float windowMs, LGTapPair *pairs, int capacity);

// The probe itself (the same samples lg_probe_signal returns once the kernel implements it): with
// `out` NULL it returns the frames needed; with too small a capacity it writes nothing and returns 0.
int lg_latency_probe_shape(int kind, double rate, float *out, int capacity);
#ifdef __cplusplus
}
#endif
#endif
