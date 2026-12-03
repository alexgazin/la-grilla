// 61 · The room's tempo trim and the transport sample (BUILD61_ARCHITECT §A2.6, §B1; group A).
// - A trim of exactly 1 is accepted and renders bit-identically; 0.998…1.002 is accepted, anything else refused.
// - A ±0.2 % trim re-bases at the next block without a tick jump: every block advances 256 × 0.04 × trim ticks.
// - Notes follow the trimmed tempo (a hosted note lands at the trimmed frame, the slot sees bpm × trim), and so do
//   audio clips (a click 0.5 s into a take sounds 0.5 s / 1.002 after the start).
// - The transport sample names the host time of the last block, the tick it started on and whether it played.
#include "GrillaHosted.h"
#include "hosted_common.hpp"
#include "kernel61_common.hpp"
#include <cmath>
#include <cstdio>
#include <limits>

namespace {
constexpr double Rate = 48000, TicksPerFrame = 120.0 * 960 / 60 / Rate;   // 0.04
}

int main() {
    // Trim 1 is bit-identical (set once or again and again); out-of-range ratios are refused.
    const auto plain = kernel61::render(nullptr);
    const auto trimmed = kernel61::render([](LGKernel *k) { assert(lg_tempo_trim(k, 1.0) == 1 && lg_tempo_trim(k, 1.0) == 1); });
    assert(kernel61::identical(plain, trimmed));
    assert(!lg_tempo_trim(nullptr, 1.0));
    {
        LGKernel *k = lg_create(Rate);
        for (double ok : {0.998, 0.999, 1.0, 1.0015, 1.002}) assert(lg_tempo_trim(k, ok) == 1);
        for (double bad : {0.997, 0.9979, 1.0021, 1.01, 0.0, -1.0, std::numeric_limits<double>::quiet_NaN(), std::numeric_limits<double>::infinity()}) assert(lg_tempo_trim(k, bad) == 0);
        lg_destroy(k);
    }

    // The transport sample at block start.
    {
        LGKernel *k = lg_create(Rate);
        const auto notes = kernel61::song();
        assert(lg_submit(k, notes.data(), int(notes.size()), 120, 0, 4 * 3840, 1, 1));
        LGTransportSample sample{};
        assert(lg_transport_sample(k, &sample) == 1 && sample.playing == 0 && sample.hostTime == 0);
        lg_seek(k, 0);
        lg_play(k, 1);
        float l[256], r[256];
        uint64_t host = 1000000;
        for (int block = 0; block < 20; block++) { lg_render_midi(k, nullptr, host, 24000000, l, r, 256); host += 128000; }
        assert(lg_transport_sample(k, &sample) == 1);
        assert(sample.hostTime == host - 128000 && sample.playing == 1);
        const double expected = 19 * 256 * TicksPerFrame;   // the tick the 20th block started on
        assert(sample.tick > expected - 1 && sample.tick < expected + 1);
        lg_destroy(k);
    }

    // ±0.2 % re-bases without a jump; a hosted note after the change lands at the trimmed frame; the slot's bpm.
    for (double trim : {1.002, 0.998}) {
        LGKernel *k = lg_create(Rate);
        std::vector<LGNote> notes{{512, 240, 60, 100, 1, -1, 0}, {1920, 240, 62, 100, 1, -1, 0}};
        assert(lg_submit(k, notes.data(), 2, 120, 0, 4 * 3840, 0, 1));
        const uint64_t ids[2] = {1, 2};
        hostedtest::Fake fake(Rate);
        assert(lg_hosted_tracks(k, ids, 2) && lg_hosted_attach(k, 0, 2, 0, 0, hostedtest::render, &fake));
        std::vector<float> l(256), r(256);
        for (int i = 0; i < 8; i++) lg_render(k, l.data(), r.data(), 256);
        lg_seek(k, 0); lg_play(k, 1);
        const int64_t start = int64_t(lg_clock(k));
        double last = 0; int64_t trimmedAt = -1; double tickAtTrim = 0;
        for (int block = 0; block < 600; block++) {
            if (block == 100) { assert(lg_tempo_trim(k, trim)); trimmedAt = int64_t(lg_clock(k)); tickAtTrim = lg_tick(k); }
            if (block == 500) assert(lg_tempo_trim(k, 1.0));
            lg_render(k, l.data(), r.data(), 256);
            // lg_tick is the block's last frame; the first frame of the block of a change still ends the previous
            // frame's step at the old rate, the other 255 run at the new one: no jump, no lost or doubled frame.
            const double now = block >= 100 && block < 500 ? trim : 1.0, before = block - 1 >= 100 && block - 1 < 500 ? trim : 1.0;
            const double tick = lg_tick(k), step = tick - last, want = TicksPerFrame * (before + 255 * now);
            if (block > 0) assert(std::abs(step - want) < 1e-9);
            last = tick;
        }
        // The first note (tick 512, frame 12,800) before the change (block 100: tick 1,024), the second (1,920) after it.
        int64_t first = -1, second = -1;
        for (const auto &e : fake.received) { if (e.status == 0x90 && e.data1 == 60) first = e.frame; if (e.status == 0x90 && e.data1 == 62) second = e.frame; }
        // The block of the change starts one old-rate frame after the tick read before it.
        const double secondFrame = double(trimmedAt) + (1920 - tickAtTrim - TicksPerFrame) / (TicksPerFrame * trim);
        assert(first == start + 12800 && std::abs(double(second) - secondFrame) <= 1.0 && std::abs(double(second - start) - 48000) > 40);
        bool sawTrim = false;
        for (const auto &t : fake.transports) if (t.playing && std::abs(t.bpm - 120 * trim) < 1e-9) sawTrim = true;
        assert(sawTrim);
        lg_destroy(k);
        std::printf("tempo_trim: %.3f re-based without a jump (block steps exact to 1e-9), the next note at frame %lld (trimmed %.1f), bpm %.3f to the slot\n",
                    trim, (long long)(second - start), secondFrame - double(start), 120 * trim);
    }

    // Audio clips follow the trimmed tempo: a click 0.5 s into a take, from the song's start.
    {
        const auto clickAt = [](double trim) {
            LGKernel *k = lg_create(Rate);
            assert(lg_submit(k, nullptr, 0, 120, 0, 4 * 3840, 0, 1));
            std::vector<float> take(48000 * 2, 0.f); take[24000] = 0.5f;
            LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
            const LGTrackMix lane = {0, 0, 1};
            const LGAudioClip clip = {0, 0, 3840, 0, 0, 0, 0};
            assert(buffer && lg_audio_submit(k, &clip, &buffer, 1, &lane, 1) && lg_tempo_trim(k, trim));
            std::vector<float> out, l(256), r(256);
            lg_render(k, l.data(), r.data(), 256);
            lg_seek(k, 0); lg_play(k, 1);
            for (int i = 0; i < 200; i++) { lg_render(k, l.data(), r.data(), 256); out.insert(out.end(), l.begin(), l.end()); }
            lg_audio_release(buffer); lg_destroy(k);
            return hostedtest::onset(out, 0, 1e-3f);
        };
        const int64_t plainClick = clickAt(1.0), fast = clickAt(1.002), slow = clickAt(0.998);
        assert(plainClick == 24000 && std::abs(double(fast) - 24000 / 1.002) <= 1.0 && std::abs(double(slow) - 24000 / 0.998) <= 1.0);
        std::printf("tempo_trim: an audio clip's click at frame %lld plain, %lld at 1.002, %lld at 0.998\n", (long long)plainClick, (long long)fast, (long long)slow);
    }
    std::printf("tempo_trim: trim 1 bit-identical; out-of-range refused; transport sample at the block start\n");
}
