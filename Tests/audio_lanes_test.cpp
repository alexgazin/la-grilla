// 60 · Audio lanes 2.0 (architect A1.3, B1): 8 lanes and 1,024 clips; a zero strip through
// lg_audio_submit2 equals lg_audio_submit byte for byte, also when other lanes take the strip path and
// when a mono lane is moved onto it by a 60 clip field; per-clip pan on a stereo lane, the stereo balance,
// the equal-power crossfade (power within +-0.1 dB, where a linear one dips 3 dB); the room and delay
// sends only when > 0 (the tempo delay's division and feedback); lane meters; validation.
#include "GrillaKernel.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

namespace {
constexpr double Rate = 48000;
struct Stereo { std::vector<float> l, r; };

Stereo play(LGKernel *k, int frames, int block = 256) {
    Stereo out{std::vector<float>(size_t(frames)), std::vector<float>(size_t(frames))};
    for (int at = 0; at < frames; at += block) { const int n = std::min(block, frames - at); lg_render(k, out.l.data() + at, out.r.data() + at, n); }
    return out;
}
bool same(const Stereo &a, const Stereo &b) {
    return a.l.size() == b.l.size() && std::memcmp(a.l.data(), b.l.data(), a.l.size() * sizeof(float)) == 0 && std::memcmp(a.r.data(), b.r.data(), a.r.size() * sizeof(float)) == 0;
}
LGKernel *kernel(double bpm = 120, int end = 15360, int loop = 0) {
    LGKernel *k = lg_create(Rate);
    const LGNote none[1] = {};
    assert(lg_submit(k, none, 0, bpm, 0, end, loop, 1));
    return k;
}
LGAudioLane lane(float gainDB, float pan) { LGAudioLane l{}; l.gainDB = gainDB; l.pan = pan; l.audible = 1; return l; }
LGAudioClip2 clip(int lane, double start, double end) { LGAudioClip2 c{}; c.lane = lane; c.startTick = start; c.endTick = end; return c; }

// The 54 reference layout and the same layout through lg_audio_submit2 with `change` applied.
Stereo reference(const std::vector<float> &take) {
    LGKernel *k = kernel();
    LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
    LGAudioClip clips[2] = {{0, 960, 960 + 3840, 0.01, -3, 0.05f, 0}, {1, 2000, 6000, 0, 0, 0, 0.2f}};
    LGTrackMix lanes[2] = {{-2, -0.4f, 1}, {1, 0.7f, 1}};
    LGAudioBuffer *buffers[2] = {buffer, buffer};
    assert(lg_audio_submit(k, clips, buffers, 2, lanes, 2) == 1);
    lg_audio_release(buffer);
    lg_seek(k, 0); lg_play(k, 1);
    const auto out = play(k, 48000 * 3);
    lg_destroy(k);
    return out;
}
template <class Change> Stereo wide(const std::vector<float> &take, Change change, int laneCount = 2) {
    LGKernel *k = kernel();
    LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
    std::vector<LGAudioClip2> clips = {clip(0, 960, 960 + 3840), clip(1, 2000, 6000)};
    clips[0].offsetSeconds = 0.01; clips[0].gainDB = -3; clips[0].fadeInSeconds = 0.05f; clips[1].fadeOutSeconds = 0.2f;
    std::vector<LGAudioLane> lanes = {lane(-2, -0.4f), lane(1, 0.7f)};
    lanes.resize(size_t(laneCount), lane(0, 0));
    lanes[1].compRatio = 1;   // ratio <= 1 is off
    change(k, clips, lanes);
    std::vector<LGAudioBuffer *> buffers(clips.size(), buffer);
    assert(lg_audio_submit2(k, clips.data(), buffers.data(), nullptr, int32_t(clips.size()), lanes.data(), int32_t(lanes.size())) == 1);
    lg_audio_release(buffer);
    lg_seek(k, 0); lg_play(k, 1);
    const auto out = play(k, 48000 * 3);
    lg_destroy(k);
    return out;
}
}

