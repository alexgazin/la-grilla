// 60 · The monitor ring (architect A1.4, B1): the input callback pushes, the render callback plays the
// input through the armed lane's strip.
// - RT safety: pushing and rendering never allocate.
// - Cushion: input pushed before each render plays in the same block; when the order flips, one underrun
//   adds a block of cushion, which goes again after 2 s without being needed; a stalled reader skips ahead.
// - Punch: the lane's playback crossfades to the input centred on punchIn (the output crosses zero on
//   that tick's frame, within 1) and back centred on punchOut; outside, playback only; inside, input only.
// - hearLane, monitoring while stopped, the strip on the input, stereo input on a stereo lane.
#include "GrillaKernel.h"
#include <algorithm>
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <new>
#include <vector>

static bool counting = false;
static std::atomic<unsigned> allocations{0};
[[gnu::noinline]] void *operator new(std::size_t size) { if (counting) allocations++; if (void *p = std::malloc(size ? size : 1)) return p; throw std::bad_alloc(); }
[[gnu::noinline]] void *operator new[](std::size_t size) { return ::operator new(size); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

namespace {
constexpr double Rate = 48000, Pi = 3.14159265358979323846;
constexpr int Block = 256;
// 187.5 BPM: 1/16 tick per frame, so tick T sounds at frame 16 T exactly.
LGKernel *kernel(int channels = 1) {
    LGKernel *k = lg_create(Rate);
    const LGNote none[1] = {};
    assert(lg_submit(k, none, 0, 187.5, 0, 491520, 0, 1));
    assert(lg_monitor_config(k, channels, 8192) == 1);
    return k;
}
LGMonitorRoute route(int lane, int punchIn = -1, int punchOut = -1, int hear = 0) {
    LGMonitorRoute r{}; r.lane = lane; r.enabled = 1; r.gainDB = 0; r.punchIn = punchIn; r.punchOut = punchOut; r.crossfadeMs = 10; r.hearLane = hear;
    return r;
}
// One cycle: the input block (a function of the absolute input frame) and the render, in either order.
struct Rig {
    LGKernel *k; uint64_t input = 0;
    explicit Rig(LGKernel *kernel) : k(kernel) {}
    std::vector<float> l, r;
    template <class Signal> void cycle(Signal signal, bool pushFirst, int channels = 1) {
        float a[Block], b[Block];
        for (int i = 0; i < Block; i++) { a[i] = signal(input + uint64_t(i), 0); b[i] = signal(input + uint64_t(i), 1); }
        const float *planes[2] = {a, b};
        float outL[Block], outR[Block];
        counting = true;
        if (pushFirst) assert(lg_monitor_push(k, planes, uint32_t(channels), Block, 1000 + input) == Block);
        lg_render(k, outL, outR, Block);
        if (!pushFirst) assert(lg_monitor_push(k, planes, uint32_t(channels), Block, 1000 + input) == Block);
        counting = false;
        input += Block;
        l.insert(l.end(), outL, outL + Block); r.insert(r.end(), outR, outR + Block);
    }
};
}

int main() {
    // Monitoring while stopped, a lane outside the layout (dry, centred): an impulse comes out on its own
    // frame while the input is pushed before each render; the cushion is 0.
    {
        Rig rig(kernel());
        const auto r = route(3);
        assert(lg_monitor_route(rig.k, &r) == 1);
        const auto impulse = [](uint64_t n, int) { return n % 9600 == 4321 ? 0.5f : 0.f; };
        for (int c = 0; c < 200; c++) rig.cycle(impulse, true);
        LGMonitorStats stats{}; assert(lg_monitor_stats(rig.k, &stats) == 1);
        assert(stats.cushionFrames == 0 && stats.underruns == 0 && stats.overruns == 0 && std::fabs(stats.latencyMs - 1000.0f * Block / 48000) < 0.01f);
        for (uint64_t at = 4321 + 9600; at < rig.l.size(); at += 9600) assert(std::fabs(rig.l[size_t(at)] - 0.5f * 0.70710678f * 0.708f) < 1e-4f && std::fabs(rig.l[size_t(at) - 1]) < 1e-7f);
        // The order flips (the render now runs before the push): one underrun, a block of cushion, the
        // impulse two blocks late...
        for (int c = 0; c < 20; c++) rig.cycle(impulse, false);
        assert(lg_monitor_stats(rig.k, &stats) == 1 && stats.underruns == 1 && stats.cushionFrames == Block);
        const size_t flipped = rig.l.size();
        // ...and 2 s later the cushion goes (the previous input was always there): one block late.
        for (int c = 0; c < 600; c++) rig.cycle(impulse, false);
        assert(lg_monitor_stats(rig.k, &stats) == 1 && stats.underruns == 1 && stats.cushionFrames == 0);
        size_t late = 0;
        for (size_t at = rig.l.size() - 9600 * 3; at < rig.l.size(); at++) if (std::fabs(rig.l[at]) > 0.1f) { late = at; break; }
        assert(late > 0 && (late - 4321) % 9600 == Block);
        assert(flipped > 0);
        // A stalled input then a burst: the reader skips ahead (an overrun) instead of falling behind.
        float none[Block] = {}; const float *planes[1] = {none};
        float outL[Block], outR[Block];
        for (int i = 0; i < 6; i++) assert(lg_monitor_push(rig.k, planes, 1, Block, 5) == Block);
        lg_render(rig.k, outL, outR, Block);
        assert(lg_monitor_stats(rig.k, &stats) == 1 && stats.overruns == 1);
        assert(allocations == 0);
        lg_destroy(rig.k);
    }

    // Punch: the lane plays +0.25 (its old comp), the input is -0.25. Playback before punchIn, input
    // between, playback after; the crossfades are centred on the ticks, so the output crosses zero there.
    std::vector<float> dc(48000 * 4, 0.25f);
    const auto punchRun = [&](int punchIn, int punchOut, int hear, float input) {
        Rig rig(kernel());
        LGAudioBuffer *buffer = lg_audio_create(dc.data(), int32_t(dc.size()), 48000);
        LGAudioClip2 clip{}; clip.lane = 0; clip.startTick = 0; clip.endTick = 3000 * 3;
        LGAudioLane lane{}; lane.audible = 1;
        assert(lg_audio_submit2(rig.k, &clip, &buffer, nullptr, 1, &lane, 1) == 1);
        lg_audio_release(buffer);
        const auto r = route(0, punchIn, punchOut, hear);
        assert(lg_monitor_route(rig.k, &r) == 1);
        lg_seek(rig.k, 0); lg_play(rig.k, 1);
        for (int c = 0; c < 48000 * 2 / Block; c++) rig.cycle([input](uint64_t, int) { return input; }, true);
        lg_destroy(rig.k);
        return rig.l;
    };
    {
        const float level = 0.25f * 0.70710678f * 0.708f;
        const auto out = punchRun(960, 1920, 0, -0.25f);
        const auto crossing = [&](size_t from, size_t to) { for (size_t i = from; i < to; i++) if ((out[i] >= 0) != (out[i + 1] >= 0) || out[i] == 0) return i; return size_t(0); };
        const size_t in = crossing(14000, 17000), back = crossing(29000, 32000);
        assert(in + 1 >= 960 * 16 && in <= 960 * 16 + 1 && back + 1 >= 1920 * 16 && back <= 1920 * 16 + 1);
        assert(std::fabs(out[size_t(960 * 16)]) < 1e-6f && std::fabs(out[size_t(1920 * 16)]) < 1e-6f);
        // 10 ms = 480 frames, centred: playback until 240 frames before, input from 240 frames after.
        for (size_t i = 4000; i < 960 * 16 - 240; i++) assert(std::fabs(out[i] - level) < 1e-5f);
        for (size_t i = 960 * 16 + 240; i < 1920 * 16 - 240; i++) assert(std::fabs(out[i] + level) < 1e-5f);
        for (size_t i = 1920 * 16 + 240; i < 1920 * 16 + 10000; i++) assert(std::fabs(out[i] - level) < 1e-5f);
        // Equal power: the weights at the crossfade's quarter point.
        const double u = 0.25, expected = 0.25 * 0.70710678 * 0.708 * (std::cos(0.5 * Pi * u) - std::sin(0.5 * Pi * u));
        assert(std::fabs(out[size_t(960 * 16 - 120)] - expected) < 1e-4);
        // No punch: the input all the time; with hearLane the playback too.
        const auto alone = punchRun(-1, -1, 0, 0.1f), both = punchRun(-1, -1, 1, 0.1f);
        assert(std::fabs(alone[20000] - 0.1f * 0.70710678f * 0.708f) < 1e-5f && std::fabs(both[20000] - 0.35f * 0.70710678f * 0.708f) < 1e-5f);
        // punchOut -1: the input to the end.
        const auto open = punchRun(960, -1, 0, -0.25f);
        assert(std::fabs(open[40000] + level) < 1e-5f);
    }

    // The input runs through the lane's strip: a high-pass removes a DC input the dry lane passes.
    for (float highPass : {0.f, 100.f}) {
        Rig rig(kernel());
        LGAudioLane lane{}; lane.audible = 1; lane.highPassHz = highPass;
        assert(lg_audio_submit2(rig.k, nullptr, nullptr, nullptr, 0, &lane, 1) == 1);
        const auto r = route(0);
        assert(lg_monitor_route(rig.k, &r) == 1);
        for (int c = 0; c < 400; c++) rig.cycle([](uint64_t, int) { return 0.3f; }, true);
        float tail = 0; for (size_t i = rig.l.size() - 4800; i < rig.l.size(); i++) tail = std::max(tail, std::fabs(rig.l[i]));
        assert(highPass > 0 ? tail < 1e-4f : std::fabs(tail - 0.3f * 0.70710678f * 0.708f) < 1e-5f);
        // Disabled (or NULL): the input is not heard.
        assert(lg_monitor_route(rig.k, nullptr) == 1);
        rig.l.clear();
        for (int c = 0; c < 20; c++) rig.cycle([](uint64_t, int) { return 0.3f; }, true);
        for (float v : rig.l) assert(v == 0);
        lg_destroy(rig.k);
    }

    // A stereo input on a stereo lane keeps its sides.
    {
        Rig rig(kernel(2));
        LGAudioLane lane{}; lane.audible = 1; lane.stereo = 1;
        assert(lg_audio_submit2(rig.k, nullptr, nullptr, nullptr, 0, &lane, 1) == 1);
        const auto r = route(0);
        assert(lg_monitor_route(rig.k, &r) == 1);
        for (int c = 0; c < 40; c++) rig.cycle([](uint64_t, int channel) { return channel == 0 ? 0.2f : -0.1f; }, true, 2);
        assert(std::fabs(rig.l[5000] - 0.2f * 0.708f) < 1e-5f && std::fabs(rig.r[5000] + 0.1f * 0.708f) < 1e-5f);
        lg_destroy(rig.k);
    }
    assert(allocations == 0);
    std::puts("monitor: input plays on its own frame (cushion 0); an order flip costs one underrun and a block of cushion, gone after 2 s; a stall skips ahead; punch crossfades centred on the ticks (zero crossing within 1 frame), playback outside, input inside; hearLane; monitoring while stopped; the strip on the input; stereo sides; 0 allocations");
}
