// La Grilla instrument metrics (build 59): shared by Tools/InstrumentLab/lgs_lab.cpp (the pipeline)
// and Tests/instrument_contract_test.cpp (which proves the metrics on synthetic banks).
// Header-only, C++17, no dependencies.
#ifndef LA_GRILLA_INSTRUMENT_METRICS_HPP
#define LA_GRILLA_INSTRUMENT_METRICS_HPP
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace lgmetrics {
constexpr double Pi = 3.14159265358979323846;

inline double db(double v) { return v > 0 ? 20 * std::log10(v) : -200; }

// BS.1770 K-weighting (pre-filter shelf + RLB high-pass) at any rate.
struct Biquad {
    double b0, b1, b2, a1, a2, z1 = 0, z2 = 0;
    double run(double x) { const double y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y; }
};
inline std::array<Biquad, 2> kWeighting(double rate) {
    double f0 = 1681.974450955533, G = 3.999843853973347, Q = 0.7071752369554196;
    double K = std::tan(Pi * f0 / rate), Vh = std::pow(10.0, G / 20), Vb = std::pow(Vh, 0.4996667741545416);
    double a0 = 1 + K / Q + K * K;
    Biquad shelf{(Vh + Vb * K / Q + K * K) / a0, 2 * (K * K - Vh) / a0, (Vh - Vb * K / Q + K * K) / a0, 2 * (K * K - 1) / a0, (1 - K / Q + K * K) / a0};
    f0 = 38.13547087602444; Q = 0.5003270373238773; K = std::tan(Pi * f0 / rate); a0 = 1 + K / Q + K * K;
    Biquad high{1, -2, 1, 2 * (K * K - 1) / a0, (1 - K / Q + K * K) / a0};
    return {shelf, high};
}

// Ungated K-weighted loudness (LKFS) of frames [from, from + count) of interleaved PCM in [-1, 1).
// Frames past the end count as silence, so a short hit and a long note are measured over the same
// window ("as loud as the reference's first second" means the same thing for both).
inline double loudness(const std::vector<float> &x, int channels, double rate, size_t from, size_t count) {
    const size_t frames = x.size() / size_t(channels);
    if (from >= frames || count == 0) return -120;
    const size_t window = count;
    count = std::min(count, frames - from);
    double sum = 0;
    for (int c = 0; c < channels; c++) {
        auto filters = kWeighting(rate);
        const size_t warm = std::min(from, size_t(rate * 0.05));
        for (size_t i = from - warm; i < from; i++) filters[1].run(filters[0].run(x[i * size_t(channels) + size_t(c)]));
        double channel = 0;
        for (size_t i = from; i < from + count; i++) {
            const double y = filters[1].run(filters[0].run(x[i * size_t(channels) + size_t(c)]));
            channel += y * y;
        }
        sum += channel / double(window);
    }
    return sum > 0 ? -0.691 + 10 * std::log10(sum) : -120;
}

inline double peakDB(const std::vector<float> &x) {
    double peak = 0;
    for (float v : x) peak = std::max(peak, double(std::abs(v)));
    return db(peak);
}

// High-frequency energy of a short window (second difference ≈ a steep high-pass).
inline double hfEnergy(const std::vector<float> &m, size_t from, size_t count) {
    double e = 0;
    for (size_t i = from + 2; i < from + count && i < m.size(); i++) {
        const double d = double(m[i]) - 2.0 * m[i - 1] + m[i - 2];
        e += d * d;
    }
    return count ? e / double(count) : 0;
}

struct Seam { double burstDB = 0, jump = 0, dipDB = 0; };

// A loop seam as the kernel plays it (256-frame crossfade from loopEnd into loopStart, then on from
// loopStart + 256), compared with the loop body. burstDB: HF energy at the seam over the 90th
// percentile of the HF energy of 256-frame windows in the loop (a click shows as a burst). jump: the largest sample
// step at the seam over the 95th percentile of the largest steps of 16-frame windows in the loop. dipDB:
// the energy of the 256-frame crossfade against the mean energy of its two inputs; loop points
// out of phase cancel in the crossfade (a "thump" the kernel's crossfade cannot hide).
// `zone` is mono, zone-relative; loopEnd is exclusive (the zone ends there in the core).
inline Seam seam(const std::vector<float> &zone, long loopStart, long loopEnd) {
    Seam out;
    const long fade = 256, half = 512;
    if (loopStart <= 0 || loopEnd - loopStart < fade * 4 || loopEnd > long(zone.size()) || loopEnd < half) return out;
    std::vector<float> played;
    for (long i = loopEnd - half; i < loopEnd; i++) {
        float v = zone[size_t(i)];
        if (i >= loopEnd - fade) {
            const float w = float(i - (loopEnd - fade)) / float(fade);
            v = v * (1 - w) + zone[size_t(loopStart + (i - (loopEnd - fade)))] * w;
        }
        played.push_back(v);
    }
    for (long i = loopStart + fade; i < loopStart + fade + half && i < loopEnd; i++) played.push_back(zone[size_t(i)]);
    if (played.size() < size_t(half + 16)) return out;
    const double seamHF = hfEnergy(played, size_t(half - 128), 256);
    std::vector<double> body, steps;
    for (long at = loopStart; at + 256 < loopEnd; at += 256) body.push_back(hfEnergy(zone, size_t(at), 256));
    for (long at = loopStart + 1; at + 16 < loopEnd; at += 16) {
        double worst = 0;
        for (long i = at; i < at + 16; i++) worst = std::max(worst, std::abs(double(zone[size_t(i)]) - zone[size_t(i - 1)]));
        steps.push_back(worst);
    }
    std::sort(body.begin(), body.end());
    std::sort(steps.begin(), steps.end());
    // Reference: the 90th percentile of the loop's 256-frame HF windows. A low note's sharp edge
    // falls in only some windows (its period is longer than the window), so the median would make
    // an ordinary edge at the seam look like a click.
    const double medianHF = body.empty() ? 0 : body[std::min(body.size() - 1, body.size() * 90 / 100)];
    // Buzzy low notes (brass, reeds) have a sharp edge every period, so the reference is the
    // 95th percentile of the 16-frame maxima: a real discontinuity stands out above all of them.
    const double highStep = steps.empty() ? 0 : steps[std::min(steps.size() - 1, steps.size() * 95 / 100)];
    out.burstDB = (medianHF > 0 && seamHF > 0) ? 10 * std::log10(seamHF / medianHF) : 0;
    double worst = 0;
    for (size_t i = size_t(half - 8); i < size_t(half + 8); i++) worst = std::max(worst, std::abs(double(played[i]) - played[i - 1]));
    out.jump = highStep > 0 ? worst / highStep : 0;
    // Same 256 frames, mixed against unmixed: independent of where the window falls in a slow
    // waveform's cycle (a low note's period can be longer than the window).
    double during = 0, alone = 0;
    for (long o = 0; o < fade; o++) {
        const double a = zone[size_t(loopEnd - fade + o)], b = zone[size_t(loopStart + o)];
        during += double(played[size_t(half - fade + o)]) * played[size_t(half - fade + o)];
        alone += 0.5 * (a * a + b * b);
    }
    out.dipDB = (alone > 0 && during > 0) ? 10 * std::log10(during / alone) : 0;
    return out;
}

// The contract limits for a seam (architect A9 §6).
constexpr double MaxSeamBurstDB = 3.0, MaxSeamJump = 1.5, MinSeamDipDB = -3.0;
inline bool seamClicks(const Seam &s) { return s.burstDB > MaxSeamBurstDB || s.jump > MaxSeamJump || s.dipDB < MinSeamDipDB; }

struct ZoneKey { int pitch, velocityTop, kind; };

// Range coverage: for each layer (velocityTop) every pitch in [lo, hi] has a note zone at most
// `allowed` semitones away. Returns the number of uncovered (layer, pitch) pairs.
inline int coverageGaps(const std::vector<ZoneKey> &zones, int lo, int hi, int allowed) {
    std::vector<int> tops;
    for (const auto &z : zones) if (z.kind == 0 && std::find(tops.begin(), tops.end(), z.velocityTop) == tops.end()) tops.push_back(z.velocityTop);
    int gaps = 0;
    for (int top : tops) {
        for (int pitch = lo; pitch <= hi; pitch++) {
            int nearest = 1000;
            for (const auto &z : zones) if (z.kind == 0 && z.velocityTop == top) nearest = std::min(nearest, std::abs(z.pitch - pitch));
            if (nearest > allowed) gaps++;
        }
    }
    return gaps;
}

// Allowed distance for a core step (architect A9 §1): ⌈step / 2⌉ + 1.
inline int allowedDistance(int step) { return (step + 1) / 2 + 1; }
}  // namespace lgmetrics
#endif
