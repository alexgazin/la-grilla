#pragma once
// 60 · The latency lab's probe signals (group L), defined once for both sides of the loop:
// - the kernel (group K) plays them with lg_latency_probe and hands them out with lg_probe_signal,
//   which is `return grilla::latency::probeSignal(kind, rate, out, capacity);`;
// - lg_latency_find (LatencyLab.cpp) matches the recording against exactly the same samples.
// probeValue is the continuous-time definition, so a simulation can delay a probe by a fraction of
// a frame or stretch it for clock drift without resampling. Header-only, no allocation, no state:
// the kernel can fill a preallocated buffer on the control thread.
#include <cmath>

namespace grilla::latency {

// LG_PROBE_CHIRP (0): a logarithmic sweep, 200 Hz to 8 kHz in 40 ms, with 2 ms raised-cosine edges.
// LG_PROBE_CLICK (1): a 2 ms Ricker pulse centred on 3 kHz (the verify step's short click).
// Both peak at 1.0 (0 dBFS); the kernel applies lg_latency_probe's levelDB.
constexpr double ChirpSeconds = 0.040, ChirpLowHz = 200.0, ChirpHighHz = 8000.0, ChirpFadeSeconds = 0.002;
constexpr double ClickSeconds = 0.002, ClickHz = 3000.0;

inline double probeSeconds(int kind) { return kind == 1 ? ClickSeconds : kind == 0 ? ChirpSeconds : 0.0; }

/// Frames of the probe at `rate` (0 for an unknown kind or rate).
inline int probeLength(int kind, double rate) {
    if (!(rate >= 8000.0 && rate <= 192000.0)) return 0;
    const double seconds = probeSeconds(kind);
    return seconds > 0 ? int(std::ceil(seconds * rate)) : 0;
}

/// The probe's value `seconds` after its first sample; 0 outside it. `rate` only caps the sweep
/// below Nyquist for low sample rates (at 44.1 and 48 kHz the sweep always ends at 8 kHz).
inline double probeValue(int kind, double seconds, double rate) {
    constexpr double pi = 3.14159265358979323846;
    if (kind == 0) {
        if (!(seconds >= 0.0 && seconds < ChirpSeconds)) return 0.0;
        const double high = std::fmin(ChirpHighHz, 0.45 * rate);
        const double k = std::log(high / ChirpLowHz) / ChirpSeconds;
        const double phase = 2.0 * pi * ChirpLowHz * (std::exp(k * seconds) - 1.0) / k;
        double window = 1.0;
        if (seconds < ChirpFadeSeconds) window = 0.5 - 0.5 * std::cos(pi * seconds / ChirpFadeSeconds);
        else if (seconds > ChirpSeconds - ChirpFadeSeconds) window = 0.5 - 0.5 * std::cos(pi * (ChirpSeconds - seconds) / ChirpFadeSeconds);
        return window * std::sin(phase);
    }
    if (kind == 1) {
        if (!(seconds >= 0.0 && seconds < ClickSeconds)) return 0.0;
        const double hz = std::fmin(ClickHz, 0.2 * rate);
        const double x = pi * hz * (seconds - 0.5 * ClickSeconds);
        return (1.0 - 2.0 * x * x) * std::exp(-x * x);
    }
    return 0.0;
}

/// Writes the probe sampled at `rate`. With `out` NULL or `capacity` 0 it returns the frames needed;
/// with too small a capacity it writes nothing and returns 0; otherwise it returns the frames written.
inline int probeSignal(int kind, double rate, float *out, int capacity) {
    const int length = probeLength(kind, rate);
    if (length <= 0) return 0;
    if (!out || capacity <= 0) return length;
    if (capacity < length) return 0;
    for (int i = 0; i < length; i++) out[i] = float(probeValue(kind, double(i) / rate, rate));
    return length;
}

} // namespace grilla::latency
