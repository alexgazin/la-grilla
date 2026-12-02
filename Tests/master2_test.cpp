// 61 · Mastering 2.0 (BUILD61_ARCHITECT §A5.2, §B1; group M). The contract of step 0 stays (a disabled setting
// is accepted and renders bit-identically; the master's look-ahead equals the limiter's while mastering is off;
// the meters read zeros without an engaged stage), and the stage proves:
// - the three bands sum flat (±0.05 dB from 20 Hz to 20 kHz); width 0 is mono; bass mono removes the side below
//   the low crossover;
// - every target (Streaming −14, Apple Music −16, Club −9, Podcast −16 LUFS) is reached within ±0.5 LU on a
//   corpus of three songs after the two-pass gain, and the true peak stays under −1.0 dBTP measured 4×
//   oversampled (the meter) and 8× (a longer interpolator);
// - lg_master_latency is exact; the kernel equals the offline stage (the measurement's path); the output does not
//   depend on the block size; letting go and the A/B "A" are the classic master bit for bit; the match gain only
//   attenuates; mono; the meters agree with the offline analysis;
// - no allocation on the render thread; the CPU cost per frame is printed.
#include "GrillaMaster2.h"
#include "kernel61_common.hpp"
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <new>
#include <vector>

static thread_local bool insideRender = false;
static std::atomic<unsigned> renderAllocations{0};
[[gnu::noinline]] void *operator new(std::size_t size) { if (insideRender) renderAllocations++; if (auto *p = std::malloc(size ? size : 1)) return p; throw std::bad_alloc(); }
[[gnu::noinline]] void *operator new[](std::size_t size) { return ::operator new(size); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

namespace {

constexpr int Rate = 48000;
// A block start (256-frame blocks) about a second in, where the kernel tests change a setting.
constexpr int Switch = 188 * 256;
constexpr double Pi = 3.14159265358979323846;

// This thread's CPU time (a shared CI machine's wall clock says little about cost).
double cpuSeconds() { timespec t{}; clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return double(t.tv_sec) + double(t.tv_nsec) * 1e-9; }

struct Stereo { std::vector<float> l, r; size_t size() const { return l.size(); } };

double db(double x) { return 20 * std::log10(std::max(x, 1e-12)); }

LGMaster2 neutral() {
    LGMaster2 s{};
    s.lowHz = 120; s.highHz = 4000;
    for (int b = 0; b < 3; b++) { s.thresholdDB[b] = 4; s.ratio[b] = 1; s.attackMs[b] = 20; s.releaseMs[b] = 200; }
    s.width = 1; s.bassMono = 0; s.gainDB = 0; s.ceilingDBTP = -1; s.enabled = 1; s.faderDB = 0;
    return s;
}

LGMaster2 medium() {
    LGMaster2 s = neutral();
    const float attack[3] = {30, 15, 8}, release[3] = {250, 180, 120};
    for (int b = 0; b < 3; b++) { s.thresholdDB[b] = 4; s.ratio[b] = 2; s.attackMs[b] = attack[b]; s.releaseMs[b] = release[b]; }
    s.width = 1.1f; s.bassMono = 1; s.lowShelfDB = 1; s.highShelfDB = -1.2f;
    return s;
}

// The whole stage offline, flushed, aligned to the input (what the measurement does).
Stereo runStage(const LGMaster2 &settings, const Stereo &in, double *maxReduction = nullptr) {
    LGMaster2Offline *stage = lg_master2_offline_create(Rate, &settings);
    assert(stage);
    const int latency = lg_master2_offline_latency(stage);
    Stereo out{in.l, in.r};
    out.l.resize(in.size() + size_t(latency), 0); out.r.resize(in.size() + size_t(latency), 0);
    lg_master2_offline_process(stage, out.l.data(), out.r.data(), int32_t(out.size()));
    out.l.erase(out.l.begin(), out.l.begin() + latency); out.r.erase(out.r.begin(), out.r.begin() + latency);
    if (maxReduction) *maxReduction = lg_master2_offline_max_reduction(stage);
    lg_master2_offline_destroy(stage);
    return out;
}

LGLoudnessResult analyse(const Stereo &s) {
    LGLoudness *meter = lg_loudness_create(Rate);
    assert(meter && lg_loudness_push(meter, s.l.data(), s.r.data(), int32_t(s.size())));
    LGLoudnessResult result{};
    assert(lg_loudness_result(meter, &result));
    lg_loudness_destroy(meter);
    return result;
}

// An independent true-peak check: 8× oversampling with a 64-tap Blackman-windowed sinc per phase.
double finePeak(const Stereo &s) {
    double top = 0;
    for (const auto *channel : {&s.l, &s.r}) {
        const auto &x = *channel;
        const int n = int(x.size());
        for (int i = 0; i < n; i++) {
            top = std::max(top, double(std::abs(x[size_t(i)])));
            // Only near the loud peaks (within 6 dB of −1 dBTP on either side) can the curve between samples matter.
            if (std::max(std::abs(x[size_t(i)]), std::abs(x[size_t(std::min(i + 1, n - 1))])) < 0.45f) continue;
            for (int phase = 1; phase < 8; phase++) {
                const double fraction = phase / 8.0;
                double sum = 0;
                for (int tap = -31; tap <= 32; tap++) {
                    const int at = i + tap;
                    if (at < 0 || at >= n) continue;
                    const double t = double(tap) - fraction, w = 0.42 + 0.5 * std::cos(Pi * t / 33) + 0.08 * std::cos(2 * Pi * t / 33);
                    sum += double(x[size_t(at)]) * (t == 0 ? 1 : std::sin(Pi * t) / (Pi * t)) * w;
                }
                top = std::max(top, std::abs(sum));
            }
        }
    }
    return top;
}

uint32_t noiseState = 0x12345678;
float noise() { noiseState ^= noiseState << 13; noiseState ^= noiseState >> 17; noiseState ^= noiseState << 5; return float(noiseState) / 4294967296.f * 2 - 1; }

// A kernel render of the step-0 song with the given master (glue, limiter, fader); `each` runs before each block.
std::vector<float> renderSong(bool glue, bool limiter, float faderDB, const std::function<void(LGKernel *)> &setup, int frames,
                              const std::function<void(LGKernel *, int)> &each = nullptr, int block = 256) {
    LGKernel *k = lg_create(Rate);
    assert(k);
    const auto notes = kernel61::song();
    assert(lg_submit(k, notes.data(), int(notes.size()), 120, 0, 4 * 3840, 1, 1));
    LGTrackDynamics none[3] = {};
    assert(lg_dynamics(k, none, 3, limiter ? 1 : 0, -1.0f));
    assert(lg_glue(k, glue ? 1 : 0));
    lg_master(k, faderDB);
    if (setup) setup(k);
    {   // Settle the ramps before the first written sample, as OfflineRenderer does (the stage engages here too).
        std::vector<float> a(2400), b(2400);
        lg_render_midi(k, nullptr, 0, 0, a.data(), b.data(), 2400);
    }
    lg_seek(k, 0);
    lg_play(k, 1);
    std::vector<float> out(static_cast<size_t>(frames) * 2), l(static_cast<size_t>(block)), r(static_cast<size_t>(block));
    for (int at = 0; at < frames; at += block) {
        const int n = std::min(block, frames - at);
        if (each) each(k, at);
        insideRender = true;
        lg_render_midi(k, nullptr, 0, 0, l.data(), r.data(), n);
        insideRender = false;
        for (int i = 0; i < n; i++) { out[size_t(at + i) * 2] = l[size_t(i)]; out[size_t(at + i) * 2 + 1] = r[size_t(i)]; }
    }
    lg_destroy(k);
    return out;
}

Stereo split(const std::vector<float> &interleaved, float scale = 1) {
    Stereo s;
    for (size_t i = 0; i + 1 < interleaved.size(); i += 2) { s.l.push_back(interleaved[i] * scale); s.r.push_back(interleaved[i + 1] * scale); }
    return s;
}

// The song's master input: rendered with no glue, no limiter and the fader at −20 dB (so nothing clips), × 10.
Stereo songInput(int frames, float trimDB = 0) { return split(renderSong(false, false, -20, nullptr, frames), std::pow(10.f, (20.f + trimDB) / 20)); }

Stereo denseFixture(int frames) {
    Stereo s{std::vector<float>(size_t(frames)), std::vector<float>(size_t(frames))};
    double phase = 0;
    for (int i = 0; i < frames; i++) {
        const double t = double(i) / Rate, beat = std::fmod(t, 0.5);
        const double kick = std::exp(-beat * 18) * std::sin(2 * Pi * (50 + 90 * std::exp(-beat * 30)) * beat) * 0.9;
        const double hat = std::fmod(t + 0.25, 0.25) < 0.03 ? noise() * 0.25 * std::exp(-std::fmod(t + 0.25, 0.25) * 90) : 0;
        phase += 2 * Pi * 110 / Rate;
        double saw = 0;
        for (int h = 1; h < 12; h++) saw += std::sin(phase * h * (h % 2 ? 1 : 1.003)) / h;
        const double pad = saw * 0.12, wide = std::sin(phase * 3.01) * 0.08;
        s.l[size_t(i)] = float(kick + hat + pad + wide);
        s.r[size_t(i)] = float(kick + hat * 0.6 + pad - wide);
    }
    return s;
}

Stereo quietFixture(int frames) {
    Stereo s{std::vector<float>(size_t(frames)), std::vector<float>(size_t(frames))};
    for (int i = 0; i < frames; i++) {
        const double t = double(i) / Rate, note = std::fmod(t, 0.75);
        const int index = int(t / 0.75);
        const double f = 220 * std::pow(2.0, double((index * 5) % 12) / 12), level = index % 8 < 4 ? 0.4 : 0.14;
        const double pluck = level * std::exp(-note * 4) * (std::sin(2 * Pi * f * t) + 0.3 * std::sin(4 * Pi * f * t));
        s.l[size_t(i)] = float(pluck * 1.1); s.r[size_t(i)] = float(pluck * 0.9 + noise() * 0.0005);
    }
    return s;
}

// Steady-state gain of the stage at `hz` (dB), a sine at −20 dBFS on both sides.
double responseDB(const LGMaster2 &settings, double hz) {
    const int frames = Rate * 2;
    Stereo in{std::vector<float>(size_t(frames)), std::vector<float>(size_t(frames))};
    for (int i = 0; i < frames; i++) in.l[size_t(i)] = in.r[size_t(i)] = float(0.1 * std::sin(2 * Pi * hz * i / Rate));
    const Stereo out = runStage(settings, in);
    double a = 0, b = 0;
    for (int i = frames / 2; i < frames; i++) { a += double(in.l[size_t(i)]) * in.l[size_t(i)]; b += double(out.l[size_t(i)]) * out.l[size_t(i)]; }
    return 10 * std::log10(b / a);
}

void testCrossoverWidthAndBass() {
    LGMaster2 flat = neutral();
    flat.faderDB = 0;
    double worst = 0;
    for (double hz = 20; hz <= 20000; hz *= 1.25) worst = std::max(worst, std::abs(responseDB(flat, hz)));
    assert(worst <= 0.05);
    // Width 0: mono (L = R).
    LGMaster2 narrow = neutral();
    narrow.width = 0;
    const Stereo wide = denseFixture(Rate);
    const Stereo mono = runStage(narrow, Stereo{[&] { auto v = wide.l; for (auto &x : v) x *= 0.3f; return v; }(), [&] { auto v = wide.r; for (auto &x : v) x *= 0.3f; return v; }()});
    double difference = 0;
    for (size_t i = 0; i < mono.size(); i++) difference = std::max(difference, double(std::abs(mono.l[i] - mono.r[i])));
    assert(difference < 1e-6);
    // Bass mono: the side at 50 Hz drops by ≥ 20 dB; at 1 kHz the side is kept (±0.1 dB).
    auto sideGain = [](bool bassMono, double hz) {
        LGMaster2 s = neutral();
        s.bassMono = bassMono ? 1 : 0;
        const int frames = Rate * 2;
        Stereo in{std::vector<float>(size_t(frames)), std::vector<float>(size_t(frames))};
        for (int i = 0; i < frames; i++) { const float x = float(0.1 * std::sin(2 * Pi * hz * i / Rate)); in.l[size_t(i)] = x; in.r[size_t(i)] = -x; }
        const Stereo out = runStage(s, in);
        double a = 0, b = 0;
        for (int i = frames / 2; i < frames; i++) { const double side = 0.5 * (out.l[size_t(i)] - out.r[size_t(i)]); a += double(in.l[size_t(i)]) * in.l[size_t(i)]; b += side * side; }
        return 10 * std::log10(std::max(b, 1e-30) / a);
    };
    const double bass = sideGain(true, 50), kept = sideGain(true, 1000), plain = sideGain(false, 50);
    assert(bass <= -20 && std::abs(kept) <= 0.1 && std::abs(plain) <= 0.1);
    std::printf("master2: crossover flat within %.4f dB (20 Hz–20 kHz); width 0 mono (max |L−R| %.1e); bass mono side at 50 Hz %.1f dB, 1 kHz %.2f dB\n",
                worst, difference, bass, kept);
}

// The two-pass gain (A5.3): g0 = target − LUFS(before); measure; correct once; again only if still 0.3 LU off.
struct Reached { double lufs, peak, fine, reduction, gain; int passes; };
Reached reach(LGMaster2 settings, const Stereo &input, double target) {
    const double before = analyse(input).integratedLUFS;
    double gain = std::clamp(target - before, -12.0, 18.0), reduction = 0;
    Stereo out;
    LGLoudnessResult measured{};
    int passes = 0;
    for (; passes < 4; passes++) {
        settings.gainDB = float(gain);
        out = runStage(settings, input, &reduction);
        measured = analyse(out);
        if (std::abs(measured.integratedLUFS - target) <= (passes == 0 ? 0.0 : 0.3)) { passes++; break; }
        gain = std::clamp(gain + target - measured.integratedLUFS, -12.0, 18.0);
    }
    return {measured.integratedLUFS, measured.truePeakDBTP, db(finePeak(out)), reduction, gain, passes};
}

void testTargets() {
    const int frames = Rate * 8;
    // The step-0 song sits near −29 LUFS at the master's input; +8 dB makes it a mix of usual level.
    const Stereo corpus[3] = {songInput(frames, 8), denseFixture(frames), quietFixture(frames)};
    const char *names[3] = {"song", "dense", "quiet"};
    const double targets[4] = {-14, -16, -9, -16};
    const char *targetNames[4] = {"streaming", "apple music", "club", "podcast"};
    double worstLU = 0, worstPeak = -100, worstFine = -100;
    for (int f = 0; f < 3; f++) {
        for (int t = 0; t < 4; t++) {
            LGMaster2 settings = t == 3 ? neutral() : medium();
            if (t == 3) { for (int b = 0; b < 3; b++) settings.ratio[b] = 1.5f; settings.midDB = 1; }
            const Reached r = reach(settings, corpus[f], targets[t]);
            std::printf("master2: %-5s %-11s %6.2f LUFS (target %.0f), true peak %.2f dBTP (8x %.2f), limiter %.1f dB, gain %+.1f dB, %d passes\n",
                        names[f], targetNames[t], r.lufs, targets[t], r.peak, r.fine, r.reduction, r.gain, r.passes);
            assert(std::abs(r.lufs - targets[t]) <= 0.5);
            assert(r.peak <= -1.0 && r.fine <= -1.0);
            worstLU = std::max(worstLU, std::abs(r.lufs - targets[t]));
            worstPeak = std::max(worstPeak, r.peak); worstFine = std::max(worstFine, r.fine);
        }
    }
    std::printf("master2: 12 target runs within %.2f LU; loudest true peak %.2f dBTP (4x), %.2f dBTP (8x)\n", worstLU, worstPeak, worstFine);
}

void testKernel() {
    const int frames = Rate * 3;
    LGMaster2 off{};
    off.lowHz = 200; off.highHz = 3000; off.width = 1; off.ceilingDBTP = -1; off.enabled = 0;
    const auto plain = kernel61::render(nullptr);
    const auto disabled = kernel61::render([&off](LGKernel *k) {
        assert(lg_master2(k, &off) == 1);
        assert(lg_master_latency(k) == lg_limiter_latency(k));
        LGMaster2Meter meter{};
        assert(lg_master2_meter(k, &meter) == 1 && meter.momentaryLUFS == 0 && meter.truePeakDBTP == 0);
    });
    assert(kernel61::peak(plain) > 0.01f && kernel61::identical(plain, disabled));
    {
        LGKernel *k = lg_create(Rate);
        assert(lg_master_latency(k) == lg_limiter_latency(k));
        assert(!lg_master2(k, nullptr) && !lg_master2(nullptr, &off));
        LGMaster2 bad = neutral(); bad.width = 2;
        assert(!lg_master2(k, &bad));
        bad = neutral(); bad.ceilingDBTP = 0;
        assert(!lg_master2(k, &bad));
        LGMaster2 on = neutral();
        assert(lg_master2(k, &on) == 1);
        LGTrackDynamics none[1] = {};
        assert(lg_dynamics(k, none, 1, 1, -1));
        assert(lg_master_latency(k) == 8 + 16 + Rate / 500 && lg_limiter_latency(k) > 0);   // the true-peak stage replaces the limiter
        assert(lg_master2(k, &off) == 1 && lg_master_latency(k) == lg_limiter_latency(k));
        assert(lg_master2_bypass(k, 2, 0) == 0 && lg_master2_bypass(k, 0, NAN) == 0 && lg_master2_mono(k, 3) == 0);
        lg_destroy(k);
    }

    // The kernel engaged equals the offline stage on the song's master input (the measurement's path).
    LGMaster2 settings = medium();
    settings.faderDB = -3; settings.gainDB = 9;
    const Stereo input = songInput(frames);
    const Stereo offline = runStage(settings, input);
    int latency = 0;   // the kernel's output trails by lg_master_latency; the offline run is aligned
    const auto live = renderSong(true, true, -3, [&settings, &latency](LGKernel *k) { assert(lg_master2(k, &settings) == 1); latency = lg_master_latency(k); }, frames);
    double kernelDifference = 0;
    for (int i = Rate / 10; i + latency < frames; i++) {
        kernelDifference = std::max(kernelDifference, double(std::abs(live[size_t(i + latency) * 2] - offline.l[size_t(i)])));
        kernelDifference = std::max(kernelDifference, double(std::abs(live[size_t(i + latency) * 2 + 1] - offline.r[size_t(i)])));
    }
    assert(kernelDifference < 2e-4);
    const Stereo liveStereo = split(live);
    assert(analyse(liveStereo).truePeakDBTP <= -1.0);

    // Block size does not change a sample.
    const auto setup = [&settings](LGKernel *k) { assert(lg_master2(k, &settings) == 1); };
    const auto at256 = renderSong(true, true, -3, setup, frames, nullptr, 256);
    for (int block : {64, 1000, 4096}) assert(kernel61::identical(at256, renderSong(true, true, -3, setup, frames, nullptr, block)));

    // Letting go hands back to the classic master bit for bit (its glue and limiter ran beside the stage).
    const auto classic = renderSong(true, true, -3, nullptr, frames);
    LGMaster2 disable = settings; disable.enabled = 0;
    const auto letGo = renderSong(true, true, -3, setup, frames, [&disable](LGKernel *k, int at) { if (at == Switch) assert(lg_master2(k, &disable) == 1); });
    const int handBack = Switch + Rate / 50 + 256;
    assert(!kernel61::identical(classic, letGo));
    assert(std::memcmp(classic.data() + size_t(handBack) * 2, letGo.data() + size_t(handBack) * 2, size_t(frames - handBack) * 2 * sizeof(float)) == 0);
    // The A/B: "A" is the classic master bit for bit; B with a match of +6 dB plays 6 dB down; mono is mono.
    const auto ab = renderSong(true, true, -3, setup, frames, [](LGKernel *k, int at) {
        if (at == Switch) assert(lg_master2_bypass(k, 1, 6) == 1);
        if (at == 2 * Rate) assert(lg_master2_bypass(k, 0, 6) == 1);
    });
    const int aFrom = Switch + Rate * 3 / 100 + 256;
    assert(std::memcmp(classic.data() + size_t(aFrom) * 2, ab.data() + size_t(aFrom) * 2, size_t(2 * Rate - aFrom) * 2 * sizeof(float)) == 0);
    double ratio = 0;
    for (int i = 2 * Rate + Rate / 20; i < frames; i++) if (std::abs(at256[size_t(i) * 2]) > 0.05f) ratio = std::max(ratio, std::abs(double(ab[size_t(i) * 2]) / at256[size_t(i) * 2] - std::pow(10.0, -6.0 / 20)));
    assert(ratio < 1e-5);
    const auto mono = renderSong(true, true, -3, setup, frames, [](LGKernel *k, int at) { if (at == Switch) assert(lg_master2_mono(k, 1) == 1); });
    for (int i = Rate + Rate / 20; i < frames; i++) assert(mono[size_t(i) * 2] == mono[size_t(i) * 2 + 1]);

    // The meters of what plays agree with the offline analysis of the same output.
    LGMaster2Meter meter{};
    renderSong(true, true, -3, setup, frames, [&meter](LGKernel *k, int at) { if (at + 256 >= Rate * 3) assert(lg_master2_meter(k, &meter) == 1); });
    const Stereo tail{std::vector<float>(liveStereo.l.end() - Rate * 3 / 2, liveStereo.l.end()), std::vector<float>(liveStereo.r.end() - Rate * 3 / 2, liveStereo.r.end())};
    const auto expected = analyse(tail);
    // Short-term is the last 3 s, the true peak the last 400 ms (so never above the whole tail's).
    assert(std::abs(meter.shortTermLUFS - expected.integratedLUFS) < 1.5 && meter.truePeakDBTP <= expected.truePeakDBTP + 0.01 && meter.truePeakDBTP > -30);
    assert(meter.correlation > 0 && meter.correlation <= 1 && meter.reductionDB[1] >= 0);
    std::printf("master2: kernel = offline stage within %.1e; blocks 64/256/1000/4096 identical; letting go and A are the classic master bit for bit; "
                "match −6 dB exact; mono; meter %.1f LUFS short-term, %.2f dBTP, correlation %.2f\n",
                kernelDifference, meter.shortTermLUFS, meter.truePeakDBTP, meter.correlation);
}

void testLatency() {
    // The stage is an allpass (the crossover's bands sum to one, whose impulse response starts at once) followed by
    // the ceiling's pure delay: an impulse comes out first exactly lg_master_latency frames later. (The kernel's
    // output matches the offline stage at exactly that lag: testKernel.)
    LGMaster2 s = neutral();
    s.ceilingDBTP = -0.1f;
    LGKernel *k = lg_create(Rate);
    assert(lg_master2(k, &s) == 1);
    const int reported = lg_master_latency(k);
    lg_destroy(k);
    Stereo impulse{std::vector<float>(1000, 0), std::vector<float>(1000, 0)};
    impulse.l[10] = impulse.r[10] = 0.25f;
    LGMaster2Offline *stage = lg_master2_offline_create(Rate, &s);
    assert(lg_master2_offline_latency(stage) == reported);
    lg_master2_offline_process(stage, impulse.l.data(), impulse.r.data(), 1000);
    lg_master2_offline_destroy(stage);
    int first = -1;
    for (int i = 0; i < 1000 && first < 0; i++) if (impulse.l[size_t(i)] != 0) first = i;
    assert(reported == 8 + 16 + Rate / 500 && first == 10 + reported);
    // The ceiling alone delays an impulse by exactly its latency and leaves it untouched under the aim.
    LGTruePeak *tp = lg_true_peak_create(Rate, -1.15);
    std::vector<float> l(400, 0), r(400, 0);
    l[10] = r[10] = 0.5f;
    const int written = lg_true_peak_process(tp, l.data(), r.data(), 400, nullptr);
    assert(written == 400 - lg_true_peak_latency(tp) && l[10] == 0.5f && r[10] == 0.5f && lg_true_peak_max_reduction(tp) == 0);
    lg_true_peak_destroy(tp);
    std::printf("master2: lg_master_latency %d frames while mastering, exact (impulse through the stage and the ceiling)\n", reported);
}

void testLoudnessAnalysis() {
    const int frames = Rate * 10;
    Stereo sine{std::vector<float>(size_t(frames)), std::vector<float>(size_t(frames))};
    for (int i = 0; i < frames; i++) sine.l[size_t(i)] = sine.r[size_t(i)] = float(0.1 * std::sin(2 * Pi * 997 * i / Rate));
    const auto steady = analyse(sine);
    assert(std::abs(steady.integratedLUFS + 20) < 0.1 && steady.loudnessRange < 0.1 && std::abs(steady.correlation - 1) < 1e-6);
    assert(std::abs(steady.samplePeakDBFS + 20) < 0.01 && std::abs(steady.truePeakDBTP + 20) < 0.05);
    Stereo steps{std::vector<float>(size_t(frames) * 3), std::vector<float>(size_t(frames) * 3)};
    for (int i = 0; i < frames * 3; i++) {
        const double level = (i / frames) % 2 ? 0.1 * std::pow(10.0, -10.0 / 20) : 0.1;
        steps.l[size_t(i)] = float(level * std::sin(2 * Pi * 997 * i / Rate)); steps.r[size_t(i)] = -steps.l[size_t(i)];
    }
    const auto stepped = analyse(steps);
    assert(stepped.loudnessRange > 8 && stepped.loudnessRange < 10.5 && stepped.correlation < -0.999);
    Stereo silence{std::vector<float>(1000, 0), std::vector<float>(1000, 0)};
    assert(std::isinf(analyse(silence).integratedLUFS) && analyse(silence).truePeakDBTP == -200);
    std::printf("master2: analysis: 997 Hz at −20 dBFS = %.2f LUFS, LRA %.2f; a 10 dB step LRA %.2f LU\n", steady.integratedLUFS, steady.loudnessRange, stepped.loudnessRange);
}

void testRealTimeAndCost() {
    const int frames = Rate * 4;
    LGMaster2 settings = medium();
    settings.faderDB = -3; settings.gainDB = 8;
    renderAllocations = 0;
    renderSong(true, true, -3, [&settings](LGKernel *k) { assert(lg_master2(k, &settings) == 1); }, frames, [&settings](LGKernel *k, int at) {
        if (at % (Rate / 2) == 0) { LGMaster2 s = settings; s.width = at % Rate ? 0.8f : 1.2f; assert(lg_master2(k, &s) == 1); }
        if (at % (Rate / 3) == 0) assert(lg_master2_bypass(k, (at / (Rate / 3)) % 2, 3) == 1);
        if (at == 3 * Switch) assert(lg_master2_mono(k, 1) == 1);
        LGMaster2Meter meter{};
        lg_master2_meter(k, &meter);
    });
    assert(renderAllocations.load() == 0);
    // Cost: the offline stage alone, and the kernel with and without it.
    const Stereo input = denseFixture(Rate * 10);
    const double begin = cpuSeconds();
    const Stereo out = runStage(settings, input);
    const double stageNs = (cpuSeconds() - begin) * 1e9 / double(input.size());
    assert(out.size() == input.size());
    auto timed = [&](bool on) {
        const double start = cpuSeconds();
        renderSong(true, true, -3, [&](LGKernel *k) { if (on) assert(lg_master2(k, &settings) == 1); }, Rate * 10);
        return (cpuSeconds() - start) * 1e9 / (Rate * 10);
    };
    const double without = timed(false), with = timed(true);
    std::printf("master2: 0 allocations while rendering; CPU: stage %.0f ns/frame offline; kernel %.0f → %.0f ns/frame (+%.2f%% of real time at 48 kHz on this machine)\n",
                stageNs, without, with, (with - without) / (1e9 / Rate) * 100);
}

}

int main() {
    std::setvbuf(stdout, nullptr, _IOLBF, 0);
    testKernel();
    testLatency();
    testCrossoverWidthAndBass();
    testLoudnessAnalysis();
    testTargets();
    testRealTimeAndCost();
    std::printf("master2: ok\n");
}
