// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 61 · Mastering 2.0 (BUILD61_ARCHITECT §A5.2; group M). The stage on the mix bus, its true-peak ceiling (a port
// of the Swift `TruePeakCeiling`, ExportTruePeak.swift), the live meters, and the standalone pieces the
// measurement and the tests use (the ceiling alone, the whole stage offline, a streaming BS.1770-4 / EBU 3342
// loudness analysis).
//
// Signal path (process): a 3-band Linkwitz–Riley 4th-order crossover whose bands sum to an allpass (flat), a
// stereo-linked RMS glue per band against the band's own slow loudness (like the 58 glue), mid/side width per
// band with the low band mono on request, character as a low shelf, a mid bell and a high shelf mixed in
// parallel (so their gains glide without touching filter coefficients), the make-up gain, and the true-peak
// ceiling, which aims 0.4 dB under the promise after the fader. Everything runs per sample, so the output does
// not depend on the block size; settings glide over 20 ms counted in samples. Real time: buffers are made in
// create(), render-thread functions never allocate, lock or do I/O, settings cross threads through a triple
// buffer and atomics.
#include "Master2.hpp"
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstring>
#include <limits>
#include <new>
#include <vector>

namespace grilla::master2 {
namespace {

constexpr double Pi = 3.14159265358979323846;
constexpr double Ln10Over20 = 2.302585092994046 / 20;
// The glue: soft knee, at most this much per band, a floor for the threshold, the slow loudness's rise and fall.
constexpr float GlueKneeDB = 6, GlueMaxDB = 6;
constexpr double GlueFloorDB = -50, GlueRiseSeconds = 0.3, GlueFallSeconds = 3;
// Character filters (fixed, so the gains can glide): a first-order low shelf, a bell and a first-order high shelf.
constexpr double ShelfLowHz = 180, BellHz = 1000, BellQ = 0.8, ShelfHighHz = 5000;
// The ceiling aims this far under the promise (the Swift export stage aims 0.15 dB under). The meter's 4×
// interpolator (16 taps) under-reads the peaks of bright, heavily limited material by up to about 0.3 dB against an
// 8× reference with 64 taps, so the stage keeps 0.4 dB: the promise then holds for an independent meter too, and
// the export guard that follows (TruePeakCeiling, aiming 0.15 under) never moves a sample of a mastered song.
constexpr double CeilingMarginDB = 0.4;
constexpr double GlideSeconds = 0.020, EngageSeconds = 0.020, AuditionSeconds = 0.030;

struct Biquad {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
    inline double process(double x) {
        const double y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
    void reset() { z1 = z2 = 0; }
};

enum class Shape { lowpass, highpass, allpass, bandpass };

// RBJ biquads (bilinear transform prewarped at f): LP4 = LP2², HP4 = HP2², and LP4 + HP4 = the allpass with the
// same f and Q = 1/√2, exactly, which is what makes the three bands sum flat.
Biquad design(Shape shape, double f, double q, double rate) {
    const double w = 2 * Pi * f / rate, c = std::cos(w), alpha = std::sin(w) / (2 * q), a0 = 1 + alpha;
    Biquad b;
    b.a1 = -2 * c / a0;
    b.a2 = (1 - alpha) / a0;
    switch (shape) {
    case Shape::lowpass: b.b0 = (1 - c) / 2 / a0; b.b1 = (1 - c) / a0; b.b2 = b.b0; break;
    case Shape::highpass: b.b0 = (1 + c) / 2 / a0; b.b1 = -(1 + c) / a0; b.b2 = b.b0; break;
    case Shape::allpass: b.b0 = (1 - alpha) / a0; b.b1 = -2 * c / a0; b.b2 = 1; break;
    case Shape::bandpass: b.b0 = alpha / a0; b.b1 = 0; b.b2 = -alpha / a0; break;   // 0 dB at f
    }
    return b;
}

// First-order (bilinear) low and high pass: x + k·LP(x) is a first-order low shelf of gain 1 + k, x + k·HP(x) a
// high shelf; x + k·BP(x) (the 0 dB bandpass) is a bell of peak gain 1 + k.
Biquad firstOrder(bool high, double f, double rate) {
    const double k = std::tan(Pi * f / rate);
    Biquad b;
    b.a1 = (k - 1) / (k + 1);
    if (high) { b.b0 = 1 / (1 + k); b.b1 = -b.b0; }
    else { b.b0 = k / (1 + k); b.b1 = b.b0; }
    return b;
}

// K-weighting exactly as the Swift `LoudnessMeter.kWeighting(rate:)`: the pre-filter shelf and the RLB high pass.
void kWeighting(double rate, Biquad &shelf, Biquad &highPass) {
    double f0 = 1681.974450955533, q = 0.7071752369554196;
    const double gain = 3.999843853973347;
    double k = std::tan(Pi * f0 / rate);
    const double vh = std::pow(10.0, gain / 20), vb = std::pow(vh, 0.4996667741545416);
    double a0 = 1 + k / q + k * k;
    shelf = Biquad{};
    shelf.b0 = (vh + vb * k / q + k * k) / a0; shelf.b1 = 2 * (k * k - vh) / a0; shelf.b2 = (vh - vb * k / q + k * k) / a0;
    shelf.a1 = 2 * (k * k - 1) / a0; shelf.a2 = (1 - k / q + k * k) / a0;
    f0 = 38.13547087602444; q = 0.5003270373238773;
    k = std::tan(Pi * f0 / rate);
    a0 = 1 + k / q + k * k;
    highPass = Biquad{};
    highPass.b0 = 1; highPass.b1 = -2; highPass.b2 = 1;
    highPass.a1 = 2 * (k * k - 1) / a0; highPass.a2 = (1 - k / q + k * k) / a0;
}

// The meter's three in-between phases (¼, ½, ¾ of a sample): a Hann-windowed sinc over 16 neighbours, each phase
// normalised to unity gain at DC — `LoudnessMeter.truePeakPhases`, computed the same way.
struct Phases {
    double taps[48];
    // The largest sum of |taps| over the phases: no interpolated point exceeds this × the window's largest sample.
    double gainBound = 1;
    Phases() {
        for (int phase = 1; phase <= 3; phase++) {
            const double fraction = double(phase) / 4;
            double raw[16], sum = 0;
            for (int tap = 0; tap < 16; tap++) {
                const double x = double(tap - 7) - fraction;
                const double sinc = std::sin(Pi * x) / (Pi * x);
                const double window = 0.5 + 0.5 * std::cos(Pi * x / 8.5);
                raw[tap] = sinc * window;
            }
            for (int tap = 0; tap < 16; tap++) sum += raw[tap];
            double magnitude = 0;
            for (int tap = 0; tap < 16; tap++) { taps[(phase - 1) * 16 + tap] = raw[tap] / sum; magnitude += std::abs(raw[tap] / sum); }
            gainBound = std::max(gainBound, magnitude);
        }
    }
};
const Phases kPhases;

// The value of the meter at `index` of a ring: the sample and the three points after it, 4× oversampled (7
// samples before, 8 from it on; samples before the start count as zero).
template <typename Read>
inline double truePeakAt(int64_t index, Read read) {
    double top = std::abs(double(read(index)));
    for (int phase = 0; phase < 3; phase++) {
        double sum = 0;
        for (int tap = 0; tap < 16; tap++) {
            const int64_t at = index - 7 + tap;
            sum += kPhases.taps[phase * 16 + tap] * double(at < 0 ? 0.f : read(at));
        }
        top = std::max(top, std::abs(sum));
    }
    return top;
}

inline double loudness(double meanSquare) { return meanSquare > 0 ? -0.691 + 10 * std::log10(meanSquare) : -std::numeric_limits<double>::infinity(); }

}   // namespace

// MARK: - The true-peak ceiling (a port of ExportTruePeak.swift's TruePeakCeiling)

// A stereo-linked look-ahead gain whose detector is exactly the meter's. It holds the gain flat across the
// interpolation window of every sample it has to turn down, ramps into it over 2 ms (sr / 500 frames) and back
// out over 80 ms, and aims under the promise for the ramps. While nothing reaches the aim the gain is exactly 1.
// The arithmetic follows the Swift stage operation by operation (doubles for the detector and the gain), so the
// two agree to rounding (TruePeakParityTests).
struct TruePeak {
    static constexpr int Lookahead = 8, Hold = 16;
    int attack = 16, latency = 0;
    double minGain = 1;
    bool engaged = false;

