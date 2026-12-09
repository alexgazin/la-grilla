// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 60 · Latency lab analysis (GrillaLatency.h, group L): GCC-PHAT against the kernel's probe and the
// acoustic tap pairs. Worker thread only (it allocates scratch memory); never the audio thread.
#include "GrillaLatency.h"
#include "LatencyProbe.hpp"
#include <algorithm>
#include <cmath>
#include <complex>
#include <cstddef>
#include <vector>

namespace {

using Complex = std::complex<double>;
constexpr double Pi = 3.14159265358979323846;

size_t powerOfTwo(size_t at) { size_t n = 1; while (n < at) n <<= 1; return n; }

/// Iterative radix-2 FFT in double precision (analysis, not real time); `inverse` scales by 1/n.
class Transform {
public:
    explicit Transform(size_t size) : n(size), twiddles(size / 2) {
        for (size_t k = 0; k < n / 2; k++) twiddles[k] = std::polar(1.0, -2.0 * Pi * double(k) / double(n));
    }
    size_t size() const { return n; }
    void run(std::vector<Complex> &data, bool inverse) const {
        for (size_t i = 1, j = 0; i < n; i++) {
            size_t bit = n >> 1;
            for (; j & bit; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j) std::swap(data[i], data[j]);
        }
        for (size_t length = 2; length <= n; length <<= 1) {
            const size_t half = length / 2, stride = n / length;
            for (size_t start = 0; start < n; start += length) {
                for (size_t k = 0; k < half; k++) {
                    const Complex w = inverse ? std::conj(twiddles[k * stride]) : twiddles[k * stride];
                    const Complex a = data[start + k], b = data[start + k + half] * w;
                    data[start + k] = a + b; data[start + k + half] = a - b;
                }
            }
        }
        if (inverse) { const double scale = 1.0 / double(n); for (auto &value : data) value *= scale; }
    }
private:
    size_t n;
    std::vector<Complex> twiddles;
};

/// The probe's spectrum at one transform size, and which bins carry it (the sweep's band).
struct ProbeSpectrum {
    std::vector<Complex> bins;
    std::vector<unsigned char> band;
    ProbeSpectrum(const Transform &transform, const std::vector<float> &probe) : bins(transform.size()), band(transform.size(), 0) {
        for (size_t i = 0; i < probe.size() && i < bins.size(); i++) bins[i] = Complex(probe[i], 0);
        transform.run(bins, false);
        double peak = 0;
        for (const auto &bin : bins) peak = std::max(peak, std::norm(bin));
        // Bins within 30 dB of the strongest one: the sweep's band. Outside it there is only noise,
        // which PHAT would otherwise raise to the same weight as the signal.
        for (size_t k = 0; k < bins.size(); k++) band[k] = peak > 0 && std::norm(bins[k]) >= peak * 1e-3 ? 1 : 0;
    }
};

/// Cross-correlation of `signal` (zero padded) with the probe: out[k] = sum x[n + k] p[n]. With
/// `phat`, every in-band bin is whitened to |G|^(1 - beta) first (beta 1 = classic PHAT).
std::vector<double> correlate(const Transform &transform, const ProbeSpectrum &probe, const float *signal, size_t count, bool phat, double beta) {
    std::vector<Complex> bins(transform.size());
    for (size_t i = 0; i < count && i < bins.size(); i++) bins[i] = Complex(signal[i], 0);
    transform.run(bins, false);
    double strongest = 0;
    for (size_t k = 0; k < bins.size(); k++) {
        bins[k] = probe.band[k] ? bins[k] * std::conj(probe.bins[k]) : Complex(0, 0);
        strongest = std::max(strongest, std::abs(bins[k]));
    }
    if (phat && strongest > 0) {
        const double floor = strongest * 1e-9;
        for (size_t k = 0; k < bins.size(); k++) {
            if (!probe.band[k]) continue;
            const double magnitude = std::abs(bins[k]);
            bins[k] /= std::pow(std::max(magnitude, floor), beta);
        }
    }
    transform.run(bins, true);
    std::vector<double> out(bins.size());
    for (size_t k = 0; k < bins.size(); k++) out[k] = bins[k].real();
    return out;
}

double parabolic(double before, double peak, double after) {
    const double curve = before - 2.0 * peak + after;
    if (!(std::fabs(curve) > 1e-300)) return 0.0;
    return std::clamp(0.5 * (before - after) / curve, -0.5, 0.5);
}

/// One probe's first arrival in a search window of a GCC-PHAT correlation: the strongest peak, then
/// the earliest peak at least half as high within 3 ms before it (the direct path comes before the
/// table's and the room's reflections). Confidence compares that peak with the noise before it.
LGLatencyHit firstArrival(const std::vector<double> &r, size_t first, size_t last, double rate, double offset) {
    LGLatencyHit hit{-1.0f, 0.0f};
    if (last <= first + 4 || last >= r.size()) return hit;
    size_t strongest = first;
    for (size_t k = first; k <= last; k++) if (std::fabs(r[k]) > std::fabs(r[strongest])) strongest = k;
    const double maximum = std::fabs(r[strongest]);
    if (!(maximum > 0)) return hit;
    const size_t lookBack = size_t(std::lround(0.003 * rate));
    size_t chosen = strongest;
    for (size_t k = strongest > first + lookBack ? strongest - lookBack : first + 1; k < strongest; k++) {
        const double value = std::fabs(r[k]);
        if (value >= 0.5 * maximum && value >= std::fabs(r[k - 1]) && value >= std::fabs(r[k + 1])) { chosen = k; break; }
    }
    if (chosen <= first) chosen = first + 1;
    if (chosen >= last) chosen = last - 1;
    const double height = std::fabs(r[chosen]);
    const double delta = parabolic(std::fabs(r[chosen - 1]), height, std::fabs(r[chosen + 1]));
    // Noise: before the arrival (reverberation only follows it); the whole window when the arrival
    // sits at its start. A guard of 2 ms keeps the peak's own skirt out.
    const size_t guard = size_t(std::lround(0.002 * rate)), minimum = size_t(std::lround(0.005 * rate));
    double power = 0; size_t samples = 0;
    if (chosen > first + guard + minimum) {
        for (size_t k = first; k + guard < chosen; k++) { power += r[k] * r[k]; samples++; }
    } else {
        for (size_t k = first; k <= last; k++) {
            if (k + guard >= chosen && k <= strongest + guard) continue;
            power += r[k] * r[k]; samples++;
        }
    }
    if (!samples) return hit;
    const double noise = std::sqrt(power / double(samples));
    const double ratio = noise > 0 ? height / noise : 1e9;
    // A noise-only window peaks near 4x its RMS; a probe even at 10 dB SNR stands far above that.
    hit.confidence = float(std::clamp((ratio - 6.0) / 6.0, 0.0, 1.0));
    hit.lagFrames = float(offset + double(chosen) + delta);
    return hit;
}

} // namespace

