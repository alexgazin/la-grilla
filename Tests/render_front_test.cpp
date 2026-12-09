// 61 · The render front (BUILD61_ARCHITECT §A1.8, §B1; group P):
// - a NULL and an idle front render exactly like lg_render_midi (and again after practice, gain or a schedule);
// - a start and a stop at a host time land on their exact frame inside a block;
// - practice at 0.5 and 0.75: the kernel is pulled at that rate (the duration doubles ±1 block), beats come at the
//   slowed spacing, a 440 Hz sine keeps its pitch within ±2 cents, transpose +3 st gives 523.25 Hz ±3 cents;
// - a seek, a play start and turning the stretch on and off have no click (> 6 kHz burst ≤ +6 dB over the median,
//   the 59 rule); the click sits on the heard beats; the count-in arms at the loop seam;
// - 0 allocations while rendering through the front, in every mode.
#include "GrillaFront.h"
#include "kernel61_common.hpp"
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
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

#define CHECK(condition, ...) do { if (!(condition)) { std::fprintf(stderr, "render_front: FAILED %s:%d: ", __FILE__, __LINE__); std::fprintf(stderr, __VA_ARGS__); std::fprintf(stderr, "\n"); std::exit(1); } } while (0)

namespace {

constexpr double Rate = kernel61::Rate, Pi = 3.14159265358979323846;
constexpr double HostRate = 1e9;   // host ticks per second in these tests (nanoseconds)
constexpr uint64_t HostBase = 1'000'000'000ull;
constexpr int Block = 256;

uint64_t hostAt(int64_t frame) { return HostBase + uint64_t(std::llround(double(frame) * HostRate / Rate)); }

/// Renders `frames` through `front` (or the kernel alone when null) in blocks of `block`, interleaving into `out`;
/// `before` runs before each block with the frame it starts at.
template <class Before>
void run(LGRenderFront *front, LGKernel *k, int64_t &frame, int frames, std::vector<float> &out, Before before, int block = Block) {
    std::vector<float> l(static_cast<size_t>(block)), r(static_cast<size_t>(block));
    for (int done = 0; done < frames; done += block) {
        const int n = std::min(block, frames - done);
        before(frame);
        insideRender = true;
        if (front) lg_render_front_render(front, k, nullptr, hostAt(frame), HostRate, l.data(), r.data(), n);
        else lg_render_midi(k, nullptr, hostAt(frame), HostRate, l.data(), r.data(), n);
        insideRender = false;
        for (int i = 0; i < n; i++) { out.push_back(l[size_t(i)]); out.push_back(r[size_t(i)]); }
        frame += n;
    }
}
void run(LGRenderFront *front, LGKernel *k, int64_t &frame, int frames, std::vector<float> &out, int block = Block) {
    run(front, k, frame, frames, out, [](int64_t) {}, block);
}

/// A kernel playing the step-0 song (chords, bass and a beat, 4 bars looped at 120 BPM), stopped at tick 0.
LGKernel *songKernel(bool play) {
    LGKernel *k = lg_create(Rate);
    const auto notes = kernel61::song();
    CHECK(lg_submit(k, notes.data(), int(notes.size()), 120, 0, 4 * 3840, 1, 1), "submit");
    LGTrackDynamics none[3] = {};
    CHECK(lg_dynamics(k, none, 3, 1, -1.0f), "dynamics");
    CHECK(lg_glue(k, 1), "glue");
    lg_seek(k, 0);
    if (play) lg_play(k, 1);
    return k;
}

/// A kernel playing one audio lane: `signal` from tick 0 (mono, 48 kHz), no notes, at 120 BPM.
struct LaneKernel {
    LGKernel *k = nullptr;
    LGAudioBuffer *buffer = nullptr;
    LaneKernel(const std::vector<float> &signal, int endTick, bool loop = false) {
        k = lg_create(Rate);
        const LGNote none[1] = {};
        CHECK(lg_submit(k, none, 0, 120, 0, endTick, loop ? 1 : 0, 1), "submit lane song");
        buffer = lg_audio_create(signal.data(), int32_t(signal.size()), int32_t(Rate));
        CHECK(buffer, "lane buffer");
        const LGTrackMix lane = {0, 0, 1};
        const LGAudioClip clip = {0, 0, double(endTick), 0, 0, 0, 0};
        CHECK(lg_audio_submit(k, &clip, &buffer, 1, &lane, 1), "lane submit");
        lg_seek(k, 0);
        lg_play(k, 1);
    }
    ~LaneKernel() { lg_destroy(k); lg_audio_release(buffer); }
};

std::vector<float> sine(double hz, double seconds, double level = 0.25) {
    std::vector<float> x(size_t(seconds * Rate));
    for (size_t i = 0; i < x.size(); i++) x[i] = float(level * std::sin(2 * Pi * hz * double(i) / Rate));
    return x;
}

/// A sine with a quiet noise floor (−60 dB): almost nothing above 6 kHz, so any click stands out.
std::vector<float> quietTone(double hz, double seconds) {
    std::vector<float> x = sine(hz, seconds, 0.25);
    uint32_t seed = 12345;
    for (float &v : x) { seed = seed * 1664525u + 1013904223u; v += float(int32_t(seed) >> 8) / 8388608.f * 0.001f; }
    return x;
}

/// The left channel of an interleaved buffer, frames [from, to).
std::vector<double> left(const std::vector<float> &out, size_t from, size_t to) {
    std::vector<double> x;
    for (size_t i = from; i < to && 2 * i < out.size(); i++) x.push_back(out[2 * i]);
    return x;
}

/// Frequency from interpolated rising zero crossings.
double frequency(const std::vector<double> &x) {
    double first = -1, last = -1;
    int count = 0;
    for (size_t i = 1; i < x.size(); i++) {
        if (x[i - 1] < 0 && x[i] >= 0) {
            const double at = double(i - 1) + x[i - 1] / (x[i - 1] - x[i]);
            if (first < 0) first = at; else count++;
            last = at;
        }
    }
    return count > 0 ? count * Rate / (last - first) : 0;
}

double cents(double hz, double target) { return 1200 * std::log2(hz / target); }

/// The 59 click rule: the > 6 kHz energy in 5 ms windows; the worst window in [from, to) over the median of the
/// whole range, in dB.
double burst(const std::vector<float> &out, size_t from, size_t to, size_t eventFrom, size_t eventTo) {
    // A 4th-order high-pass at 6 kHz (two RBJ biquads), left channel.
    auto design = [](double hz) {
        const double w = 2 * Pi * hz / Rate, alpha = std::sin(w) / (2 * 0.7071), c = std::cos(w), a0 = 1 + alpha;
        return std::array<double, 5>{(1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0};
    };
    const auto b = design(6000);
    double s1[4] = {}, s2[4] = {};
    std::vector<double> energy;
    const size_t window = size_t(Rate * 0.005);
    double sum = 0;
    size_t filled = 0;
    for (size_t i = from; i < to; i++) {
        double x = out[2 * i];
        for (int stage = 0; stage < 2; stage++) {
            const double y = b[0] * x + s1[stage];
            s1[stage] = b[1] * x - b[3] * y + s2[stage];
            s2[stage] = b[2] * x - b[4] * y;
            x = y;
        }
        sum += x * x;
        if (++filled == window) { energy.push_back(sum / double(window)); sum = 0; filled = 0; }
    }
    std::vector<double> sorted = energy;
    std::sort(sorted.begin(), sorted.end());
    const double median = std::max(1e-14, sorted[sorted.size() / 2]);
    double worst = 0;
    size_t worstAt = 0;
    for (size_t w = 0; w < energy.size(); w++) {
        const size_t at = from + w * window;
        if (at + window < eventFrom || at > eventTo) continue;
        if (energy[w] > worst) { worst = energy[w]; worstAt = at; }
    }
    if (std::getenv("LG_FRONT_DEBUG")) {
        std::printf("  burst: worst window at %zu (event %zu..%zu), %.2f dB\n", worstAt, eventFrom, eventTo, 10 * std::log10(std::max(worst, 1e-20) / median));
        for (size_t w = 0; w < energy.size(); w++) {
            const size_t at = from + w * window;
            if (at + window < eventFrom || at > eventTo) continue;
            const double db = 10 * std::log10(std::max(energy[w], 1e-20) / median);
            if (db > 3) std::printf("    %zu: %+.1f dB\n", at, db);
        }
    }
    return 10 * std::log10(std::max(worst, 1e-20) / median);
}

/// Onsets: frames where the 5 ms energy envelope rises above `threshold` after staying below it for 50 ms.
std::vector<size_t> onsets(const std::vector<float> &out, size_t from, size_t to, double threshold) {
    std::vector<size_t> found;
    const size_t window = size_t(Rate * 0.005);
    size_t quiet = 0;
    for (size_t at = from; at + window <= to; at += window) {
        double sum = 0;
        for (size_t i = at; i < at + window; i++) sum += double(out[2 * i]) * out[2 * i];
        const double rms = std::sqrt(sum / double(window));
        if (rms >= threshold) { if (quiet >= 10) found.push_back(at); quiet = 0; }
        else quiet++;
    }
    return found;
}

}

int main() {
    // MARK: Idle and NULL fronts are lg_render_midi.
    const auto plain = kernel61::render(nullptr);
    const auto null = kernel61::render(nullptr, 48000 * 3, [](LGKernel *k, float *l, float *r, int n) { lg_render_front_render(nullptr, k, nullptr, 0, 0, l, r, n); });
    LGRenderFront *front = lg_render_front_create(Rate, 4096);
    CHECK(front, "create");
    CHECK(lg_render_front_practice(front, 1, 0, 0, 0) == 1 && lg_render_front_gain(front, 0) == 1, "off is always accepted");
    CHECK(lg_render_front_transport(front, 120, 0, 4 * 3840, 0) == 1, "transport facts alone keep the front idle");
    const auto idle = kernel61::render(nullptr, 48000 * 3, [front](LGKernel *k, float *l, float *r, int n) { lg_render_front_render(front, k, nullptr, 0, 0, l, r, n); });
    CHECK(kernel61::peak(plain) > 0.01f && kernel61::identical(plain, null) && kernel61::identical(plain, idle), "NULL and idle fronts are bit-identical");
    {
        LGKernel *k = lg_create(Rate);
        CHECK(lg_render_front_position(front, k) == lg_tick(k) && lg_render_front_latency(front) == 0, "idle position is the kernel's tick");
        lg_destroy(k);
    }
    CHECK(!lg_render_front_create(0, 256) && !lg_render_front_create(Rate, 0) && !lg_render_front_create(Rate, 8192), "bad sizes refused");
    CHECK(!lg_render_front_practice(front, 0.4f, 0, 0, 0) && !lg_render_front_practice(front, 1, 7, 0, 0) && !lg_render_front_practice(front, NAN, 0, 0, 0), "bad practice refused");
    CHECK(!lg_render_front_gain(front, 1) && !lg_render_front_schedule(front, 0, 0, 1) && !lg_render_front_seek(front, -1), "bad gain, schedule and seek refused");
    lg_render_front_destroy(front);
    std::printf("render_front: a NULL and an idle front are bit-identical to lg_render_midi\n");

    // MARK: A start and a stop at a host time land on their exact frame.
    {
        const int64_t startFrame = 1000, stopFrame = 48000 + 77;   // inside blocks 3 and 187
        LGKernel *reference = songKernel(false), *k = songKernel(false);
        LGRenderFront *f = lg_render_front_create(Rate, 4096);
        CHECK(lg_render_front_schedule(f, hostAt(startFrame), 0, 1) == 1, "schedule start");
        std::vector<float> want, got;
        int64_t frame = 0;
        // The reference splits by hand at the same frames.
        std::vector<float> l(Block), r(Block);
        for (int64_t at = 0; at < 2 * 48000; at += Block) {
            int done = 0;
            while (done < Block) {
                int piece = Block - done;
                const int64_t here = at + done;
                if (here < startFrame && here + piece > startFrame) piece = int(startFrame - here);
                if (here < stopFrame && here + piece > stopFrame) piece = int(stopFrame - here);
                if (here == startFrame) { lg_seek(reference, 0); lg_play(reference, 1); }
                if (here == stopFrame) lg_play(reference, 0);
                lg_render_midi(reference, nullptr, hostAt(here), HostRate, l.data() + done, r.data() + done, piece);
                done += piece;
            }
            for (int i = 0; i < Block; i++) { want.push_back(l[size_t(i)]); want.push_back(r[size_t(i)]); }
        }
        run(f, k, frame, 2 * 48000, got, [&](int64_t at) { if (at == 40 * Block) CHECK(lg_render_front_schedule(f, hostAt(stopFrame), 0, 0) == 1, "schedule stop"); });
        CHECK(kernel61::identical(want, got), "scheduled start and stop equal a split by hand");
        float before = 0, after = 0;
        for (int64_t i = 0; i < startFrame; i++) before = std::max(before, std::fabs(got[size_t(2 * i)]));
        for (int64_t i = startFrame; i < startFrame + 4800; i++) after = std::max(after, std::fabs(got[size_t(2 * i)]));
        CHECK(before == 0 && after > 0.01f, "silent before the start frame, sounding after it (%g, %g)", double(before), double(after));
        CHECK(lg_playing(k) == 0, "stopped at the stop frame");
        // A schedule already in the past applies at the next block's first frame.
        CHECK(lg_render_front_schedule(f, hostAt(frame - 100), 960, 1) == 1, "late schedule");
        run(f, k, frame, Block, got);
        CHECK(lg_playing(k) == 1 && lg_tick(k) > 960, "a late start plays from the next block");
        // Nothing pending again: idle and bit-identical to the reference kernel that follows the same transport.
        lg_seek(reference, 960); lg_play(reference, 1);
        std::vector<float> a, b;
        int64_t ra = frame;
        run(nullptr, reference, ra, Block, a);   // the reference catches up one block
        lg_seek(reference, 0); lg_seek(k, 0);
        int64_t fa = frame;
        a.clear();
        run(nullptr, reference, ra, 48000, a);
        run(f, k, fa, 48000, b);
        CHECK(kernel61::identical(a, b), "idle again after the schedule: bit-identical");
        lg_render_front_destroy(f);
        lg_destroy(reference);
        lg_destroy(k);
        std::printf("render_front: start at frame %lld and stop at frame %lld land exactly (block %d)\n", (long long)startFrame, (long long)stopFrame, Block);
    }

    // MARK: Practice keeps the pitch; transpose moves it.
    double pitchCents[4] = {0, 0, 0, 0};
    for (int index = 0; index < 4; index++) {
        const float rate = index % 2 == 0 ? 0.5f : 0.75f;
        LaneKernel lane(sine(440, 30), 3840 * 30);
        LGRenderFront *f = lg_render_front_create(Rate, 4096);
        CHECK(lg_render_front_practice(f, rate, 0, 0, index / 2), "practice");
        std::vector<float> out;
        int64_t frame = 0;
        run(f, lane.k, frame, 48000 * 6, out);
        const double hz = frequency(left(out, 48000 * 2, 48000 * 6));
        pitchCents[index] = cents(hz, 440);
        CHECK(std::fabs(pitchCents[index]) <= 2, "rate %.2f (cheaper %d): %.3f Hz (%.2f cents)", double(rate), index / 2, hz, pitchCents[index]);
        lg_render_front_destroy(f);
    }
    double transposeCents = 0;
    {
        LaneKernel lane(sine(440, 30), 3840 * 30);
        LGRenderFront *f = lg_render_front_create(Rate, 4096);
        CHECK(lg_render_front_practice(f, 1, 3, 0, 0), "transpose");
        std::vector<float> out;
        int64_t frame = 0;
        run(f, lane.k, frame, 48000 * 6, out);
        const double hz = frequency(left(out, 48000 * 2, 48000 * 6));
        transposeCents = cents(hz, 440 * std::pow(2.0, 3.0 / 12));
        CHECK(std::fabs(transposeCents) <= 3, "+3 st: %.3f Hz (%.2f cents from 523.25)", hz, transposeCents);
        lg_render_front_destroy(f);
    }
    std::printf("render_front: 440 Hz at 0.5 → %+.3f cents, at 0.75 → %+.3f cents (cheaper %+.3f, %+.3f); +3 st → %+.3f cents from 523.25 Hz\n",
                pitchCents[0], pitchCents[1], pitchCents[2], pitchCents[3], transposeCents);

    // MARK: Practice at 0.5 doubles the duration; beats come at the slowed spacing.
    for (float rate : {0.5f, 0.75f}) {
        // A click on every beat (a 2 ms burst of a 3 kHz tone every 0.5 s), 16 s long.
        std::vector<float> beats(size_t(Rate * 16), 0.f);
        for (size_t beat = 0; beat < 32; beat++) for (size_t i = 0; i < 96; i++) beats[beat * 24000 + i] = float(0.5 * std::sin(2 * Pi * 3000 * double(i) / Rate));
        LaneKernel lane(beats, 3840 * 8);
        LGRenderFront *f = lg_render_front_create(Rate, 4096);
        CHECK(lg_render_front_practice(f, rate, 0, 0, 0), "practice");
        std::vector<float> out;
        int64_t frame = 0;
        run(f, lane.k, frame, 48000, out);   // starting
        const uint64_t clock0 = lg_clock(lane.k);
        const int64_t output0 = frame;
        run(f, lane.k, frame, 48000 * 10, out);
        const double pulled = double(lg_clock(lane.k) - clock0), produced = double(frame - output0);
        CHECK(std::fabs(pulled - produced * rate) <= Block, "rate %.2f: %.0f kernel frames for %.0f output frames", double(rate), pulled, produced);
        const auto found = onsets(out, 48000, size_t(frame), 0.01);
        CHECK(found.size() >= 6, "rate %.2f: %zu onsets", double(rate), found.size());
        double spacing = double(found.back() - found.front()) / double(found.size() - 1);
        const double expected = 24000 / rate;
        CHECK(std::fabs(spacing - expected) <= Block, "rate %.2f: beats every %.1f frames (want %.1f ±%d)", double(rate), spacing, expected, Block);
        std::printf("render_front: rate %.2f pulls %.0f of %.0f frames (×%.4f), beats every %.1f output frames (want %.0f)\n",
                    double(rate), pulled, produced, pulled / produced, spacing, expected);
        lg_render_front_destroy(f);
    }

    // MARK: Latency of the front.
    {
        LaneKernel lane(sine(440, 10), 3840 * 10);
        LGRenderFront *f = lg_render_front_create(Rate, 4096);
        std::vector<float> out;
        int64_t frame = 0;
        int latencies[2][3] = {};
        for (int cheaper = 0; cheaper < 2; cheaper++) {
            const float rates[3] = {0.5f, 0.75f, 1.f};
            for (int i = 0; i < 3; i++) {
                CHECK(lg_render_front_practice(f, rates[i], i == 2 ? 1.f : 0.f, 0, cheaper), "practice");
                run(f, lane.k, frame, 48000 / 2, out);
                latencies[cheaper][i] = lg_render_front_latency(f);
                CHECK(latencies[cheaper][i] > 0 && latencies[cheaper][i] < Rate * 0.4, "latency %d", latencies[cheaper][i]);
            }
        }
        const double tick = lg_tick(lane.k), heard = lg_render_front_position(f, lane.k);
        const double lagTicks = tick - heard, tp = 120 * 960 / (60 * Rate);
        CHECK(heard >= 0 && lagTicks > 0 && std::fabs(lagTicks / tp - (latencies[1][2] - 0.0)) < latencies[1][2], "the position heard trails the kernel (%.1f ticks)", lagTicks);
        std::printf("render_front: latency default %.1f/%.1f/%.1f ms, cheaper %.1f/%.1f/%.1f ms at 0.5/0.75/1 (+3 st)\n",
                    latencies[0][0] * 1000 / Rate, latencies[0][1] * 1000 / Rate, latencies[0][2] * 1000 / Rate,
                    latencies[1][0] * 1000 / Rate, latencies[1][1] * 1000 / Rate, latencies[1][2] * 1000 / Rate);
        lg_render_front_destroy(f);
    }

    // MARK: No click at a seek, a play start, or turning the stretch on and off; 0 allocations everywhere.
    {
        // The rule catches a click: the same tone cut without a fade bursts far over +6 dB.
        {
            const auto tone = quietTone(440, 2);
            std::vector<float> cut;
            for (size_t i = 0; i < tone.size(); i++) { const float v = i < 48000 ? tone[i] : tone[i - 48000 + 777]; cut.push_back(v); cut.push_back(v); }
            const double hard = burst(cut, 0, tone.size(), 47000, 49000);
            CHECK(hard > 12, "a hard cut bursts %.2f dB", hard);
            std::printf("render_front: the click rule catches a hard cut (%+.1f dB)\n", hard);
        }
        double kernelSeek = 0;
        {   // The kernel alone, seeking into the same clip, clicks (the step of a seek into a sound).
            LaneKernel plainLane(quietTone(440, 60), 3840 * 60);
            std::vector<float> raw;
            int64_t at = 0;
            run(nullptr, plainLane.k, at, 48000 * 2, raw);
            lg_seek(plainLane.k, 3840 * 20 + 123);
            run(nullptr, plainLane.k, at, 48000 * 2, raw);
            kernelSeek = burst(raw, 0, size_t(at), 96000, 96000 + 48000);
        }
        double worstStart = -100;
        {   // A play start from a stop, into the middle of the sound, with both set-ups, at both ends, with and without a transpose.
            for (int cheaper = 0; cheaper < 2; cheaper++) for (float semis : {0.f, -2.f}) for (float r : {0.75f, 0.5f}) {
                LaneKernel l2(quietTone(440, 60), 3840 * 60);
                LGRenderFront *f2 = lg_render_front_create(Rate, 4096);
                lg_render_front_practice(f2, r, semis, 0, cheaper);
                std::vector<float> o;
                int64_t fr = 0;
                run(f2, l2.k, fr, 48000 * 2, o);
                lg_play(l2.k, 0);
                run(f2, l2.k, fr, 48000, o);
                lg_seek(l2.k, 3840 * 4);
                lg_play(l2.k, 1);
                const size_t st = size_t(fr);
                run(f2, l2.k, fr, 48000 * 2, o);
                const double value = burst(o, st, size_t(fr), st, st + 24000);
                CHECK(value <= 6, "play start (cheaper %d, %.0f st, rate %.2f): burst %.2f dB", cheaper, double(semis), double(r), value);
                worstStart = std::max(worstStart, value);
                lg_render_front_destroy(f2);
            }
        }
        LaneKernel lane(quietTone(440, 60), 3840 * 60);
        LGRenderFront *f = lg_render_front_create(Rate, 4096);
        std::vector<float> out;
        int64_t frame = 0;
        run(f, lane.k, frame, 48000 * 2, out);                    // direct
        CHECK(lg_render_front_practice(f, 0.5f, 0, 0, 0), "on");
        const size_t on = size_t(frame);
        run(f, lane.k, frame, 48000 * 3, out);                    // turning on
        const size_t seek = size_t(frame);
        CHECK(lg_render_front_seek(f, 3840 * 20 + 123), "seek");
        run(f, lane.k, frame, 48000 * 3, out);
        CHECK(lg_tick(lane.k) > 3840 * 20, "the seek moved the kernel");
        const size_t off = size_t(frame);
        CHECK(lg_render_front_practice(f, 1, 0, 0, 0), "off");
        run(f, lane.k, frame, 48000 * 2, out);
        CHECK(lg_render_front_latency(f) == 0, "off again");
        const double onBurst = burst(out, 0, on + 48000 * 2, on, on + 48000);
        const double seekBurst = burst(out, on + 48000, off, seek, seek + 48000);
        const double offBurst = burst(out, seek, size_t(frame), off, off + 24000);
        CHECK(onBurst <= 6 && seekBurst <= 6 && offBurst <= 6, "bursts on %.2f, seek %.2f, off %.2f dB (≤ +6)", onBurst, seekBurst, offBurst);
        // A play start through the stretch.
        CHECK(lg_render_front_practice(f, 0.75f, -2, 0, 1), "cheaper, transposed");
        run(f, lane.k, frame, 48000, out);
        lg_play(lane.k, 0);
        run(f, lane.k, frame, 48000, out);
        lg_seek(lane.k, 3840 * 4);
        lg_play(lane.k, 1);
        const size_t start = size_t(frame);
        run(f, lane.k, frame, 48000 * 2, out);
        const double startBurst = burst(out, start, size_t(frame), start, start + 24000);
        CHECK(startBurst <= 6, "play start burst %.2f dB", startBurst);
        // Odd block sizes, a preset change while playing, back to the default.
        CHECK(lg_render_front_practice(f, 0.6f, 0, 0, 0), "default");
        run(f, lane.k, frame, 48000, out, 333);
        run(f, lane.k, frame, 48000, out, 4096);
        run(f, lane.k, frame, 48000, out, 64);
        CHECK(renderAllocations == 0, "%u allocations while rendering", renderAllocations.load());
        std::printf("render_front: no click: on %+.2f, seek %+.2f, off %+.2f, play start %+.2f (worst of 8 set-ups %+.2f) dB (≤ +6; the kernel alone clicks %+.1f dB at that seek); 0 allocations\n",
                    onBurst, seekBurst, offBurst, startBurst, worstStart, kernelSeek);
        lg_render_front_destroy(f);
    }

    // MARK: The click on the heard beats; the count-in at the loop seam.
    {
        std::vector<float> silence(size_t(Rate * 20), 0.f);
        LaneKernel lane(silence, 3840 * 2, true);   // a 2-bar loop (4 s at 120 BPM), silent
        LGRenderFront *f = lg_render_front_create(Rate, 4096);
        CHECK(lg_render_front_transport(f, 120, 0, 3840 * 2, 0) && lg_render_front_practice(f, 0.5f, 0, 1, 0), "click");
        std::vector<float> out;
        int64_t frame = 0;
        run(f, lane.k, frame, 48000 * 12, out);
        const auto clicks = onsets(out, 48000 * 2, size_t(frame), 0.02);
        CHECK(clicks.size() >= 8, "%zu clicks", clicks.size());
        const double spacing = double(clicks.back() - clicks.front()) / double(clicks.size() - 1);
        CHECK(std::fabs(spacing - 48000) <= Block, "clicks every %.1f frames at 0.5 (want 48000)", spacing);
        // Accents on bar starts: the louder high click every 4th.
        int accents = 0;
        for (size_t at : clicks) {
            int crossings = 0;
            for (size_t i = at; i < at + 480; i++) if (out[2 * i] < 0 && out[2 * i + 2] >= 0) crossings++;
            if (crossings >= 15) accents++;   // 2093 Hz: ~20 rising crossings in 10 ms; 1046.5 Hz: ~10
        }
        CHECK(accents * 4 >= int(clicks.size()) - 4 && accents * 4 <= int(clicks.size()) + 4, "%d accents in %zu clicks", accents, clicks.size());
        CHECK(renderAllocations == 0, "allocations with the click");
        // Count-in before each pass: armed exactly at the seam, once per pass.
        CHECK(lg_render_front_transport(f, 120, 0, 3840 * 2, 1) && lg_render_front_practice(f, 0.75f, 0, 0, 0), "count-in");
        int passes = 0;
        bool counting = false;
        double tickAtCount = -1;
        for (int i = 0; i < 48000 * 30 / Block; i++) {
            run(f, lane.k, frame, Block, out);
            const bool now = lg_countremaining(lane.k) > 0;
            if (now && !counting) { passes++; tickAtCount = lg_tick(lane.k); CHECK(std::fabs(tickAtCount - 3840 * 2) <= 2, "counting in at tick %.2f (seam 7680)", tickAtCount); }
            counting = now;
        }
        CHECK(passes >= 2, "%d count-ins", passes);
        CHECK(renderAllocations == 0, "allocations with the count-in");
        std::printf("render_front: clicks every %.1f frames at 0.5 with %d accents; %d count-ins, each at the seam\n", spacing, accents, passes);
        lg_render_front_destroy(f);
    }

    // MARK: Gain, then idle again; the cost of the front.
    {
        LGKernel *reference = songKernel(true), *k = songKernel(true);
        LGRenderFront *f = lg_render_front_create(Rate, 4096);
        std::vector<float> a, b;
        int64_t fa = 0, fb = 0;
        CHECK(lg_render_front_gain(f, -INFINITY), "mute");
        run(nullptr, reference, fa, 24000, a);
        run(f, k, fb, 24000, b);
        float tail = 0;
        for (size_t i = b.size() - 2000; i < b.size(); i++) tail = std::max(tail, std::fabs(b[i]));
        CHECK(tail == 0, "muted (%g)", double(tail));
        CHECK(lg_render_front_gain(f, 0), "as is");
        run(nullptr, reference, fa, 24000, a);
        run(f, k, fb, 24000, b);
        a.clear(); b.clear();
        run(nullptr, reference, fa, 48000, a);
        run(f, k, fb, 48000, b);
        size_t firstDifference = 0;
        while (firstDifference < a.size() && a[firstDifference] == b[firstDifference]) firstDifference++;
        CHECK(kernel61::identical(a, b), "after the gain returns to 0 dB the front is bit-identical again (first difference at %zu of %zu: %g vs %g)",
              firstDifference, a.size(), firstDifference < a.size() ? double(a[firstDifference]) : 0.0, firstDifference < b.size() ? double(b[firstDifference]) : 0.0);
        // Cost: the kernel alone and through the stretch, per 256-frame block.
        CHECK(lg_render_front_practice(f, 0.5f, 0, 0, 0), "practice");
        run(f, k, fb, 48000, b);
        std::vector<float> l(Block), r(Block);
        double plainMicros = 0, frontMicros = 0;
        const int blocks = 48000 * 10 / Block;
        for (int i = 0; i < blocks; i++) {
            auto t0 = std::chrono::steady_clock::now();
            lg_render_midi(reference, nullptr, 0, 0, l.data(), r.data(), Block);
            auto t1 = std::chrono::steady_clock::now();
            lg_render_front_render(f, k, nullptr, 0, 0, l.data(), r.data(), Block);
            auto t2 = std::chrono::steady_clock::now();
            plainMicros += std::chrono::duration<double, std::micro>(t1 - t0).count();
            frontMicros += std::chrono::duration<double, std::micro>(t2 - t1).count();
        }
        std::printf("render_front: per 256-frame block (5333 µs budget) kernel %.1f µs, through the stretch at 0.5 %.1f µs (host)\n", plainMicros / blocks, frontMicros / blocks);
        lg_render_front_destroy(f);
        lg_destroy(reference);
        lg_destroy(k);
    }
    CHECK(renderAllocations == 0, "allocations");
    std::printf("render_front: all checks passed\n");
}