    void prepare(int sampleRate, double aimDB) {
        attack = std::max(16, sampleRate / 500);
        latency = Lookahead + Hold + attack;
        releaseStep = 1 - std::exp(-1 / (0.08 * double(std::max(8000, sampleRate))));
        int size = 64;
        while (size < latency + Hold + 32) size *= 2;
        mask = size - 1;
        left.assign(size_t(size), 0);
        right.assign(size_t(size), 0);
        magnitude.assign(size_t(size), 0);
        allowed.assign(size_t(size), 1);
        setAim(aimDB);
        reset();
    }
    void setAim(double aimDB) { limit = std::pow(10.0, aimDB / 20); }
    void reset() {
        std::fill(left.begin(), left.end(), 0.f);
        std::fill(right.begin(), right.end(), 0.f);
        std::fill(magnitude.begin(), magnitude.end(), 0.f);
        std::fill(allowed.begin(), allowed.end(), 1.0);
        pushed = 0; lastBinding = std::numeric_limits<int64_t>::min() / 2; gain = 1; minGain = 1; engaged = false;
    }
    // One frame in; the frame `latency` earlier out once there is one (false while the look-ahead fills).
    inline bool push(float l, float r, float &outLeft, float &outRight, double *gainOut = nullptr) {
        const int64_t n = pushed;
        left[size_t(n & mask)] = l; right[size_t(n & mask)] = r;
        magnitude[size_t(n & mask)] = std::max(std::abs(l), std::abs(r));
        pushed += 1;
        const int64_t detected = n - Lookahead;
        if (detected >= 0) {
            // While no point of the interpolation window can reach the aim the Swift stage's answer is exactly 1, so
            // the 96 products are skipped (a bound, never an approximation: the result is the same bit for bit).
            float loudest = 0;
            for (int64_t i = std::max<int64_t>(0, detected - 7); i <= detected + 8; i++) loudest = std::max(loudest, magnitude[size_t(i & mask)]);
            double value = 1;
            if (double(loudest) * kPhases.gainBound > limit) {
                const double peak = std::max(truePeakAt(detected, [this](int64_t i) { return left[size_t(i & mask)]; }),
                                             truePeakAt(detected, [this](int64_t i) { return right[size_t(i & mask)]; }));
                value = peak > limit ? limit / peak : 1;
            }
            allowed[size_t(detected & mask)] = value;
            if (value < 1) { lastBinding = detected; engaged = true; }
        }
        const int64_t frame = n - latency;
        if (frame < 0) return false;
        const double g = nextGain(frame);
        if (gainOut) *gainOut = g;
        const float sourceLeft = left[size_t(frame & mask)], sourceRight = right[size_t(frame & mask)];
        if (g == 1) { outLeft = sourceLeft; outRight = sourceRight; }
        else { outLeft = sourceLeft * float(g); outRight = sourceRight * float(g); minGain = std::min(minGain, g); }
        return true;
    }

private:
    std::vector<float> left, right, magnitude;
    std::vector<double> allowed;
    int64_t pushed = 0, lastBinding = 0;
    double gain = 1, limit = 1, releaseStep = 0;
    int64_t mask = 63;

