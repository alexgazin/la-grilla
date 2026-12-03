// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 60 · Offline pitch analysis for resynthesis (GrillaTune.h, group T): analysis marks for TD-PSOLA
// (lg_pitch_marks, lgpsola::findMarks) and the LPC formant proxy (lg_formants). No third-party code:
// this file links with every kernel test; the engines that use WORLD and Signalsmith Stretch are in
// TuneRender.cpp. Worker thread only; allocation is fine here; deterministic.
#include "GrillaTune.h"
#include "PSOLA.hpp"
#include "VoiceDSP.hpp"

#include <algorithm>
#include <cmath>
#include <complex>
#include <vector>

namespace lgpsola {

namespace {
bool voicedFrame(const float *hz, const float *voiced, int f0Frames, int k) {
    return k >= 0 && k < f0Frames && std::isfinite(hz[k]) && hz[k] > 0 && (!voiced || voiced[k] >= 0.5f);
}
}  // namespace

double hzAt(const float *hz, const float *voiced, int f0Frames, double position, double rate) {
    if (!hz || f0Frames <= 0 || !(rate > 0)) return 0;
    const double f = position / (rate * 0.01);
    const int k0 = int(std::floor(f));
    const double w = f - k0;
    const bool v0 = voicedFrame(hz, voiced, f0Frames, k0), v1 = voicedFrame(hz, voiced, f0Frames, k0 + 1);
    if (v0 && v1) return double(hz[k0]) * (1 - w) + double(hz[k0 + 1]) * w;
    if (v0) return hz[k0];
    if (v1) return hz[k0 + 1];
    // Inside a bridged gap: the nearest voiced frame within three frames.
    for (int d = 1; d <= 3; ++d) {
        if (voicedFrame(hz, voiced, f0Frames, k0 - d)) return hz[k0 - d];
        if (voicedFrame(hz, voiced, f0Frames, k0 + 1 + d)) return hz[k0 + 1 + d];
    }
    return 0;
}

void findMarks(const float *x, int64_t frames, int channels, double rate, const float *hz, const float *voiced, int f0Frames,
               std::vector<Mark> &marks, std::vector<MarkRun> *runs) {
    marks.clear();
    if (runs) runs->clear();
    if (!x || frames <= 0 || channels < 1 || !(rate > 0) || !hz || f0Frames <= 0) return;
    const double hop = rate * 0.01;
    std::vector<float> seg;
    int k = 0;
    while (k < f0Frames) {
        if (!voicedFrame(hz, voiced, f0Frames, k)) { ++k; continue; }
        int k1 = k;
        for (int j = k + 1; j < f0Frames; ++j) {
            if (voicedFrame(hz, voiced, f0Frames, j)) k1 = j;
            else if (j - k1 > 2) break;
        }
        const int64_t a = std::max<int64_t>(0, int64_t(std::llround((k - 0.5) * hop)));
        const int64_t b = std::min<int64_t>(frames, int64_t(std::llround((k1 + 0.5) * hop)));
        k = k1 + 1;
        if (b - a < 8) continue;
        double lowest = 1e9;
        for (int j = int(std::floor(double(a) / hop)); j <= k1; ++j) if (voicedFrame(hz, voiced, f0Frames, j)) lowest = std::min(lowest, double(hz[j]));
        const int64_t margin = int64_t(std::ceil(2.0 * rate / std::max(30.0, lowest)));
        const int64_t s0 = std::max<int64_t>(0, a - margin), s1 = std::min<int64_t>(frames, b + margin);
        seg.assign(size_t(s1 - s0), 0.0f);
        for (int64_t i = s0; i < s1; ++i) {
            float sum = 0;
            for (int c = 0; c < channels; ++c) {
                float v = x[i * channels + c];
                sum += std::isfinite(v) ? v : 0.0f;
            }
            seg[size_t(i - s0)] = sum / float(channels);
        }
        // Zero-phase low-pass at 1.5 f0 (coefficients follow the f0 track every 10 ms).
        Biquad lp;
        auto design = [&](int64_t i) {
            double f = hzAt(hz, voiced, f0Frames, double(std::min(std::max(i, a), b - 1)), rate);
            lp.lowpass(std::min(1.5 * (f > 0 ? f : lowest), 0.4 * rate), 0.7071, rate);
        };
        design(s0);
        lp.clear();
        lp.prime(seg[0]);
        for (int64_t i = s0; i < s1; ++i) {
            if ((i - s0) % int64_t(hop) == 0) design(i);
            seg[size_t(i - s0)] = lp.run(seg[size_t(i - s0)]);
        }
        design(s1 - 1);
        lp.clear();
        lp.prime(seg.back());
        for (int64_t i = s1 - 1; i >= s0; --i) {
            if ((s1 - 1 - i) % int64_t(hop) == 0) design(i);
            seg[size_t(i - s0)] = lp.run(seg[size_t(i - s0)]);
        }
        auto value = [&](int64_t i) { return seg[size_t(i - s0)]; };
        auto periodAt = [&](int64_t i) {
            const double f = hzAt(hz, voiced, f0Frames, double(i), rate);
            return rate / std::max(30.0, f > 0 ? f : lowest);
        };
        // Anchor on the highest peak of one period at the middle of the run (its steadiest part),
        // then march to both ends.
        const int64_t middle = (a + b) / 2;
        double p = periodAt(middle);
        int64_t anchor = std::max(a, middle - int64_t(p / 2));
        for (int64_t i = anchor; i < std::min<int64_t>(b, middle + int64_t(p / 2) + 1); ++i) if (value(i) > value(anchor)) anchor = i;
        auto step = [&](int64_t from, int direction, int64_t &pick) {
            const double period = periodAt(from);
            const double predicted = double(from) + direction * period;
            const int64_t lo = int64_t(std::ceil(predicted - 0.25 * period)), hi = int64_t(std::floor(predicted + 0.25 * period));
            if (lo < a || hi >= b || (direction > 0 ? lo <= from : hi >= from)) return false;
            float score = -1e30f;
            for (int64_t i = lo; i <= hi; ++i) {
                const double z = (double(i) - predicted) / (0.25 * period);
                const float s = value(i) * float(1.0 - 0.3 * z * z);
                if (s > score) { score = s; pick = i; }
            }
            return true;
        };
        std::vector<int64_t> before;
        for (int64_t at = anchor, pick = 0; step(at, -1, pick); at = pick) before.push_back(pick);
        const size_t firstIndex = marks.size();
        for (size_t i = before.size(); i-- > 0;) marks.push_back(Mark{before[i], float(periodAt(before[i]))});
        marks.push_back(Mark{anchor, float(periodAt(anchor))});
        for (int64_t at = anchor, pick = 0; step(at, 1, pick); at = pick) marks.push_back(Mark{pick, float(periodAt(pick))});
        if (runs) runs->push_back(MarkRun{int64_t(firstIndex), int64_t(marks.size()) - 1});
    }
}

}  // namespace lgpsola