int main() {
    std::vector<float> take(48000 * 3);
    for (size_t i = 0; i < take.size(); i++) take[i] = float(std::sin(double(i) * 0.031) * 0.4);
    const auto base = reference(take);
    float peak = 0; for (float v : base.l) peak = std::fmax(peak, std::fabs(v));
    assert(peak > 0.05f);
    // A zero strip through lg_audio_submit2 is the 54 lane, byte for byte.
    assert(same(base, wide(take, [](LGKernel *, auto &, auto &) {})));
    // Still byte for byte when another lane takes the strip path (the 54 lanes keep their arithmetic there)...
    assert(same(base, wide(take, [](LGKernel *, auto &, auto &lanes) { lanes[2].saturation = 0.4f; lanes[2].highPassHz = 120; lanes[2].sendRoom = 0.3f; }, 3)));
    // ...and when a 60 clip field moves a mono lane onto the strip path with nothing switched on
    // (a clip pan, which a mono lane ignores).
    assert(same(base, wide(take, [](LGKernel *, auto &clips, auto &) { clips[0].pan = 0.3f; clips[1].pan = -1; })));
    // A switched-on stage changes the sound.
    assert(!same(base, wide(take, [](LGKernel *, auto &, auto &lanes) { lanes[0].highPassHz = 400; })));

    // The raised limits: 8 lanes and 1,024 clips through both entry points; 9 and 1,025 are refused.
    {
        LGKernel *k = lg_create(Rate);
        LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
        std::vector<LGAudioClip> clips(1025, LGAudioClip{0, 0, 100, 0, 0, 0, 0});
        std::vector<LGAudioBuffer *> buffers(1025, buffer);
        std::vector<LGTrackMix> mixes(9, LGTrackMix{0, 0, 1});
        for (int i = 0; i < 1025; i++) clips[size_t(i)].lane = i % 8;
        assert(lg_audio_submit(k, clips.data(), buffers.data(), 1024, mixes.data(), 8) == 1);
        assert(lg_audio_submit(k, clips.data(), buffers.data(), 1025, mixes.data(), 8) == 0 && lg_audio_submit(k, clips.data(), buffers.data(), 10, mixes.data(), 9) == 0);
        std::vector<LGAudioClip2> wideClips(1025);
        for (int i = 0; i < 1025; i++) { wideClips[size_t(i)] = clip(i % 8, (i / 8) * 100, (i / 8) * 100 + 100); wideClips[size_t(i)].pan = 0.5f; wideClips[size_t(i)].fadeShape = 1; }
        std::vector<LGAudioLane> lanes(9, lane(0, 0));
        for (auto &l : lanes) { l.stereo = 1; l.compRatio = 3; l.compThresholdDB = -20; l.compAttackMs = 5; l.compReleaseMs = 80; }
        assert(lg_audio_submit2(k, wideClips.data(), buffers.data(), nullptr, 1024, lanes.data(), 8) == 1);
        assert(lg_audio_submit2(k, wideClips.data(), buffers.data(), nullptr, 1025, lanes.data(), 8) == 0);
        assert(lg_audio_submit2(k, wideClips.data(), buffers.data(), nullptr, 8, lanes.data(), 9) == 0);
        // 1,024 clips over 8 strips play (every lane sounds) and stay finite.
        lg_submit(k, nullptr, 0, 120, 0, 15360 * 8, 0, 2);
        lg_seek(k, 0); lg_play(k, 1);
        const auto out = play(k, 48000);
        for (size_t i = 0; i < out.l.size(); i++) assert(std::isfinite(out.l[i]) && std::isfinite(out.r[i]));
        for (int l = 0; l < 8; l++) { LGLaneMeter m{}; assert(lg_audio_lane_meter(k, l, &m) == 1 && m.peakL > 0.01f && m.peakR > 0.01f); }
        // Validation: a strip value out of range, a clip field out of range, a buffer and a take, neither.
        const auto refused = [&](auto change) {
            auto c = wideClips; auto l = lanes;
            change(c, l);
            return lg_audio_submit2(k, c.data(), buffers.data(), nullptr, 8, l.data(), 8) == 0;
        };
        assert(refused([](auto &, auto &l) { l[0].highPassHz = 10; }));
        assert(refused([](auto &, auto &l) { l[1].compRatio = 50; }));
        assert(refused([](auto &, auto &l) { l[2].eq[0].kind = 1; l[2].eq[0].frequency = 1000; l[2].eq[0].q = 1; l[2].eq[0].gainDB = 30; }));
        assert(refused([](auto &, auto &l) { l[3].deessMaxDB = 6; l[3].deessHz = 500; }));
        assert(refused([](auto &, auto &l) { l[4].saturation = 1.5f; }));
        assert(refused([](auto &, auto &l) { l[5].sendRoom = -0.1f; }));
        assert(refused([](auto &, auto &l) { l[6].stereo = 2; }));
        assert(refused([](auto &c, auto &) { c[0].pan = 2; }));
        assert(refused([](auto &c, auto &) { c[1].fadeShape = 2; }));
        assert(refused([](auto &c, auto &) { c[2].adtCents = 60; }));
        assert(refused([](auto &c, auto &) { c[3].adtDelayMs = NAN; }));
        LGTakeFile *const fakeTakes[8] = {reinterpret_cast<LGTakeFile *>(buffer)};
        assert(lg_audio_submit2(k, wideClips.data(), buffers.data(), fakeTakes, 8, lanes.data(), 8) == 0);
        std::vector<LGAudioBuffer *> none(8, nullptr);
        assert(lg_audio_submit2(k, wideClips.data(), none.data(), nullptr, 8, lanes.data(), 8) == 0);
        assert(lg_audio_submit2(k, wideClips.data(), nullptr, nullptr, 8, lanes.data(), 8) == 0);
        LGLaneMeter meter{1, 1, 1, 1};
        assert(lg_audio_lane_meter(k, 8, &meter) == 0 && meter.peakL == 0 && lg_audio_lane_meter(k, -1, &meter) == 0 && lg_audio_lane_meter(nullptr, 0, &meter) == 0);
        assert(lg_send_delay(k, 2, 0.3f, 6000) == 0 && lg_send_delay(k, 0, 0.8f, 6000) == 0 && lg_send_delay(k, 1, 0.3f, 100) == 0 && lg_send_delay(k, 1, 0.3f, 6000) == 1);
        lg_audio_release(buffer);
        lg_destroy(k);
    }

    // Per-clip pan and the balance on a stereo lane (a constant take: the gains read off directly).
    std::vector<float> dc(48000 * 2, 0.5f);
    const auto stereoRun = [&](float clipPan, float lanePan, int stereo) {
        LGKernel *k = kernel();
        LGAudioBuffer *buffer = lg_audio_create(dc.data(), int32_t(dc.size()), 48000);
        LGAudioClip2 c = clip(0, 0, 3840); c.pan = clipPan;
        LGAudioLane l = lane(0, lanePan); l.stereo = stereo;
        assert(lg_audio_submit2(k, &c, &buffer, nullptr, 1, &l, 1) == 1);
        lg_audio_release(buffer);
        lg_seek(k, 0); lg_play(k, 1);
        const auto out = play(k, 24000);
        LGLaneMeter m{}; assert(lg_audio_lane_meter(k, 0, &m) == 1);
        lg_destroy(k);
        return std::make_pair(out, m);
    };
    {
        const auto [centre, mc] = stereoRun(0, 0, 1);
        const auto [left, ml] = stereoRun(-1, 0, 1);
        const auto [right, mr] = stereoRun(1, 0, 1);
        const auto [balanced, mb] = stereoRun(0, 0.5f, 1);
        const auto [mono, mm] = stereoRun(-1, 0, 0);
        const size_t at = 20000;
        assert(std::fabs(centre.l[at] - centre.r[at]) < 1e-7f && centre.l[at] > 0.1f);
        assert(std::fabs(left.l[at] - centre.l[at] * float(std::sqrt(2.0))) < 1e-5f && std::fabs(left.r[at]) < 1e-6f);
        assert(std::fabs(right.r[at] - centre.r[at] * float(std::sqrt(2.0))) < 1e-5f && std::fabs(right.l[at]) < 1e-6f);
        assert(std::fabs(balanced.l[at] - 0.5f * centre.l[at]) < 1e-6f && std::fabs(balanced.r[at] - centre.r[at]) < 1e-7f);
        assert(std::fabs(mono.l[at] - centre.l[at]) < 1e-7f && std::fabs(mono.r[at] - centre.r[at]) < 1e-7f);   // a mono lane ignores the clip pan
        assert(ml.peakL > 0.1f && ml.peakR < 1e-6f && mr.peakR > 0.1f && mr.peakL < 1e-6f && std::fabs(mc.peakL - mc.peakR) < 1e-6f);
        assert(mc.compGainDB == 0 && mc.deessGainDB == 0);
    }

    // Equal-power crossfade: clip A hard left fades out over exactly the 10 ms clip B (hard right) fades
    // in; L^2 + R^2 stays within 0.1 dB. The linear shape dips about 3 dB in the middle.
    const auto crossfade = [&](int shape) {
        LGKernel *k = kernel(187.5);   // 1 tick = 1/3000 s; 10 ms = 30 ticks
        LGAudioBuffer *buffer = lg_audio_create(dc.data(), int32_t(dc.size()), 48000);
        LGAudioClip2 c[2] = {clip(0, 0, 1530), clip(0, 1500, 3000)};
        c[0].pan = -1; c[0].fadeOutSeconds = 0.01f; c[0].fadeShape = shape;
        c[1].pan = 1; c[1].fadeInSeconds = 0.01f; c[1].fadeShape = shape; c[1].offsetSeconds = 0.5;
        LGAudioLane l = lane(0, 0); l.stereo = 1;
        LGAudioBuffer *buffers[2] = {buffer, buffer};
        assert(lg_audio_submit2(k, c, buffers, nullptr, 2, &l, 1) == 1);
        lg_audio_release(buffer);
        lg_seek(k, 0); lg_play(k, 1);
        const auto out = play(k, 48000);
        lg_destroy(k);
        // 1500 ticks = 0.5 s = frame 24000: the fade runs over frames 24000...24480.
        const double steady = double(out.l[23000]) * out.l[23000];
        double low = 1e9, high = -1e9;
        for (int i = 24000; i <= 24480; i++) {
            const double power = 10 * std::log10((double(out.l[size_t(i)]) * out.l[size_t(i)] + double(out.r[size_t(i)]) * out.r[size_t(i)]) / steady);
            low = std::min(low, power); high = std::max(high, power);
        }
        return std::make_pair(low, high);
    };
    {
        const auto [low, high] = crossfade(1);
        assert(low > -0.1 && high < 0.1);
        const auto [linearLow, linearHigh] = crossfade(0);
        assert(linearLow < -2.5 && linearHigh < 0.1);
        std::printf("audio_lanes: equal-power crossfade power %.3f...%.3f dB (linear %.2f dB)\n", low, high, linearLow);
    }

    // Sends: zero sends leave the lane dry (= no send at all); the room adds a tail after the clip; the
    // tempo delay repeats a click a dotted eighth (or a quarter) later, with its feedback.
    std::vector<float> click(48000, 0.f); click[100] = 0.6f;
    const auto sendRun = [&](float room, float delay, int division, float feedback) {
        LGKernel *k = kernel();
        LGAudioBuffer *buffer = lg_audio_create(click.data(), int32_t(click.size()), 48000);
        LGAudioClip2 c = clip(0, 0, 1920); c.fadeShape = 1;
        LGAudioLane l = lane(0, 0); l.sendRoom = room; l.sendDelay = delay;
        if (division >= 0) assert(lg_send_delay(k, division, feedback, 12000) == 1);
        assert(lg_audio_submit2(k, &c, &buffer, nullptr, 1, &l, 1) == 1);
        lg_audio_release(buffer);
        lg_seek(k, 0); lg_play(k, 1);
        const auto out = play(k, 48000 * 2);
        lg_destroy(k);
        return out;
    };
    {
        const auto dry = sendRun(0, 0, -1, 0), zero = sendRun(0, 0, 0, 0.5f), room = sendRun(0.4f, 0, -1, 0);
        assert(same(dry, zero) && !same(dry, room));
        // The click (frame 100 of the take) at 120 BPM: a dotted eighth is 0.375 s = 18000 frames.
        const auto echo = sendRun(0, 0.5f, 0, 0.5f), quarter = sendRun(0, 0.5f, 1, 0);
        const auto loudest = [](const std::vector<float> &x, int from, int to) { int best = from; for (int i = from; i < to; i++) if (std::fabs(x[size_t(i)]) > std::fabs(x[size_t(best)])) best = i; return best; };
        const int direct = loudest(dry.l, 0, 2000);
        assert(std::abs(direct - 100) <= 2);
        const int first = loudest(echo.l, 10000, 30000), second = loudest(echo.l, 30000, 46000), single = loudest(quarter.l, 10000, 30000);
        assert(std::abs(first - (direct + 18000)) <= 3 && std::abs(second - (direct + 36000)) <= 3 && std::abs(single - (direct + 24000)) <= 3);
        assert(std::fabs(echo.l[size_t(second)]) < std::fabs(echo.l[size_t(first)]) && std::fabs(echo.l[size_t(second)]) > 0.2f * std::fabs(echo.l[size_t(first)]));
        float tail = 0; for (int i = 40000; i < 47000; i++) tail = std::max(tail, std::fabs(quarter.l[size_t(i)]));
        assert(tail < 1e-4f);   // no feedback: a single repeat
        float roomTail = 0; for (int i = 20000; i < 40000; i++) roomTail = std::max(roomTail, std::fabs(room.l[size_t(i)]));
        assert(roomTail > 1e-4f);
        for (int i = 2000; i < 17000; i++) assert(echo.l[size_t(i)] == dry.l[size_t(i)]);   // before the repeat: the dry lane
    }
    // Live tune wired into the strip (group T's LiveTune.hpp, when merged): a 30-cent-sharp A4 comes out
    // at A4 within 5 cents in robot mode; a click through the tuned lane lands on the dry lane's frame
    // (the lane reads the tune's 480 frames early); set then cleared is the untuned lane byte for byte.
    {
        const auto tuneRun = [&](const std::vector<float> &samples, int mode) {   // 0 dry, 1 tuned, 2 tuned then cleared
            LGKernel *k = kernel();
            LGAudioBuffer *buffer = lg_audio_create(samples.data(), int32_t(samples.size()), 48000);
            LGAudioClip2 c = clip(0, 0, 3840);
            LGAudioLane l = lane(0, 0);
            assert(lg_audio_submit2(k, &c, &buffer, nullptr, 1, &l, 1) == 1);
            lg_audio_release(buffer);
            LGLiveTune tune{}; tune.enabled = 1; tune.applyOnPlayback = 1; tune.pitchClassMask = 1 << 9; tune.retuneMs = 0; tune.minHz = 100; tune.maxHz = 1000; tune.mix = 1; tune.referenceHz = 440;
            if (mode >= 1) {
#if __has_include("LiveTune.hpp")
                assert(lg_audio_tune(k, 0, &tune) == 1 && lg_tune_latency(k, 0) == 480);
#else
                assert(lg_audio_tune(k, 0, &tune) == 0 && lg_tune_latency(k, 0) == 0);
#endif
            }
            if (mode == 2) assert(lg_audio_tune(k, 0, nullptr) == 1 && lg_tune_latency(k, 0) == 0);
            lg_seek(k, 0); lg_play(k, 1);
            const auto out = play(k, 48000 * 2);
            lg_destroy(k);
            return out;
        };
        std::vector<float> sharp(48000 * 2);
        for (size_t i = 0; i < sharp.size(); i++) sharp[i] = float(0.3 * std::sin(2 * 3.14159265358979323846 * 440 * std::exp2(30.0 / 1200) * double(i) / 48000));
        std::vector<float> clicks(48000 * 2, 0.f);
        for (size_t i = 6000; i < clicks.size(); i += 9600) clicks[i] = 0.5f;
        const auto plain = tuneRun(sharp, 0), cleared = tuneRun(sharp, 2);
        assert(same(plain, cleared));
#if __has_include("LiveTune.hpp")
        const auto tuned = tuneRun(sharp, 1);
        std::vector<double> crossings;
        for (size_t i = 48000; i + 1 < 90000; i++) if (tuned.l[i] <= 0 && tuned.l[i + 1] > 0) crossings.push_back(double(i) + tuned.l[i] / (tuned.l[i] - tuned.l[i + 1]));
        const double hz = double(crossings.size() - 1) * 48000 / (crossings.back() - crossings.front()), cents = 1200 * std::log2(hz / 440);
        assert(std::fabs(cents) <= 5);
        const auto dryClicks = tuneRun(clicks, 0), tunedClicks = tuneRun(clicks, 1);
        const auto loudest = [](const std::vector<float> &x, size_t from, size_t to) { size_t best = from; for (size_t i = from; i < to; i++) if (std::fabs(x[i]) > std::fabs(x[best])) best = i; return best; };
        for (size_t at = 6000 + 9600; at + 4800 < 96000; at += 9600) assert(loudest(tunedClicks.l, at - 4000, at + 4000) == loudest(dryClicks.l, at - 4000, at + 4000));
        std::printf("audio_lanes: live tune wired: a 30-cent-sharp A4 comes out %.2f cents from A4; clicks stay on the dry lane's frames (480 frames read ahead)\n", cents);
#else
        std::puts("audio_lanes: live tune not merged yet (LiveTune.hpp, group T): an enabled tune is refused and every lane stays untuned");
#endif
    }
    std::puts("audio_lanes: zero strip = lg_audio_submit byte for byte (alone, beside strip lanes, and moved onto the strip path); 8 lanes and 1,024 clips; clip pan, balance, equal-power crossfade; sends only when > 0, tempo delay a dotted eighth / quarter with feedback; meters; validation");
}