    // The gain of `frame`: at most what every sample within `Hold` allows, ramping down over `attack` before a
    // peak, and rising back no faster than the release.
    inline double nextGain(int64_t frame) {
        if (gain == 1 && lastBinding < frame - Hold) return 1;
        double target = 1;
        for (int offset = -Hold; offset <= Hold; offset++)
            if (frame + offset >= 0) target = std::min(target, allowed[size_t((frame + offset) & mask)]);
        for (int step = 1; step <= attack; step++) {
            const double value = allowed[size_t((frame + Hold + step) & mask)];
            if (!(value < 1)) continue;
            target = std::min(target, value + (1 - value) * double(step) / double(attack + 1));
        }
        gain = std::min(target, gain + (1 - gain) * releaseStep);
        if (gain > 0.999999 && lastBinding < frame - Hold) gain = 1;
        return gain;
    }
};

// MARK: - Small helpers of the stage

namespace {

// A value that glides linearly to its target over a number of samples and lands on it exactly.
struct Ramp {
    float value = 0, target = 0, step = 0;
    int left = 0;
    void jump(float v) { value = target = v; step = 0; left = 0; }
    void to(float v, int frames) {
        if (v == target && (left > 0 || v == value)) return;
        target = v;
        if (frames <= 0 || v == value) { value = v; left = 0; return; }
        step = (v - value) / float(frames); left = frames;
    }
    inline float next() {
        if (left > 0) { if (--left == 0) value = target; else value += step; }
        return value;
    }
};

// The continuous parameters of the chain, gliding together.
enum Param { Offset0, Offset1, Offset2, Ratio0, Ratio1, Ratio2, Width0, Width1, Width2, ShelfLow, Bell, ShelfHigh, Makeup, ParamCount };

struct Glide {
    std::array<double, ParamCount> current{}, target{}, step{};
    int left = 0;
    void jump(const std::array<double, ParamCount> &values) { current = target = values; left = 0; }
    void to(const std::array<double, ParamCount> &values, int frames) {
        if (values == target) return;   // the same setting again (every sync sends it): keep gliding or resting
        target = values;
        if (frames <= 0) { current = values; left = 0; return; }
        for (int i = 0; i < ParamCount; i++) step[size_t(i)] = (target[size_t(i)] - current[size_t(i)]) / frames;
        left = frames;
    }
    // True while gliding (derived values need refreshing).
    inline bool next() {
        if (left <= 0) return false;
        if (--left == 0) current = target;
        else for (int i = 0; i < ParamCount; i++) current[size_t(i)] += step[size_t(i)];
        return true;
    }
};

// A single-producer single-consumer triple buffer: the control thread publishes whole settings, the render
// thread takes the newest at block start; neither waits and nothing tears.
struct Staged { LGMaster2 settings{}; int revision = 0; };
struct Mailbox {
    Staged slots[3]{};
    std::atomic<int> middle{1};
    int write = 0, read = 2;
    static constexpr int Fresh = 4;
    void publish(const Staged &staged) {
        slots[write] = staged;
        write = middle.exchange(write | Fresh, std::memory_order_acq_rel) & 3;
    }
    bool take(Staged &out) {
        if ((middle.load(std::memory_order_acquire) & Fresh) == 0) return false;
        read = middle.exchange(read, std::memory_order_acq_rel) & 3;
        out = slots[read];
        return true;
    }
};

bool finite(float x) { return std::isfinite(x); }

bool valid(const LGMaster2 &s) {
    if (s.enabled == 0) return true;
    if (s.enabled != 1) return false;
    const float plain[] = {s.lowHz, s.highHz, s.lowShelfDB, s.midDB, s.highShelfDB, s.width, s.gainDB, s.ceilingDBTP, s.faderDB};
    for (float x : plain) if (!finite(x)) return false;
    if (s.lowHz < 60 || s.lowHz > 400 || s.highHz < 1500 || s.highHz > 8000) return false;
    for (int b = 0; b < 3; b++) {
        if (!finite(s.thresholdDB[b]) || !finite(s.ratio[b]) || !finite(s.attackMs[b]) || !finite(s.releaseMs[b])) return false;
        if (s.thresholdDB[b] < 0 || s.thresholdDB[b] > 24 || s.ratio[b] < 1 || s.ratio[b] > 4) return false;
        if (s.attackMs[b] < 0.1f || s.attackMs[b] > 200 || s.releaseMs[b] < 10 || s.releaseMs[b] > 3000) return false;
    }
    for (float db : {s.lowShelfDB, s.midDB, s.highShelfDB}) if (db < -8 || db > 8) return false;
    if (s.width < 0 || s.width > 1.5f || (s.bassMono != 0 && s.bassMono != 1)) return false;
    if (s.gainDB < -12 || s.gainDB > 18 || s.ceilingDBTP < -3 || s.ceilingDBTP > -0.1f) return false;
    return s.faderDB >= -61 && s.faderDB <= 6;
}

// What lg_master does with the same value (the kernel's fader after the stage).
float faderGain(float db) { return db > -61 ? std::pow(10.f, std::clamp(db, -60.f, 6.f) / 20) : 0.f; }

}   // namespace

// MARK: - The stage

struct Stage {
    double rate = 48000;
    int glideFrames = 960, engageFrames = 960, auditionFrames = 1440;
    bool instant = false;   // the offline stage: engaged at once, no glide
    // Control side.
    Mailbox mailbox;
    std::atomic<int> controlEnabled{0}, bypassTarget{0}, monoTarget{0};
    std::atomic<float> matchTarget{0};
    // Render side: settings whose song waits for its bar, and what is adopted.
    Staged waiting; bool hasWaiting = false;
    bool enabled = false, running = false;
    float lowHz = 0, highHz = 0;
    int bypassSeen = 0, monoSeen = 0;
    float matchSeen = 0;
    // The crossover per channel: low = LP4(f1)·AP(f2), mid = HP4(f1)·LP4(f2), high = HP4(f1)·HP4(f2).
    struct Channel {
        Biquad lowA, lowB, restA, restB, lowAllpass, midA, midB, highA, highB, shelfLow, bell, shelfHigh;
    };
    std::array<Channel, 2> channels{};
    Glide glide;
    std::array<double, 3> offsetPower{}, attackCoef{}, releaseCoef{}, level{}, slow{};
    std::array<float, 3> reduction{};
    std::array<double, 3> bandGain{1, 1, 1};
    double rise = 0, fall = 0, floorPower = 0;
    uint32_t frameCount = 0;
    TruePeak ceiling;
    // The blend after the fader.
    Ramp engage, bypassWeight, gainA, gainB, monoWeight;
    // Meters of what plays (render side), published every 100 ms.
    Biquad meterShelf[2], meterHigh[2];
    int hop = 4800, bucketFrames = 0;
    double bucketPower = 0, bucketLR = 0, bucketLL = 0, bucketRR = 0, bucketPeak = 0;
    static constexpr int Buckets = 30;
    std::array<double, Buckets> powers{}, peaks{}, lrs{}, lls{}, rrs{};
    int bucketCount = 0, bucketIndex = 0;
    std::array<float, 16> ringLeft{}, ringRight{};
    int64_t meterFrames = 0;
    std::atomic<float> outMomentary{0}, outShort{0}, outPeak{0}, outCorrelation{0};
    std::array<std::atomic<float>, 3> outReduction{};
    std::atomic<int> outValid{0};