int lg_pitch_marks(const float *x, int frames, double rate, const float *sourceHz, int f0Frames, int32_t *marks, int capacity) {
    if (!x || frames <= 0 || !(rate >= 8000 && rate <= 192000) || !sourceHz || f0Frames <= 0) return 0;
    std::vector<lgpsola::Mark> found;
    lgpsola::findMarks(x, frames, 1, rate, sourceHz, nullptr, f0Frames, found);
    if (!marks) return int(found.size());
    const int n = std::min<int>(capacity, int(found.size()));
    for (int i = 0; i < n; ++i) marks[i] = int32_t(found[size_t(i)].position);
    return n;
}

// --- Formant proxy: LPC order 18 at 16 kHz ---------------------------------------------------------
namespace {

constexpr int kLpcOrder = 18;
constexpr int kLpcRate = 16000;

// Roots of z^n + c[0] z^(n-1) + ... + c[n-1] by Durand-Kerner, then Newton polishing.
void polynomialRoots(const double *c, int n, std::complex<double> *roots) {
    using cd = std::complex<double>;
    auto eval = [&](cd z) {
        cd v = 1.0;
        for (int i = 0; i < n; ++i) v = v * z + c[i];
        return v;
    };
    for (int i = 0; i < n; ++i) roots[i] = std::polar(0.9, 2.0 * lgpsola::kPi * (i + 0.25) / n + 0.3);
    for (int iteration = 0; iteration < 500; ++iteration) {
        double change = 0;
        for (int i = 0; i < n; ++i) {
            cd den = 1.0;
            for (int j = 0; j < n; ++j) if (j != i) den *= roots[i] - roots[j];
            if (std::abs(den) < 1e-300) den = 1e-300;
            cd step = eval(roots[i]) / den;
            roots[i] -= step;
            change = std::max(change, std::abs(step));
        }
        if (change < 1e-12) break;
    }
}

}  // namespace

