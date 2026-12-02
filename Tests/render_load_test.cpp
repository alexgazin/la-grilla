// 60 · Latency lab hooks (architect A4, B1): render-load counters and their reset; the low-latency flag
// leaves the output bit-identical (on or off); the latency probe plays the exact lg_probe_signal at its
// level after the master chain, stamped with the frame and host time of each probe's first sample; pad
// hits from lg_pad_at are stamped with the touch's and the trigger's host times, newest first.
#include "GrillaKernel.h"
#include "GrillaStream.h"
#include "GrillaTake.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

namespace {
constexpr double Rate = 48000;
std::vector<float> song(int lowLatency) {
    LGKernel *k = lg_create(Rate);
    std::vector<LGNote> notes;
    for (int i = 0; i < 16; i++) notes.push_back({i * 240, 200, 48 + (i * 5) % 24, 90, i % 2, i % 2 ? i % 16 : -1, i % 2});
    assert(lg_submit(k, notes.data(), int(notes.size()), 120, 0, 3840, 1, 1));
    std::vector<float> take(48000, 0.f); for (size_t i = 0; i < take.size(); i++) take[i] = float(0.3 * std::sin(double(i) * 0.05));
    LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
    LGAudioClip2 clip{}; clip.startTick = 0; clip.endTick = 1920; clip.adtCents = 10; clip.fadeShape = 1;
    LGAudioLane lane{}; lane.audible = 1; lane.compRatio = 3; lane.compThresholdDB = -20; lane.compAttackMs = 5; lane.compReleaseMs = 50; lane.sendRoom = 0.2f; lane.sendDelay = 0.2f;
    assert(lg_audio_submit2(k, &clip, &buffer, nullptr, 1, &lane, 1) == 1);
    lg_audio_release(buffer);
    assert(lg_take_stream_config(k, 48, 16384, 4096) == 1 && lg_stream_start(k, 0) == 1);
    assert(lg_low_latency(k, lowLatency) == 1);
    lg_seek(k, 0); lg_play(k, 1);
    std::vector<float> out(48000 * 3 * 2), l(128), r(128);
    for (size_t at = 0; at < out.size() / 2; at += 128) { lg_render(k, l.data(), r.data(), 128); for (int i = 0; i < 128; i++) { out[2 * (at + size_t(i))] = l[size_t(i)]; out[2 * (at + size_t(i)) + 1] = r[size_t(i)]; } }
    lg_destroy(k);
    return out;
}
}