extern "C" int lg_latency_probe_shape(int kind, double rate, float *out, int capacity) {
    return grilla::latency::probeSignal(kind, rate, out, capacity);
}

extern "C" int lg_latency_find(const float *recorded, int frames, double rate, int kind, int repeats, int intervalFrames, LGLatencyHit *hits, int capacity) {
    if (!recorded || !hits || capacity <= 0 || frames <= 0 || repeats <= 0 || repeats > 64 || intervalFrames < 0) return 0;
    if (repeats > 1 && intervalFrames <= 0) return 0;
    const int length = grilla::latency::probeLength(kind, rate);
    if (length <= 0 || frames > (1 << 23)) return 0;
    const long long needed = (long long)length + (long long)(repeats - 1) * intervalFrames;
    if (needed > frames) return 0;
    std::vector<float> probe(static_cast<size_t>(length));
    grilla::latency::probeSignal(kind, rate, probe.data(), length);

    // 1 · The row: a band-limited matched filter over the whole recording, its envelope held over
    // ±0.5 ms (clock drift moves a late probe by a few frames), then the start whose row of probes
    // collects the most energy.
    const Transform whole(powerOfTwo(size_t(frames) + size_t(length)));
    const ProbeSpectrum wholeProbe(whole, probe);
    const std::vector<double> matched = correlate(whole, wholeProbe, recorded, size_t(frames), false, 0);
    const size_t last = size_t(frames - length);
    const int hold = std::max(1, int(std::lround(0.0005 * rate)));
    std::vector<double> envelope(last + 1, 0.0);
    for (size_t k = 0; k <= last; k++) {
        double value = 0;
        const size_t from = k >= size_t(hold) ? k - size_t(hold) : 0, to = std::min(last, k + size_t(hold));
        for (size_t j = from; j <= to; j++) value = std::max(value, std::fabs(matched[j]));
        envelope[k] = value;
    }
    const size_t starts = size_t(frames) - size_t(needed);
    size_t row = 0; double best = -1;
    for (size_t start = 0; start <= starts; start++) {
        double sum = 0;
        for (int i = 0; i < repeats; i++) sum += envelope[start + size_t(i) * size_t(intervalFrames)];
        if (sum > best) { best = sum; row = start; }
    }

    // 2 · Each probe: GCC-PHAT on a window around its place in the row, first arrival, sub-frame peak.
    const int window = int(std::lround(0.020 * rate)), tail = int(std::lround(0.005 * rate));
    const size_t span = size_t(2 * window + length + tail);
    const Transform local(powerOfTwo(span + size_t(length)));
    const ProbeSpectrum localProbe(local, probe);
    std::vector<float> segment(span);
    const int count = std::min(repeats, capacity);
    for (int i = 0; i < count; i++) {
        hits[i] = {-1.0f, 0.0f};
        // The row's own peak for this probe (within 1 ms), the centre of the search.
        const long long expected = (long long)row + (long long)i * intervalFrames;
        const int reach = std::max(hold, int(std::lround(0.001 * rate)));
        long long centre = expected; double height = -1;
        for (long long k = std::max(0LL, expected - reach); k <= std::min((long long)last, expected + reach); k++) {
            if (std::fabs(matched[size_t(k)]) > height) { height = std::fabs(matched[size_t(k)]); centre = k; }
        }
        const long long begin = centre - window;
        for (size_t j = 0; j < span; j++) {
            const long long at = begin + (long long)j;
            segment[j] = at >= 0 && at < frames ? recorded[at] : 0.0f;
        }
        if (begin + (long long)window + length > frames) continue;
        const std::vector<double> r = correlate(local, localProbe, segment.data(), span, true, 1.0);
        hits[i] = firstArrival(r, 0, size_t(2 * window), rate, double(begin));
    }
    return count;
}

