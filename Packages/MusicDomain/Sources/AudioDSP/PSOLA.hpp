// 60 · TD-PSOLA building blocks shared by the live tune insert (LiveTune.hpp, audio thread) and the
// offline renderer (TuneRender.cpp, worker thread), group T. Pitch-synchronous overlap-add after
// Moulines and Charpentier (1990): grains of two analysis periods under a Hann window, cut at
// analysis marks one period apart and laid down at synthesis marks spaced by the target period, so
// the output pitch is set by the synthesis spacing while the spectral envelope (the formants) stays
// with the grain. A formant shift resamples each grain by 2^(semitones / 12) before the overlap-add.
//
// The inline parts are plain C++17 with no allocation, locks or I/O (the live insert uses them on
// the audio thread); findMarks and hzAt are offline (PSOLA.cpp). Everything is deterministic.
#pragma once
#include <cmath>
#include <cstdint>
#include <vector>

namespace lgpsola {

constexpr double kPi = 3.14159265358979323846;

// Transposed direct form II biquad (RBJ cookbook), float state. Coefficient design calls cos/sin, so
// the live insert redesigns at most once per 4 ms hop.
struct Biquad {
    float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
    void lowpass(double hz, double q, double rate) {
        double w = 2.0 * kPi * std::fmin(hz, 0.45 * rate) / rate, c = std::cos(w), s = std::sin(w), alpha = s / (2.0 * q);
        double a0 = 1.0 + alpha;
        b0 = float((1.0 - c) / 2.0 / a0); b1 = float((1.0 - c) / a0); b2 = b0;
        a1 = float(-2.0 * c / a0); a2 = float((1.0 - alpha) / a0);
    }
    void highpass(double hz, double q, double rate) {
        double w = 2.0 * kPi * std::fmin(hz, 0.45 * rate) / rate, c = std::cos(w), s = std::sin(w), alpha = s / (2.0 * q);
        double a0 = 1.0 + alpha;
        b0 = float((1.0 + c) / 2.0 / a0); b1 = float(-(1.0 + c) / a0); b2 = b0;
        a1 = float(-2.0 * c / a0); a2 = float((1.0 - alpha) / a0);
    }
    float run(float x) {
        float y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
    void flush() {  // keeps denormals out of a decaying state
        if (std::fabs(z1) < 1e-20f) z1 = 0;
        if (std::fabs(z2) < 1e-20f) z2 = 0;
    }
    void clear() { z1 = z2 = 0; }
    // The steady state for a constant input x (a low-pass then outputs x at once).
    void prime(float x) {
        z2 = (b2 - a2) * x;
        z1 = (b1 - a1) * x + z2;
    }
};

// 4-point, 3rd-order Hermite interpolation between x0 and x1 (t in [0, 1)).
inline float hermite(float xm1, float x0, float x1, float x2, float t) {
    float c1 = 0.5f * (x1 - xm1);
    float c2 = xm1 - 2.5f * x0 + 2.0f * x1 - 0.5f * x2;
    float c3 = 0.5f * (x2 - xm1) + 1.5f * (x0 - x1);
    return ((c3 * t + c2) * t + c1) * t + x0;
}

// One grain: for every output index i in [first, last], u = i - ts (the distance from the
// synthesis mark), the window w = 0.5 + 0.5 cos(pi u / h) (a Hann window of 2h), and the source
// position ta + u * resample (resample = 2^(formant / 12); 1 keeps the formants). `put(i, w, pos)`
// reads the source at pos and accumulates w times it and w. The window runs on a phasor, so a grain
// costs no trigonometry per sample.
template <class Put>
inline void grain(double ts, double ta, double h, double resample, int64_t first, int64_t last, Put &&put) {
    if (last < first || !(h > 0)) return;
    const double step = kPi / h;
    const double u0 = double(first) - ts;
    double c = std::cos(step * u0), s = std::sin(step * u0);
    const double cs = std::cos(step), sn = std::sin(step);
    for (int64_t i = first; i <= last; ++i) {
        double u = double(i) - ts;
        float w = float(0.5 + 0.5 * c);
        if (std::fabs(u) >= h) w = 0.0f;
        put(i, w, ta + u * resample);
        double c2 = c * cs - s * sn;
        s = c * sn + s * cs;
        c = c2;
    }
}

// The nearest pitch (integer MIDI) whose pitch class is in mask (bit n = pitch class n, C = bit 0;
// 0 or 0xFFF = every semitone). Ties go down.
inline int nearestAllowed(double midi, int32_t mask) {
    mask &= 0xFFF;
    if (mask == 0) mask = 0xFFF;
    int k0 = int(std::floor(midi + 0.5));
    int best = k0;
    double bestDistance = 1e9;
    for (int d = 0; d <= 6; ++d) {
        for (int sign = -1; sign <= 1; sign += 2) {
            int k = k0 + sign * d;
            int pc = ((k % 12) + 12) % 12;
            if (!((mask >> pc) & 1)) continue;
            double distance = std::fabs(midi - double(k));
            if (distance < bestDistance - 1e-9 || (std::fabs(distance - bestDistance) <= 1e-9 && k < best)) { best = k; bestDistance = distance; }
        }
    }
    return best;
}

inline bool allowed(int midi, int32_t mask) {
    mask &= 0xFFF;
    if (mask == 0) return true;
    return (mask >> (((midi % 12) + 12) % 12)) & 1;
}

// --- Offline analysis (PSOLA.cpp; worker thread, allocates) --------------------------------------
// One analysis mark per period of the voiced runs of an interleaved signal (the channels are
// summed): a run is a stretch of 10 ms f0 frames with hz > 0 (and voiced >= 0.5 when given; gaps of
// up to two frames are bridged). Each run is low-passed forward and backward (zero phase) at 1.5 x
// the local f0, the first mark is its highest peak in the run's first period and every next mark
// the biased peak within +-P/4 of the previous mark + P (P = rate / f0 there).
struct Mark { int64_t position; float period; };
struct MarkRun { int64_t first, last; };  // indices into the mark list of one voiced run
void findMarks(const float *x, int64_t frames, int channels, double rate, const float *hz, const float *voiced, int f0Frames,
               std::vector<Mark> &marks, std::vector<MarkRun> *runs = nullptr);
// The f0 track (100 fps) at a sample position: linear between voiced frames, the nearer voiced
// frame next to an unvoiced one, 0 when neither neighbour is voiced.
double hzAt(const float *hz, const float *voiced, int f0Frames, double position, double rate);

}  // namespace lgpsola