int main() {
    // Render load: one count per block, the last block's frames, ratios, reset.
    LGKernel *k = lg_create(Rate);
    std::vector<float> l(4096), r(4096);
    for (int i = 0; i < 50; i++) lg_render(k, l.data(), r.data(), 256);
    LGRenderLoad load{};
    assert(lg_render_load(k, &load, 0) == 1 && load.blocks == 50 && load.lastFrames == 256 && load.meanRatio > 0 && load.worstRatio >= load.meanRatio && load.overBudget + load.nearMiss <= 50);
    assert(lg_render_load(k, &load, 1) == 1 && load.blocks == 50);
    lg_render(k, l.data(), r.data(), 64);
    assert(lg_render_load(k, &load, 0) == 1 && load.blocks == 1 && load.lastFrames == 64);
    LGRenderLoad untouched{7, 7, 7, 7, 7, 7};
    assert(lg_render_load(nullptr, &untouched, 0) == 0 && untouched.blocks == 0 && lg_render_load(k, &load, 2) == 0);

    // The probe: exact signal, level and stamps (frame and host time of each probe's first sample).
    assert(lg_probe_signal(LG_PROBE_CHIRP, Rate, nullptr, 0) == 1920 && lg_probe_signal(LG_PROBE_CLICK, Rate, nullptr, 0) == 96);
    assert(lg_probe_signal(LG_PROBE_CHIRP, 44100, nullptr, 0) == 1764 && lg_probe_signal(2, Rate, nullptr, 0) == 0);
    std::vector<float> chirp(1920), click(96);
    assert(lg_probe_signal(LG_PROBE_CHIRP, Rate, chirp.data(), 1000) == 0);
    assert(lg_probe_signal(LG_PROBE_CHIRP, Rate, chirp.data(), 1920) == 1920 && lg_probe_signal(LG_PROBE_CLICK, Rate, click.data(), 96) == 96);
    float chirpPeak = 0; for (float v : chirp) chirpPeak = std::max(chirpPeak, std::fabs(v));
    assert(chirp[0] == 0 && chirpPeak <= 1 && chirpPeak > 0.99f && click[48] == 1 && std::fabs(click[0]) < 1e-6f);
    // Zero crossings rise from about 200 Hz to about 8 kHz.
    int early = 0, late = 0; for (int i = 241; i < 480; i++) early += (chirp[size_t(i - 1)] < 0) != (chirp[size_t(i)] < 0); for (int i = 1681; i < 1920; i++) late += (chirp[size_t(i - 1)] < 0) != (chirp[size_t(i)] < 0);
    assert(early < 10 && late > 50);
    const uint64_t frameBefore = lg_clock(k);
    assert(lg_latency_probe(k, LG_PROBE_CHIRP, -12, 3, 9600) == 1);
    LGProbeStamps stamps{};
    assert(lg_latency_probe_read(k, &stamps) == 1 && stamps.count == 3 && stamps.done == 0);
    const uint64_t host = 1000000000ull; const double ticks = 1e9;
    std::vector<float> out;
    for (int b = 0; b < 160; b++) { lg_render_midi(k, nullptr, host + uint64_t(double(b) * 256 / Rate * ticks), ticks, l.data(), r.data(), 256); out.insert(out.end(), l.begin(), l.begin() + 256); }
    assert(lg_latency_probe_read(k, &stamps) == 1 && stamps.done == 3);
    const float level = std::pow(10.f, -12.f / 20);
    for (int p = 0; p < 3; p++) {
        assert(stamps.frame[p] == frameBefore + uint64_t(p) * 9600);
        const uint64_t f = stamps.frame[p] - frameBefore;
        assert(stamps.hostTime[p] == host + uint64_t(double(f / 256) * 256 / Rate * ticks) + uint64_t(double(f % 256) * (ticks / Rate)));
        for (int i = 0; i < 1920; i++) assert(out[size_t(f) + size_t(i)] == chirp[size_t(i)] * level);
    }
    for (size_t i = 3 * 9600; i < out.size(); i++) assert(out[i] == 0);
    assert(lg_latency_probe(k, LG_PROBE_CLICK, -6, 0, 0) == 1);   // 0 repeats cancels
    lg_render(k, l.data(), r.data(), 256);
    assert(lg_latency_probe_read(k, &stamps) == 1 && stamps.count == 0 && stamps.done == 0);

    // Touch stamps: the hit sounds at the next block; the trigger's host time and frame are stamped.
    const uint64_t frameAt = lg_clock(k);
    const uint32_t hitsBefore = lg_pad_hits(k, 3);
    assert(lg_pad_at(k, 3, 100, 777) == 1 && lg_pad_at(k, 16, 100, 1) == 0);
    lg_render_midi(k, nullptr, host * 3, ticks, l.data(), r.data(), 256);
    assert(lg_pad_at(k, 5, 90, 888) == 1);
    lg_render_midi(k, nullptr, host * 4, ticks, l.data(), r.data(), 256);
    LGTouchStamp touches[8] = {};
    assert(lg_touch_stamps(k, touches, 8) == 2);
    assert(touches[0].pad == 5 && touches[0].touchHostTime == 888 && touches[0].triggerHostTime == host * 4 && touches[0].triggerFrame == frameAt + 256);
    assert(touches[1].pad == 3 && touches[1].touchHostTime == 777 && touches[1].triggerHostTime == host * 3 && touches[1].triggerFrame == frameAt);
    assert(lg_touch_stamps(k, touches, 1) == 1 && touches[0].pad == 5 && lg_pad_hits(k, 3) == hitsBefore + 1);
    lg_destroy(k);

    // The low-latency flag changes nothing in the output.
    const auto off = song(0), on = song(1);
    float peak = 0; for (float v : off) peak = std::max(peak, std::fabs(v));
    assert(peak > 0.01f && std::memcmp(off.data(), on.data(), off.size() * sizeof(float)) == 0);
    std::puts("render_load: counters, last frames and reset; probe = lg_probe_signal x level at stamped frames and host times; 0 repeats cancels; touch stamps newest first with trigger host time and frame; low latency bit-identical");
}