extern "C" int lg_latency_tap_pairs(const float *recorded, int frames, double rate, float windowMs, LGTapPair *pairs, int capacity) {
    if (!recorded || !pairs || capacity <= 0 || frames <= 0 || !(rate >= 8000 && rate <= 192000) || !(windowMs > 2 && windowMs <= 1000)) return 0;
    // Block peaks every 0.5 ms (the hop of pad_latency.py at 48 kHz is 0.67 ms).
    const int hop = std::max(4, int(std::lround(0.0005 * rate)));
    const int blocks = frames / hop;
    if (blocks < 16) return 0;
    std::vector<float> peak(size_t(blocks), 0.0f);
    float loudest = 0;
    for (int b = 0; b < blocks; b++) {
        float value = 0;
        for (int j = 0; j < hop; j++) value = std::max(value, std::fabs(recorded[b * hop + j]));
        if (!std::isfinite(value)) value = 0;
        peak[size_t(b)] = value; loudest = std::max(loudest, value);
    }
    if (!(loudest > 0)) return 0;
    std::vector<float> sorted(peak);
    std::nth_element(sorted.begin(), sorted.begin() + blocks / 2, sorted.end());
    const float floor = sorted[size_t(blocks / 2)];
    const int back = std::max(2, int(std::lround(0.005 * rate / hop)));
    auto before = [&](int b) {
        float value = 0;
        for (int j = std::max(0, b - back); j < b; j++) value = std::max(value, peak[size_t(j)]);
        return value;
    };
    auto onset = [&](int b) {
        // The first sample at half the block's peak: the attack, not the block's start.
        const float half = 0.5f * peak[size_t(b)];
        for (int j = 0; j < hop; j++) if (std::fabs(recorded[b * hop + j]) >= half) return double(b * hop + j);
        return double(b * hop);
    };
    // Pad sounds: within 15 dB of the loudest block, twice as loud as the 5 ms before, 80 ms apart.
    const float soundLevel = std::max(loudest * 0.178f, floor * 8.0f);
    const int refractory = std::max(1, int(std::lround(0.080 * rate / hop)));
    std::vector<int> sounds;
    for (int b = back, lastSound = -refractory; b < blocks; b++) {
        if (peak[size_t(b)] >= soundLevel && peak[size_t(b)] >= 2.0f * before(b) && b - lastSound >= refractory) { sounds.push_back(b); lastSound = b; }
    }
    // Each sound's tap: the sharpest rise in the window before it (and after the previous sound's
    // own attack), above the noise floor, leaving 1 ms before the sound.
    const int windowBlocks = std::max(2, int(std::lround(double(windowMs) * 0.001 * rate / hop)));
    const int gap = std::max(1, int(std::lround(0.001 * rate / hop)));
    const int settle = std::max(1, int(std::lround(0.030 * rate / hop)));
    int written = 0;
    for (size_t s = 0; s < sounds.size() && written < capacity; s++) {
        const int sound = sounds[s];
        int from = std::max(back, sound - windowBlocks);
        if (s > 0) from = std::max(from, sounds[s - 1] + settle);
        const int to = sound - gap;
        int chosen = -1; double sharpest = 0;
        for (int b = from; b < to; b++) {
            const float value = peak[size_t(b)];
            if (value < floor * 4.0f || value >= soundLevel) continue;
            const double rise = double(value) / std::max(1e-12, double(before(b)));
            if (rise > sharpest) { sharpest = rise; chosen = b; }
        }
        if (chosen < 0 || sharpest < 2.0) continue;
        const double decibels = 20.0 * std::log10(sharpest);
        pairs[written++] = {float(onset(chosen) / rate), float(onset(sound) / rate), float(std::clamp((decibels - 6.0) / 12.0, 0.0, 1.0))};
    }
    return written;
}
