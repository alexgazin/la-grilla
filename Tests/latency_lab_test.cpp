// 60 · Latency lab (group L, architect B1 `latency_lab_test`): an acoustic-loop simulation of the
// phone on the table. The kernel's probes (LatencyProbe.hpp) leave the speaker, cross a delay with a
// speaker/mic band-pass, a room and pink noise, and reach a microphone whose clock drifts; the
// matched filter (lg_latency_find) must find each probe's start where the simulation put it.
//   clean (band-pass, any delay 3.1-151 ms, drift, inverted polarity): every hit within ±0.1 ms;
//   noisy or reverberant (pink noise 20/10 dB SNR, RT60 0.3 s room): every hit within ±0.5 ms;
//   16 noisy repeats: the median round trip moves by <= 0.2 ms; no signal: confidence < 0.5;
//   tap pairs (1 ms finger click at -30 dB, the pad 18-40 ms later): median within ±1 ms.
#include "GrillaLatency.h"
#include "LatencyProbe.hpp"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

namespace {

constexpr double Rate = 48000, Pi = 3.14159265358979323846;
constexpr int Probes = 8, Interval = int(0.300 * Rate);
constexpr double Lead = 0.25;          // seconds of recording before the first probe leaves the speaker
int failures = 0;

void check(bool condition, const char *what) {
    if (!condition) { std::printf("FAIL: %s\n", what); failures++; }
}

struct Random {
    uint64_t state;
    explicit Random(uint64_t seed) : state(seed * 2862933555777941757ULL + 3037000493ULL) {}
    double uniform() { state = state * 6364136223846793005ULL + 1442695040888963407ULL; return double(state >> 11) * (1.0 / 9007199254740992.0); }
    double gaussian() { const double a = std::max(1e-12, uniform()), b = uniform(); return std::sqrt(-2 * std::log(a)) * std::cos(2 * Pi * b); }
};

/// Second-order Butterworth sections (RBJ biquads), the speaker's and the microphone's band.
struct Biquad {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    static Biquad make(bool high, double hz) {
        const double w = 2 * Pi * hz / Rate, alpha = std::sin(w) / (2 * std::sqrt(0.5)), c = std::cos(w);
        Biquad q; const double a0 = 1 + alpha;
        if (high) { q.b0 = (1 + c) / 2 / a0; q.b1 = -(1 + c) / a0; q.b2 = (1 + c) / 2 / a0; }
        else { q.b0 = (1 - c) / 2 / a0; q.b1 = (1 - c) / a0; q.b2 = (1 - c) / 2 / a0; }
        q.a1 = -2 * c / a0; q.a2 = (1 - alpha) / a0; return q;
    }
    double run(double x) { const double y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = x; y2 = y1; y1 = y; return y; }
};

struct Loop {
    double delayMs = 12.7;
    bool bandPass = true, room = false, inverted = false;
    double driftPPM = 0, snrDB = 200;  // 200 dB: no noise
    int kind = 0, repeats = Probes, interval = Interval;
    uint64_t seed = 1;
    double gain = 0.3;                 // speaker to microphone across the table
    bool silent = false;               // nothing leaves the speaker (no-signal case)
};

struct Recording { std::vector<float> samples; std::vector<double> truth; };

/// The room: the direct sound, a table reflection 0.4 ms later, a few early reflections and a
/// decaying noise tail with RT60 0.3 s (direct-to-reverberant ratio about 0 dB, a small room).
std::vector<double> roomImpulse(Random &random) {
    const int length = int(0.35 * Rate);
    std::vector<double> h(size_t(length), 0.0);
    h[0] = 1.0;
    h[size_t(0.0004 * Rate)] += 0.45;
    const double early[][2] = {{0.0031, -0.35}, {0.0052, 0.3}, {0.0083, -0.25}, {0.0117, 0.2}};
    for (const auto &reflection : early) h[size_t(reflection[0] * Rate)] += reflection[1];
    const double decay = std::log(1000.0) / 0.3;          // -60 dB in 0.3 s
    double tail = 0;
    std::vector<double> noise(size_t(length), 0.0);
    for (int n = int(0.002 * Rate); n < length; n++) { noise[size_t(n)] = random.gaussian() * std::exp(-decay * n / Rate); tail += noise[size_t(n)] * noise[size_t(n)]; }
    const double scale = std::sqrt(1.0 / tail);          // tail energy equal to the direct sound's
    for (int n = 0; n < length; n++) h[size_t(n)] += noise[size_t(n)] * scale;
    return h;
}

/// Pink noise (Paul Kellet's refined filter on white noise).
std::vector<double> pink(size_t count, Random &random) {
    std::vector<double> out(count);
    double b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0;
    for (size_t n = 0; n < count; n++) {
        const double white = random.gaussian();
        b0 = 0.99886 * b0 + white * 0.0555179; b1 = 0.99332 * b1 + white * 0.0750759; b2 = 0.96900 * b2 + white * 0.1538520;
        b3 = 0.86650 * b3 + white * 0.3104856; b4 = 0.55000 * b4 + white * 0.5329522; b5 = -0.7616 * b5 - white * 0.0168980;
        out[n] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362; b6 = white * 0.115926;
    }
    return out;
}

/// The microphone's samples. Probe i leaves the speaker at Lead + i·interval/Rate seconds (the
/// playback clock); the microphone's clock runs (1 + drift) fast, so it samples true time n/(Rate(1+e)).
/// The probe is evaluated in continuous time, so fractional delays and drift need no resampling.
Recording simulate(const Loop &loop) {
    Random random(loop.seed);
    const double clock = 1.0 + loop.driftPPM * 1e-6;
    const double seconds = Lead + double(loop.repeats - 1) * loop.interval / Rate + 0.6;
    const size_t frames = size_t(seconds * Rate);
    std::vector<double> direct(frames, 0.0);
    Recording recording;
    const double level = std::pow(10.0, -12.0 / 20.0) * loop.gain * (loop.inverted ? -1 : 1);
    const double probeSeconds = grilla::latency::probeSeconds(loop.kind);
    for (int i = 0; i < loop.repeats; i++) {
        const double leaves = Lead + double(i) * loop.interval / Rate, arrives = leaves + loop.delayMs / 1000.0;
        recording.truth.push_back(arrives * Rate * clock);
        if (loop.silent) continue;
        const size_t first = size_t(std::floor(arrives * Rate * clock)), last = size_t(std::ceil((arrives + probeSeconds) * Rate * clock)) + 1;
        for (size_t n = first; n <= last && n < frames; n++) direct[n] += level * grilla::latency::probeValue(loop.kind, double(n) / (Rate * clock) - arrives, Rate);
    }
    std::vector<double> heard(direct);
    if (loop.room) {
        const auto h = roomImpulse(random);
        std::vector<double> wet(frames, 0.0);
        for (size_t n = 0; n < frames; n++) if (direct[n] != 0.0) for (size_t k = 0; k < h.size() && n + k < frames; k++) wet[n + k] += direct[n] * h[k];
        heard.swap(wet);
    }
    if (loop.bandPass) {
        Biquad high1 = Biquad::make(true, 300), high2 = Biquad::make(true, 300), low = Biquad::make(false, 8000);
        for (auto &x : heard) x = low.run(high2.run(high1.run(x)));
    }
    if (loop.snrDB < 150) {
        // SNR over the probes' own frames: the signal's power while it plays against the noise's.
        double signal = 0; size_t counted = 0;
        for (double start : recording.truth) for (size_t n = size_t(start); n < size_t(start + probeSeconds * Rate) && n < frames; n++) { signal += heard[n] * heard[n]; counted++; }
        signal = std::max(1e-12, signal / double(std::max<size_t>(1, counted)));
        if (loop.silent) signal = 1e-4;
        auto noise = pink(frames, random);
        double power = 0; for (double x : noise) power += x * x; power /= double(frames);
        const double scale = std::sqrt(signal / std::pow(10.0, loop.snrDB / 10.0) / power);
        for (size_t n = 0; n < frames; n++) heard[n] += noise[n] * scale;
    }
    recording.samples.resize(frames);
    for (size_t n = 0; n < frames; n++) recording.samples[n] = float(heard[n]);
    return recording;
}

struct Outcome { int found = 0; double worstMs = 0, medianErrorMs = 0, minimumConfidence = 1, maximumConfidence = 0; };

Outcome run(const Loop &loop) {
    const auto recording = simulate(loop);
    std::vector<LGLatencyHit> hits(size_t(loop.repeats));
    const int count = lg_latency_find(recording.samples.data(), int(recording.samples.size()), Rate, loop.kind, loop.repeats, loop.interval, hits.data(), int(hits.size()));
    Outcome outcome;
    std::vector<double> errors;
    for (int i = 0; i < count; i++) {
        outcome.minimumConfidence = std::min(outcome.minimumConfidence, double(hits[size_t(i)].confidence));
        outcome.maximumConfidence = std::max(outcome.maximumConfidence, double(hits[size_t(i)].confidence));
        if (hits[size_t(i)].confidence < 0.5f) continue;
        outcome.found++;
        const double error = (double(hits[size_t(i)].lagFrames) - recording.truth[size_t(i)]) / Rate * 1000.0;
        errors.push_back(error);
        outcome.worstMs = std::max(outcome.worstMs, std::fabs(error));
    }
    if (count == 0) outcome.minimumConfidence = 0;
    if (!errors.empty()) { std::sort(errors.begin(), errors.end()); outcome.medianErrorMs = errors[errors.size() / 2]; }
    return outcome;
}

void expectFound(const Loop &loop, double toleranceMs, const char *name) {
    const Outcome outcome = run(loop);
    std::printf("latency_lab: %-34s delay %6.1f ms  found %d/%d  worst %.4f ms  confidence %.2f-%.2f\n", name, loop.delayMs, outcome.found, loop.repeats, outcome.worstMs, outcome.minimumConfidence, outcome.maximumConfidence);
    check(outcome.found == loop.repeats, name);
    check(outcome.worstMs <= toleranceMs, name);
}

void probeContract() {
    const int length = lg_latency_probe_shape(0, Rate, nullptr, 0);
    check(length == int(std::ceil(0.040 * Rate)), "chirp length is 40 ms");
    std::vector<float> chirp(static_cast<size_t>(length));
    check(lg_latency_probe_shape(0, Rate, chirp.data(), length - 1) == 0, "too small a buffer gets nothing");
    check(lg_latency_probe_shape(0, Rate, chirp.data(), length) == length, "chirp written");
    float peak = 0; for (float x : chirp) peak = std::max(peak, std::fabs(x));
    check(peak > 0.99f && peak <= 1.0f, "chirp peaks at 0 dBFS");
    check(std::fabs(chirp.front()) < 1e-6f && std::fabs(chirp.back()) < 0.01f, "chirp edges fade");
    check(lg_latency_probe_shape(1, Rate, nullptr, 0) == int(std::ceil(0.002 * Rate)), "click length is 2 ms");
    check(lg_latency_probe_shape(7, Rate, nullptr, 0) == 0 && lg_latency_probe_shape(0, 1000, nullptr, 0) == 0, "unknown kind or rate");
    check(lg_latency_probe_shape(0, 44100, nullptr, 0) == int(std::ceil(0.040 * 44100)), "44.1 kHz length");
    // Zero crossings of a 200 Hz -> 8 kHz log sweep over 40 ms: 2·∫f dt = 2·f0·T·(r - 1)/ln r ≈ 169.
    int crossings = 0; for (size_t i = 1; i < chirp.size(); i++) crossings += (chirp[i - 1] < 0) != (chirp[i] < 0);
    check(crossings > 150 && crossings < 190, "chirp sweeps 200 Hz to 8 kHz");
}

void arguments() {
    std::vector<float> silence(size_t(Rate * 3), 0.0f);
    LGLatencyHit hits[8];
    check(lg_latency_find(nullptr, 100, Rate, 0, 8, Interval, hits, 8) == 0, "null recording");
    check(lg_latency_find(silence.data(), int(silence.size()), Rate, 0, 8, Interval, nullptr, 8) == 0, "null hits");
    check(lg_latency_find(silence.data(), int(Rate), Rate, 0, 8, Interval, hits, 8) == 0, "a recording shorter than the row");
    check(lg_latency_find(silence.data(), int(silence.size()), Rate, 3, 8, Interval, hits, 8) == 0, "unknown kind");
    check(lg_latency_find(silence.data(), int(silence.size()), Rate, 0, 8, 0, hits, 8) == 0, "no interval");
    const int count = lg_latency_find(silence.data(), int(silence.size()), Rate, 0, 8, Interval, hits, 8);
    bool quiet = count == 8;
    for (int i = 0; i < count; i++) quiet = quiet && hits[i].confidence < 0.5f && std::isfinite(hits[i].lagFrames);
    check(quiet, "digital silence: eight untrusted hits, no NaN");
    // Capacity smaller than the row: only the first probes.
    Loop loop; const auto recording = simulate(loop);
    LGLatencyHit three[3];
    check(lg_latency_find(recording.samples.data(), int(recording.samples.size()), Rate, 0, 8, Interval, three, 3) == 3, "capacity 3 writes 3");
    check(std::fabs(double(three[2].lagFrames) - recording.truth[2]) / Rate * 1000 <= 0.1, "third hit still right");
}

void noSignal() {
    for (double snr : {20.0, 10.0}) {
        for (uint64_t seed = 1; seed <= 4; seed++) {
            Loop loop; loop.silent = true; loop.snrDB = snr; loop.seed = seed; loop.room = true;
            const Outcome outcome = run(loop);
            check(outcome.maximumConfidence < 0.5, "noise alone stays under confidence 0.5");
            if (seed == 1) std::printf("latency_lab: no signal (pink noise only)          highest confidence %.2f\n", outcome.maximumConfidence);
        }
    }
    // Far below the usable range (-10 to -20 dB SNR in a room), probes go missing but a trusted hit
    // is never a wrong one: the app then says "noisy" instead of saving a wrong number.
    for (double snr : {-10.0, -15.0, -20.0}) {
        Loop loop; loop.snrDB = snr; loop.room = true; loop.seed = 9; loop.delayMs = 23;
        const Outcome outcome = run(loop);
        std::printf("latency_lab: room + %5.1f dB SNR (unusable)          %d/8 trusted, worst %.4f ms\n", snr, outcome.found, outcome.worstMs);
        check(outcome.worstMs <= 0.5, "a trusted hit is right even in heavy noise");
    }
}

void repeatability() {
    // 16 measurements in a noisy room: the median round trip of each, its spread over all 16.
    double lowest = 1e9, highest = -1e9;
    for (uint64_t seed = 1; seed <= 16; seed++) {
        Loop loop; loop.room = true; loop.snrDB = 20; loop.seed = 100 + seed; loop.delayMs = 23.0;
        const Outcome outcome = run(loop);
        check(outcome.found >= 6, "repeat finds at least 6 of 8");
        lowest = std::min(lowest, outcome.medianErrorMs); highest = std::max(highest, outcome.medianErrorMs);
    }
    std::printf("latency_lab: 16 repeats, room + 20 dB pink noise      spread of the medians %.4f ms\n", highest - lowest);
    check(highest - lowest <= 0.2, "spread <= 0.2 ms over 16 repeats");
}

/// The pad test: the microphone hears a 1 ms finger click on the glass (-30 dB against the pad),
/// then the pad's sound 18-40 ms later; 16 taps half a second apart.
void tapPairs() {
    Random random(77);
    const size_t frames = size_t(9.0 * Rate);
    std::vector<double> x(frames, 0.0);
    std::vector<double> truth;
    const double padLevel = 0.5, clickLevel = padLevel * std::pow(10.0, -30.0 / 20.0);
    for (int tap = 0; tap < 16; tap++) {
        const double contact = 0.4 + tap * 0.5 + random.uniform() * 0.05;
        const double latency = 0.018 + random.uniform() * 0.022;
        truth.push_back(latency * 1000);
        const size_t c = size_t(contact * Rate), s = size_t((contact + latency) * Rate);
        for (size_t n = 0; n < size_t(0.001 * Rate); n++) x[c + n] += clickLevel * (random.gaussian() * 0.5) * std::exp(-double(n) / (0.0002 * Rate)) / 0.5;
        for (size_t n = 0; n < size_t(0.25 * Rate) && s + n < frames; n++) {
            const double t = double(n) / Rate;
            x[s + n] += padLevel * std::exp(-t / 0.04) * (std::sin(2 * Pi * 180 * t) * 0.7 + random.gaussian() * 0.3 * std::exp(-t / 0.008));
        }
    }
    auto noise = pink(frames, random);
    for (size_t n = 0; n < frames; n++) x[n] += noise[n] * padLevel * 2e-4;
    std::vector<float> recorded(frames);
    for (size_t n = 0; n < frames; n++) recorded[n] = float(x[n]);
    LGTapPair pairs[32];
    const int count = lg_latency_tap_pairs(recorded.data(), int(frames), Rate, 120, pairs, 32);
    std::vector<double> measured;
    for (int i = 0; i < count; i++) if (pairs[i].confidence >= 0.5f) measured.push_back((double(pairs[i].soundSeconds) - double(pairs[i].contactSeconds)) * 1000);
    auto median = [](std::vector<double> v) { std::sort(v.begin(), v.end()); return v.empty() ? 0.0 : v.size() % 2 ? v[v.size() / 2] : 0.5 * (v[v.size() / 2 - 1] + v[v.size() / 2]); };
    const double error = median(measured) - median(truth);
    std::printf("latency_lab: tap pairs                             %d of 16 trusted, median %.2f ms (true %.2f), error %.3f ms\n", int(measured.size()), median(measured), median(truth), error);
    check(measured.size() >= 14, "at least 14 of 16 taps paired");
    check(std::fabs(error) <= 1.0, "tap median within ±1 ms");
    // Without finger clicks, the pads alone give no trusted pairs.
    std::vector<float> padsOnly(frames, 0.0f);
    for (int tap = 0; tap < 16; tap++) {
        const size_t s = size_t((0.42 + tap * 0.5) * Rate);
        for (size_t n = 0; n < size_t(0.25 * Rate) && s + n < frames; n++) padsOnly[s + n] = float(padLevel * std::exp(-double(n) / Rate / 0.04) * std::sin(2 * Pi * 180 * double(n) / Rate));
    }
    for (size_t n = 0; n < frames; n++) padsOnly[n] += float(noise[n] * padLevel * 2e-4);
    const int alone = lg_latency_tap_pairs(padsOnly.data(), int(frames), Rate, 120, pairs, 32);
    int trusted = 0; for (int i = 0; i < alone; i++) trusted += pairs[i].confidence >= 0.5f;
    check(trusted == 0, "no finger, no trusted pair");
    check(lg_latency_tap_pairs(nullptr, 10, Rate, 120, pairs, 32) == 0 && lg_latency_tap_pairs(recorded.data(), int(frames), Rate, 0, pairs, 32) == 0, "tap arguments");
}

} // namespace