    void designCrossover(float low, float high) {
        lowHz = low; highHz = high;
        const double q = 1 / std::sqrt(2.0);
        for (auto &c : channels) {
            c.lowA = design(Shape::lowpass, low, q, rate); c.lowB = c.lowA;
            c.restA = design(Shape::highpass, low, q, rate); c.restB = c.restA;
            c.lowAllpass = design(Shape::allpass, high, q, rate);
            c.midA = design(Shape::lowpass, high, q, rate); c.midB = c.midA;
            c.highA = design(Shape::highpass, high, q, rate); c.highB = c.highA;
        }
    }
    void resetChain() {
        for (auto &c : channels) for (Biquad *b : {&c.lowA, &c.lowB, &c.restA, &c.restB, &c.lowAllpass, &c.midA, &c.midB, &c.highA, &c.highB,
                                                   &c.shelfLow, &c.bell, &c.shelfHigh}) b->reset();
        level.fill(0); slow.fill(0); reduction.fill(0); bandGain.fill(1); frameCount = 0;
        ceiling.reset();
        for (int c = 0; c < 2; c++) { meterShelf[c].reset(); meterHigh[c].reset(); }
        bucketFrames = 0; bucketPower = bucketLR = bucketLL = bucketRR = bucketPeak = 0;
        powers.fill(0); peaks.fill(0); lrs.fill(0); lls.fill(0); rrs.fill(0); bucketCount = 0; bucketIndex = 0;
        ringLeft.fill(0); ringRight.fill(0); meterFrames = 0;
    }
    void refreshDerived() {
        for (int b = 0; b < 3; b++) offsetPower[size_t(b)] = std::pow(10.0, -glide.current[size_t(Offset0 + b)] / 10);
    }
    std::array<double, ParamCount> targets(const LGMaster2 &s) const {
        std::array<double, ParamCount> t{};
        for (int b = 0; b < 3; b++) {
            t[size_t(Offset0 + b)] = s.thresholdDB[b];
            t[size_t(Ratio0 + b)] = s.ratio[b];
            t[size_t(Width0 + b)] = b == 0 && s.bassMono ? 0 : s.width;
        }
        t[ShelfLow] = std::pow(10.0, double(s.lowShelfDB) / 20) - 1;
        t[Bell] = std::pow(10.0, double(s.midDB) / 20) - 1;
        t[ShelfHigh] = std::pow(10.0, double(s.highShelfDB) / 20) - 1;
        t[Makeup] = std::pow(10.0, double(s.gainDB) / 20);
        return t;
    }
    void adopt(const LGMaster2 &s) {
        if (s.enabled == 0) { enabled = false; engage.to(0, instant ? 0 : engageFrames); return; }
        const bool fresh = !running && !enabled;
        if (fresh || s.lowHz != lowHz || s.highHz != highHz) designCrossover(s.lowHz, s.highHz);
        for (int b = 0; b < 3; b++) {
            attackCoef[size_t(b)] = 1 - std::exp(-1 / (rate * double(s.attackMs[b]) / 1000));
            releaseCoef[size_t(b)] = 1 - std::exp(-1 / (rate * double(s.releaseMs[b]) / 1000));
        }
        if (fresh) { resetChain(); glide.jump(targets(s)); }
        else glide.to(targets(s), instant ? 0 : glideFrames);
        refreshDerived();
        ceiling.setAim(double(s.ceilingDBTP) - CeilingMarginDB - double(std::clamp(s.faderDB, -60.f, 6.f)));
        enabled = true;
        if (instant) engage.jump(1); else engage.to(1, engageFrames);
    }
    void publishMeters() {
        const int count = std::min(bucketCount, Buckets);
        auto window = [&](int n, const std::array<double, Buckets> &values, bool mean) {
            double total = 0, top = 0;
            const int used = std::min(n, count);
            for (int i = 0; i < used; i++) {
                const double v = values[size_t((bucketIndex - 1 - i + Buckets) % Buckets)];
                total += v; top = std::max(top, v);
            }
            return used == 0 ? 0.0 : mean ? total / used : top;
        };
        auto lufs = [](double z) { return z > 1e-12 ? float(-0.691 + 10 * std::log10(z)) : -120.f; };
        outMomentary.store(lufs(window(4, powers, true)), std::memory_order_relaxed);
        outShort.store(lufs(window(30, powers, true)), std::memory_order_relaxed);
        const double peak = window(4, peaks, false);
        outPeak.store(peak > 1e-6 ? float(20 * std::log10(peak)) : -120.f, std::memory_order_relaxed);
        const double lr = window(30, lrs, true), ll = window(30, lls, true), rr = window(30, rrs, true);
        outCorrelation.store(ll > 1e-12 && rr > 1e-12 ? float(std::clamp(lr / std::sqrt(ll * rr), -1.0, 1.0)) : ll + rr > 1e-12 ? 0.f : 1.f,
                             std::memory_order_relaxed);
        for (int b = 0; b < 3; b++) outReduction[size_t(b)].store(reduction[size_t(b)], std::memory_order_relaxed);
        outValid.store(1, std::memory_order_release);
    }
    void clearMeters() {
        outValid.store(0, std::memory_order_relaxed);
        outMomentary.store(0, std::memory_order_relaxed); outShort.store(0, std::memory_order_relaxed);
        outPeak.store(0, std::memory_order_relaxed); outCorrelation.store(0, std::memory_order_relaxed);
        for (auto &r : outReduction) r.store(0, std::memory_order_relaxed);
    }
    inline void meter(float l, float r) {
        for (int c = 0; c < 2; c++) {
            const double y = meterHigh[c].process(meterShelf[c].process(double(c ? r : l)));
            bucketPower += y * y;
        }
        bucketLR += double(l) * double(r); bucketLL += double(l) * double(l); bucketRR += double(r) * double(r);
        ringLeft[size_t(meterFrames & 15)] = l; ringRight[size_t(meterFrames & 15)] = r;
        const int64_t index = meterFrames - 8;
        meterFrames++;
        if (index >= 0) {
            const int64_t oldest = meterFrames - 16;
            auto readLeft = [&](int64_t i) { return i < oldest ? 0.f : ringLeft[size_t(i & 15)]; };
            auto readRight = [&](int64_t i) { return i < oldest ? 0.f : ringRight[size_t(i & 15)]; };
            // A display: the points between samples are only worth computing near the loudest of this 100 ms.
            const double here = std::max({std::abs(double(readLeft(index))), std::abs(double(readRight(index))),
                                          std::abs(double(readLeft(index + 1))), std::abs(double(readRight(index + 1)))});
            if (here * kPhases.gainBound > bucketPeak) bucketPeak = std::max(bucketPeak, std::max(truePeakAt(index, readLeft), truePeakAt(index, readRight)));
        }
        if (++bucketFrames < hop) return;
        const size_t at = size_t(bucketIndex);
        powers[at] = bucketPower / hop; peaks[at] = bucketPeak; lrs[at] = bucketLR / hop; lls[at] = bucketLL / hop; rrs[at] = bucketRR / hop;
        bucketIndex = (bucketIndex + 1) % Buckets; bucketCount++;
        bucketFrames = 0; bucketPower = bucketLR = bucketLL = bucketRR = bucketPeak = 0;
        publishMeters();
    }
};

Stage *create(double sampleRate) {
    if (!(sampleRate >= 8000 && sampleRate <= 384000)) return nullptr;
    auto *stage = new (std::nothrow) Stage;
    if (!stage) return nullptr;
    try {
        stage->rate = sampleRate;
        stage->glideFrames = std::max(1, int(std::lround(sampleRate * GlideSeconds)));
        stage->engageFrames = std::max(1, int(std::lround(sampleRate * EngageSeconds)));
        stage->auditionFrames = std::max(1, int(std::lround(sampleRate * AuditionSeconds)));
        stage->rise = 1 - std::exp(-1 / (sampleRate * GlueRiseSeconds));
        stage->fall = 1 - std::exp(-1 / (sampleRate * GlueFallSeconds));
        stage->floorPower = std::pow(10.0, GlueFloorDB / 10);
        stage->hop = std::max(1, int(0.1 * sampleRate));
        stage->ceiling.prepare(int(std::lround(sampleRate)), -1.0 - CeilingMarginDB);
        for (auto &c : stage->channels) {
            c.shelfLow = firstOrder(false, ShelfLowHz, sampleRate);
            c.bell = design(Shape::bandpass, BellHz, BellQ, sampleRate);
            c.shelfHigh = firstOrder(true, std::min(ShelfHighHz, sampleRate * 0.4), sampleRate);
        }
        for (int c = 0; c < 2; c++) kWeighting(sampleRate, stage->meterShelf[c], stage->meterHigh[c]);
        stage->gainA.jump(1); stage->gainB.jump(1);
    } catch (...) { delete stage; return nullptr; }
    return stage;
}

void destroy(Stage *stage) { delete stage; }

int set(Stage *stage, const LGMaster2 *settings, int revision) {
    if (!settings || revision < 0) return 0;
    if (!stage) return settings->enabled == 0 ? 1 : 0;
    if (!valid(*settings)) return 0;
    stage->mailbox.publish({*settings, revision});
    stage->controlEnabled.store(settings->enabled, std::memory_order_relaxed);
    return 1;
}

int bypass(Stage *stage, int bypassed, float matchGainDB) {
    if (!stage || (bypassed != 0 && bypassed != 1) || !std::isfinite(matchGainDB) || std::abs(matchGainDB) > 60) return 0;
    stage->matchTarget.store(matchGainDB, std::memory_order_relaxed);
    stage->bypassTarget.store(bypassed, std::memory_order_relaxed);
    return 1;
}

int mono(Stage *stage, int on) {
    if (!stage || (on != 0 && on != 1)) return 0;
    stage->monoTarget.store(on, std::memory_order_relaxed);
    return 1;
}

int latency(const Stage *stage) { return stage && stage->controlEnabled.load(std::memory_order_relaxed) ? stage->ceiling.latency : 0; }

int meter(const Stage *stage, LGMaster2Meter *out) {
    if (!out) return 0;
    *out = LGMaster2Meter{};
    if (!stage || stage->outValid.load(std::memory_order_acquire) == 0) return 1;
    out->momentaryLUFS = stage->outMomentary.load(std::memory_order_relaxed);
    out->shortTermLUFS = stage->outShort.load(std::memory_order_relaxed);
    out->truePeakDBTP = stage->outPeak.load(std::memory_order_relaxed);
    out->correlation = stage->outCorrelation.load(std::memory_order_relaxed);
    for (int b = 0; b < 3; b++) out->reductionDB[b] = stage->outReduction[size_t(b)].load(std::memory_order_relaxed);
    return 1;
}

bool blockStart(Stage *stage, int applied) {
    if (stage->mailbox.take(stage->waiting)) stage->hasWaiting = true;
    if (stage->hasWaiting && (stage->waiting.revision == 0 || applied >= stage->waiting.revision)) { stage->hasWaiting = false; stage->adopt(stage->waiting.settings); }
    const int bypassed = stage->bypassTarget.load(std::memory_order_relaxed), monoOn = stage->monoTarget.load(std::memory_order_relaxed);
    const float match = stage->matchTarget.load(std::memory_order_relaxed);
    if (bypassed != stage->bypassSeen) { stage->bypassSeen = bypassed; stage->bypassWeight.to(bypassed ? 1.f : 0.f, stage->auditionFrames); }
    if (match != stage->matchSeen) {
        stage->matchSeen = match;
        // Attenuate only: the louder side comes down to the quieter one's loudness.
        stage->gainB.to(match > 0 ? float(std::pow(10.0, -double(match) / 20)) : 1.f, stage->auditionFrames);
        stage->gainA.to(match < 0 ? float(std::pow(10.0, double(match) / 20)) : 1.f, stage->auditionFrames);
    }
    if (monoOn != stage->monoSeen) { stage->monoSeen = monoOn; stage->monoWeight.to(monoOn ? 1.f : 0.f, stage->auditionFrames); }
    if (!stage->enabled && stage->engage.value <= 0 && stage->engage.left == 0) {
        if (stage->running) { stage->running = false; stage->clearMeters(); }
        return false;
    }
    stage->running = true;
    return true;
}

void process(Stage *stage, float &left, float &right) {
    Stage &s = *stage;
    if (s.glide.next()) s.refreshDerived();
    const auto &p = s.glide.current;
    double bands[3][2];
    for (int c = 0; c < 2; c++) {
        auto &ch = s.channels[size_t(c)];
        const double x = c ? right : left;
        const double low = ch.lowAllpass.process(ch.lowB.process(ch.lowA.process(x)));
        const double rest = ch.restB.process(ch.restA.process(x));
        bands[0][c] = low;
        bands[1][c] = ch.midB.process(ch.midA.process(rest));
        bands[2][c] = ch.highB.process(ch.highA.process(rest));
    }
    double sumLeft = 0, sumRight = 0;
    // The gain curve is evaluated every 4 frames (counted from the stage's start, so the block size never matters);
    // the detectors run every frame and move far slower than that.
    const bool curve = (s.frameCount++ & 3) == 0;
    for (int b = 0; b < 3; b++) {
        double l = bands[b][0], r = bands[b][1];
        const double power = 0.5 * (l * l + r * r);
        double &lv = s.level[size_t(b)], &sl = s.slow[size_t(b)];
        lv += (power > lv ? s.attackCoef[size_t(b)] : s.releaseCoef[size_t(b)]) * (power - lv);
        sl += (power > sl ? s.rise : s.fall) * (power - sl);
        if (curve) {
            const double ratio = p[size_t(Ratio0 + b)];
            float reduction = 0;
            if (ratio > 1.0001) {
                // The threshold sits `offset` dB under the band's slow loudness (never under the floor).
                const double threshold = std::max(s.floorPower, sl * s.offsetPower[size_t(b)]);
                const float over = 10 * std::log10(float((lv + 1e-30) / threshold));
                const float knee = GlueKneeDB / 2;
                const float above = over <= -knee ? 0.f : over >= knee ? over : (over + knee) * (over + knee) / (2 * GlueKneeDB);
                reduction = std::min(GlueMaxDB, above * float(1 - 1 / ratio));
            }
            s.reduction[size_t(b)] = reduction;
            s.bandGain[size_t(b)] = reduction > 0 ? std::exp(-double(reduction) * Ln10Over20) : 1.0;
        }
        if (s.bandGain[size_t(b)] != 1) { l *= s.bandGain[size_t(b)]; r *= s.bandGain[size_t(b)]; }
        const double width = p[size_t(Width0 + b)];
        const double mid = 0.5 * (l + r), side = 0.5 * (l - r) * width;
        sumLeft += mid + side; sumRight += mid - side;
    }
    double out[2] = {sumLeft, sumRight};
    for (int c = 0; c < 2; c++) {
        auto &ch = s.channels[size_t(c)];
        const double x = out[c];
        out[c] = (x + p[ShelfLow] * ch.shelfLow.process(x) + p[Bell] * ch.bell.process(x) + p[ShelfHigh] * ch.shelfHigh.process(x)) * p[Makeup];
    }
    float outLeft = 0, outRight = 0;
    if (!s.ceiling.push(float(out[0]), float(out[1]), outLeft, outRight)) { outLeft = 0; outRight = 0; }
    left = outLeft; right = outRight;
}

void blend(Stage *stage, float &left, float &right, float classicLeft, float classicRight) {
    Stage &s = *stage;
    const float e = s.engage.next(), b = s.bypassWeight.next(), ga = s.gainA.next(), gb = s.gainB.next(), m = s.monoWeight.next();
    const float w = e * (1 - b);
    float l = left, r = right;
    if (!(w == 1 && gb == 1)) {
        l = classicLeft * ga * (1 - w) + left * gb * w;
        r = classicRight * ga * (1 - w) + right * gb * w;
    }
    if (m > 0) { const float mid = 0.5f * (l + r); l += (mid - l) * m; r += (mid - r) * m; }
    s.meter(l, r);
    left = l; right = r;
}

}   // namespace grilla::master2

using grilla::master2::Stage;

// MARK: - C API: the true-peak ceiling alone

struct LGTruePeak { grilla::master2::TruePeak stage; };

LGTruePeak *lg_true_peak_create(int32_t sampleRate, double aimDBTP) {
    if (sampleRate < 8000 || sampleRate > 384000 || !std::isfinite(aimDBTP) || aimDBTP > 6 || aimDBTP < -60) return nullptr;
    auto *t = new (std::nothrow) LGTruePeak;
    if (!t) return nullptr;
    try { t->stage.prepare(sampleRate, aimDBTP); } catch (...) { delete t; return nullptr; }
    return t;
}
int32_t lg_true_peak_latency(const LGTruePeak *t) { return t ? t->stage.latency : 0; }
int32_t lg_true_peak_process(LGTruePeak *t, float *left, float *right, int32_t frames, double *gains) {
    if (!t || !left || !right || frames < 0) return 0;
    int32_t written = 0;
    for (int32_t i = 0; i < frames; i++) {
        float l = 0, r = 0;
        double g = 1;
        if (t->stage.push(left[i], right[i], l, r, &g)) {
            left[written] = l; right[written] = r;
            if (gains) gains[written] = g;
            written++;
        }
    }
    return written;
}
double lg_true_peak_max_reduction(const LGTruePeak *t) { return t && t->stage.minGain < 1 ? -20 * std::log10(t->stage.minGain) : 0; }
void lg_true_peak_destroy(LGTruePeak *t) { delete t; }

// MARK: - C API: the whole stage offline

struct LGMaster2Offline { Stage *stage = nullptr; float fader = 1; };

LGMaster2Offline *lg_master2_offline_create(double sampleRate, const LGMaster2 *settings) {
    if (!settings || settings->enabled != 1 || !grilla::master2::valid(*settings)) return nullptr;
    auto *o = new (std::nothrow) LGMaster2Offline;
    if (!o) return nullptr;
    o->stage = grilla::master2::create(sampleRate);
    if (!o->stage) { delete o; return nullptr; }
    o->stage->instant = true;
    o->fader = grilla::master2::faderGain(settings->faderDB);
    grilla::master2::set(o->stage, settings);
    grilla::master2::blockStart(o->stage, 0);
    return o;
}
int32_t lg_master2_offline_latency(const LGMaster2Offline *o) { return o ? o->stage->ceiling.latency : 0; }
void lg_master2_offline_process(LGMaster2Offline *o, float *left, float *right, int32_t frames) {
    if (!o || !left || !right || frames <= 0) return;
    for (int32_t i = 0; i < frames; i++) {
        float l = left[i], r = right[i];
        grilla::master2::process(o->stage, l, r);
        left[i] = l * o->fader; right[i] = r * o->fader;
    }
}
double lg_master2_offline_max_reduction(const LGMaster2Offline *o) {
    return o && o->stage->ceiling.minGain < 1 ? -20 * std::log10(o->stage->ceiling.minGain) : 0;
}
void lg_master2_offline_destroy(LGMaster2Offline *o) {
    if (!o) return;
    grilla::master2::destroy(o->stage);
    delete o;
}

// MARK: - C API: streaming loudness analysis

struct LGLoudness {
    double rate = 48000;
    int hop = 4800, bucketFrames = 0;
    grilla::master2::Biquad shelf[2], high[2];
    double bucket = 0, total = 0, samplePeak = 0, truePeak = 0, lr = 0, ll = 0, rr = 0;
    std::vector<float> blocks;
    std::array<float, 16> ringLeft{}, ringRight{};
    int64_t frames = 0;