int lg_formants(const float *x, int frames, double rate, float *f1f2, int capacity) {
    if (!x || frames <= 0 || !(rate >= 8000 && rate <= 192000)) return 0;
    // Resample to 16 kHz with the voice analyzer's linear-phase resampler (delay compensated).
    lgvoice::Resampler resampler;
    if (!resampler.init(int(std::lround(rate)), kLpcRate, 24)) return 0;
    const int64_t total = int64_t(std::ceil(double(frames) * kLpcRate / rate));
    std::vector<float> y;
    y.reserve(size_t(total) + 64);
    auto sink = [&](float v) { if (int64_t(y.size()) < total) y.push_back(v); };
    for (int i = 0; i < frames; ++i) resampler.push(lgvoice::safeSample(x[i]), sink);
    for (int i = 0; int64_t(y.size()) < total && i < 4 * resampler.half + 64; ++i) resampler.push(0.0f, sink);
    while (int64_t(y.size()) < total) y.push_back(0.0f);
    const int count = int((total - 1) / 160 + 1);
    if (!f1f2) return count;
    const int n = std::min(count, capacity);
    const int half = 240;  // 30 ms Hamming window
    std::vector<double> w(size_t(2 * half)), seg(size_t(2 * half));
    for (int i = 0; i < 2 * half; ++i) w[size_t(i)] = 0.54 - 0.46 * std::cos(2.0 * lgpsola::kPi * i / (2 * half - 1));
    double lag[kLpcOrder + 1];
    for (int k = 0; k <= kLpcOrder; ++k) {
        double g = 2.0 * lgpsola::kPi * 100.0 * k / kLpcRate;  // 100 Hz Gaussian lag window: smooths the harmonics
        lag[k] = std::exp(-0.5 * g * g);
    }
    for (int f = 0; f < n; ++f) {
        f1f2[2 * f] = f1f2[2 * f + 1] = 0;
        const int64_t centre = int64_t(f) * 160;
        double energy = 0;
        double prev = 0;
        for (int i = 0; i < 2 * half; ++i) {
            int64_t j = centre - half + i;
            double v = (j >= 0 && j < total) ? y[size_t(j)] : 0.0;
            double pre = v - 0.97 * prev;  // pre-emphasis
            prev = v;
            energy += v * v;
            seg[size_t(i)] = pre * w[size_t(i)];
        }
        if (energy / (2 * half) < 1e-6) continue;  // below about -60 dBFS
        double r[kLpcOrder + 1];
        for (int k = 0; k <= kLpcOrder; ++k) {
            double s = 0;
            for (int i = k; i < 2 * half; ++i) s += seg[size_t(i)] * seg[size_t(i - k)];
            r[k] = s * lag[k];
        }
        r[0] *= 1.0001;
        if (r[0] <= 0) continue;
        // Levinson-Durbin.
        double a[kLpcOrder + 1] = {1.0}, tmp[kLpcOrder + 1];
        double err = r[0];
        bool ok = true;
        for (int i = 1; i <= kLpcOrder; ++i) {
            double acc = r[i];
            for (int j = 1; j < i; ++j) acc += a[j] * r[i - j];
            double kk = -acc / err;
            for (int j = 0; j <= i; ++j) tmp[j] = a[j];
            for (int j = 1; j < i; ++j) a[j] = tmp[j] + kk * tmp[i - j];
            a[i] = kk;
            err *= 1.0 - kk * kk;
            if (!(err > 0)) { ok = false; break; }
        }
        if (!ok) continue;
        std::complex<double> roots[kLpcOrder];
        polynomialRoots(a + 1, kLpcOrder, roots);
        double found[kLpcOrder];
        int m = 0;
        for (int i = 0; i < kLpcOrder; ++i) {
            if (roots[i].imag() <= 0) continue;
            double freq = std::arg(roots[i]) * kLpcRate / (2.0 * lgpsola::kPi);
            double bandwidth = -std::log(std::max(1e-12, std::abs(roots[i]))) * kLpcRate / lgpsola::kPi;
            // Poles under 150 Hz (the glottal source) or wider than 400 Hz are not formants.
            if (freq > 150.0 && freq < 5000.0 && bandwidth < 400.0) found[m++] = freq;
        }
        std::sort(found, found + m);
        if (m >= 2) { f1f2[2 * f] = float(found[0]); f1f2[2 * f + 1] = float(found[1]); }
    }
    return n;
}