int main() {
    probeContract();
    arguments();
    for (double delay : {3.1, 12.7, 47.3, 151.0}) {
        Loop loop; loop.delayMs = delay; expectFound(loop, 0.1, "clean, speaker/mic band-pass");
    }
    for (double drift : {50.0, -50.0}) {
        Loop loop; loop.delayMs = 47.3; loop.driftPPM = drift; expectFound(loop, 0.1, drift > 0 ? "clean, +50 ppm drift" : "clean, -50 ppm drift");
    }
    { Loop loop; loop.delayMs = 12.7; loop.inverted = true; expectFound(loop, 0.1, "clean, inverted polarity"); }
    { Loop loop; loop.delayMs = 3.1; loop.kind = 1; loop.repeats = 3; loop.interval = int(0.4 * Rate); expectFound(loop, 0.1, "clean click (verify probe)"); }
    for (double delay : {3.1, 12.7, 47.3, 151.0}) {
        Loop loop; loop.delayMs = delay; loop.room = true; expectFound(loop, 0.5, "room RT60 0.3 s");
    }
    for (double snr : {20.0, 10.0}) {
        for (double delay : {12.7, 151.0}) {
            Loop loop; loop.delayMs = delay; loop.snrDB = snr; loop.seed = uint64_t(delay * 10 + snr);
            expectFound(loop, 0.5, snr > 15 ? "pink noise 20 dB SNR" : "pink noise 10 dB SNR");
            loop.room = true; loop.driftPPM = 50; loop.inverted = snr < 15;
            expectFound(loop, 0.5, snr > 15 ? "room + 20 dB + drift" : "room + 10 dB + drift + inverted");
        }
    }
    noSignal();
    repeatability();
    tapPairs();
    if (failures) { std::printf("latency_lab: %d failure(s)\n", failures); return 1; }
    std::printf("latency_lab: all checks passed\n");
    return 0;
}