    // The true peak of the frame 8 behind the newest (`limit` = frames known; later ones count as zero).
    double peakAt(int64_t index, int64_t limit) const {
        const int64_t oldest = frames - 16;
        auto readLeft = [&](int64_t i) { return i < oldest || i >= limit ? 0.f : ringLeft[size_t(i & 15)]; };
        auto readRight = [&](int64_t i) { return i < oldest || i >= limit ? 0.f : ringRight[size_t(i & 15)]; };
        return std::max(grilla::master2::truePeakAt(index, readLeft), grilla::master2::truePeakAt(index, readRight));
    }
};

LGLoudness *lg_loudness_create(double sampleRate) {
    if (!(sampleRate >= 8000 && sampleRate <= 384000)) return nullptr;
    auto *m = new (std::nothrow) LGLoudness;
    if (!m) return nullptr;
    m->rate = sampleRate;
    m->hop = std::max(1, int(0.1 * sampleRate));
    for (int c = 0; c < 2; c++) grilla::master2::kWeighting(sampleRate, m->shelf[c], m->high[c]);
    return m;
}

int lg_loudness_push(LGLoudness *m, const float *left, const float *right, int32_t frames) {
    if (!m || !left || !right || frames < 0) return 0;
    try {
        for (int32_t i = 0; i < frames; i++) {
            const float l = left[i], r = right[i];
            double squares = 0;
            for (int c = 0; c < 2; c++) {
                const double x = c ? r : l;
                m->samplePeak = std::max(m->samplePeak, std::abs(x));
                const double y = m->high[c].process(m->shelf[c].process(x));
                squares += y * y;
            }
            m->bucket += squares; m->total += squares;
            m->lr += double(l) * double(r); m->ll += double(l) * double(l); m->rr += double(r) * double(r);
            m->ringLeft[size_t(m->frames & 15)] = l; m->ringRight[size_t(m->frames & 15)] = r;
            m->frames++;
            const int64_t index = m->frames - 1 - 8;
            if (index >= 0) m->truePeak = std::max(m->truePeak, m->peakAt(index, m->frames));
            if (++m->bucketFrames == m->hop) { m->blocks.push_back(float(m->bucket / m->hop)); m->bucket = 0; m->bucketFrames = 0; }
        }
    } catch (...) { return 0; }
    return 1;
}

int lg_loudness_result(const LGLoudness *m, LGLoudnessResult *result) {
    if (!m || !result) return 0;
    using grilla::master2::loudness;
    const double minus = -std::numeric_limits<double>::infinity();
    LGLoudnessResult out{};
    out.frames = m->frames;
    // The last 8 frames' peaks, with silence after the end (as the meter pads).
    double peak = m->truePeak;
    for (int64_t index = std::max<int64_t>(0, m->frames - 8); index < m->frames; index++) peak = std::max(peak, m->peakAt(index, m->frames));
    out.truePeakDBTP = peak > 0 ? 20 * std::log10(peak) : -200;
    out.samplePeakDBFS = m->samplePeak > 0 ? 20 * std::log10(m->samplePeak) : -200;
    out.correlation = m->ll > 1e-18 && m->rr > 1e-18 ? std::clamp(m->lr / std::sqrt(m->ll * m->rr), -1.0, 1.0) : (m->ll + m->rr > 1e-18 ? 0 : 1);
    const auto &b = m->blocks;
    const size_t count = b.size();
    out.integratedLUFS = minus; out.loudnessRange = 0; out.maxShortTermLUFS = minus; out.maxMomentaryLUFS = minus;
    if (m->frames == 0) { *result = out; return 1; }
    if (count < 4) {
        // Shorter than one gating block: one ungated mean square.
        out.integratedLUFS = loudness(m->total / double(m->frames));
        out.maxMomentaryLUFS = out.integratedLUFS;
        *result = out;
        return 1;
    }
    std::vector<double> momentary(count - 3);
    for (size_t j = 0; j + 3 < count; j++) momentary[j] = (double(b[j]) + double(b[j + 1]) + double(b[j + 2]) + double(b[j + 3])) / 4;
    double absolute = 0; size_t absoluteCount = 0, gatedCount = 0;
    for (double z : momentary) {
        out.maxMomentaryLUFS = std::max(out.maxMomentaryLUFS, loudness(z));
        if (loudness(z) > -70) { absolute += z; absoluteCount++; }
    }
    if (absoluteCount > 0) {
        const double relativeGate = loudness(absolute / double(absoluteCount)) - 10;
        double gated = 0;
        for (double z : momentary) if (loudness(z) > -70 && loudness(z) > relativeGate) { gated += z; gatedCount++; }
        out.integratedLUFS = loudness(gated / double(gatedCount));
    }
    // EBU 3342: 3 s short-term values every 100 ms.
    if (count >= 30) {
        std::vector<double> shortTerm;
        shortTerm.reserve(count - 29);
        double running = 0;
        for (size_t i = 0; i < count; i++) {
            running += double(b[i]);
            if (i >= 30) running -= double(b[i - 30]);
            if (i >= 29) shortTerm.push_back(running / 30);
        }
        double sum = 0; size_t n = 0;
        std::vector<double> values;
        for (double z : shortTerm) {
            const double l = loudness(z);
            out.maxShortTermLUFS = std::max(out.maxShortTermLUFS, l);
            if (l > -70) { sum += z; n++; values.push_back(l); }
        }
        if (n > 0) {
            const double gate = loudness(sum / double(n)) - 20;
            values.erase(std::remove_if(values.begin(), values.end(), [gate](double l) { return !(l > gate); }), values.end());
            if (!values.empty()) {
                std::sort(values.begin(), values.end());
                const auto at = [&](double p) { return values[size_t(std::lround(double(values.size() - 1) * p))]; };
                out.loudnessRange = at(0.95) - at(0.10);
            }
        }
    }
    *result = out;
    return 1;
}

int64_t lg_loudness_blocks(const LGLoudness *m, float *power, int64_t capacity) {
    if (!m) return 0;
    const int64_t count = int64_t(m->blocks.size());
    if (power && capacity > 0) std::memcpy(power, m->blocks.data(), size_t(std::min(count, capacity)) * sizeof(float));
    return count;
}

void lg_loudness_destroy(LGLoudness *m) { delete m; }
