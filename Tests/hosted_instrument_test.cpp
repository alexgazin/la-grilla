// 61 · Hosted instrument slots (BUILD61_ARCHITECT §A3.2, §B1; group A). A fake synth (hosted_common.hpp) behind
// the render callback proves:
// - the contract of step 0: no slot = D 0 and bit-identical, never-attached slots released, invalid attaches refused;
// - note-ons land at the exact frame across sub-block and block boundaries (blocks of 100 frames); note-offs come
//   from the durations; the transport is the sub-block's first frame (sampleTime 128n, bpm, beat, playing, changed);
// - live MIDI goes through as it is (sustain pedal included); pads arrive as GM notes on channel 10;
// - stop and panic send all notes off (live notes and the pedal too); seek and the loop seam end sequenced notes
//   and keep a held live note; a track bend and a mono track's note curve become pitch bend, modulation CC1;
// - queue overflow is counted, never a crash; failed or broken calls are silent and counted; an idle unit sleeps
//   and wakes on the next note; detach releases, and the slot can be attached again.
#include "GrillaHosted.h"
#include "GrillaMIDI.h"
#include "hosted_common.hpp"
#include "kernel61_common.hpp"
#include <cmath>
#include <cstdio>

namespace {
constexpr double Rate = 48000;
int silent(void *, int32_t, const LGHostedTransport *, const LGHostedEvent *, int32_t, float *left, float *right, int32_t frames) {
    for (int i = 0; i < frames; i++) { left[i] = 0; right[i] = 0; }
    return 1;
}
int broken(void *, int32_t, const LGHostedTransport *, const LGHostedEvent *, int32_t, float *left, float *right, int32_t frames) {
    for (int i = 0; i < frames; i++) { left[i] = std::nanf(""); right[i] = 1; }
    return 1;
}

int64_t frameOf(const hostedtest::Fake &fake, uint8_t status, uint8_t data1) {
    for (const auto &e : fake.received) if (e.status == status && e.data1 == data1) return e.frame;
    return -1;
}

// A kernel, a MIDI hub whose host clock is the render frame, and a fake on slot 0 playing track 1.
struct Rig {
    LGKernel *k = lg_create(Rate);
    LGMIDIHub *hub = lg_midi_create();
    hostedtest::Fake fake{Rate, 0, hostedtest::Fake::Sine};
    std::vector<float> l = std::vector<float>(4096), r = std::vector<float>(4096);
    int64_t playStart = -1;
    Rig(const std::vector<LGNote> &notes, int endTick = 4 * 3840, bool loop = false) {
        assert(k && hub && lg_submit(k, notes.data(), int(notes.size()), 120, 0, endTick, loop ? 1 : 0, 1));
        const uint64_t ids[4] = {31, 32, 33, 34};
        assert(lg_hosted_tracks(k, ids, 4) && lg_hosted_attach(k, 0, 32, 0, 0, hostedtest::render, &fake));
        lg_midi_configure(hub, 256, 1, 0, 65535);
        run(2048, 256);   // stopped: the line fills and the slot starts
    }
    ~Rig() { lg_destroy(k); lg_midi_destroy(hub); }
    int64_t now() const { return int64_t(lg_clock(k)); }
    void run(int frames, int block) {
        for (int at = 0; at < frames; at += block) { const int n = std::min(block, frames - at); lg_render_midi(k, hub, uint64_t(now()), Rate, l.data(), r.data(), n); }
    }
    void play() { lg_seek(k, 0); lg_play(k, 1); playStart = now(); }
    void push(int64_t frame, uint8_t a, uint8_t b, uint8_t c) { const uint8_t bytes[3] = {a, b, c}; assert(lg_midi_push(hub, 256, uint64_t(frame), bytes, 3)); }
    const hostedtest::Received *find(uint8_t status, uint8_t data1, int64_t from = 0) const {
        for (const auto &e : fake.received) if (e.status == status && e.data1 == data1 && e.frame >= from) return &e;
        return nullptr;
    }
    LGHostedStats stats(int slot = 0) const { LGHostedStats s{}; assert(lg_hosted_stats(k, slot, &s)); return s; }
};
}

int main() {
    // Step 0's contract.
    {
        LGKernel *k = lg_create(Rate);
        assert(k && lg_hosted_compensation(k) == 0);
        for (int slot = 0; slot < LG_HOSTED_SLOTS; slot++) assert(lg_hosted_released(k, slot) == 1);
        assert(!lg_hosted_released(k, -1) && !lg_hosted_released(k, LG_HOSTED_SLOTS));
        assert(!lg_hosted_attach(k, -1, 7, 0, 0, silent, nullptr) && !lg_hosted_attach(k, LG_HOSTED_SLOTS, 7, 0, 0, silent, nullptr));
        assert(!lg_hosted_attach(k, 0, 0, 0, 0, silent, nullptr));                                // no track identity
        assert(!lg_hosted_attach(k, 0, 7, LG_HOSTED_MAX_LATENCY + 1, 0, silent, nullptr));        // latency out of range
        assert(!lg_hosted_attach(k, 0, 7, -1, 0, silent, nullptr) && !lg_hosted_attach(k, 0, 7, 0, -1, silent, nullptr));
        assert(!lg_hosted_attach(k, 0, 7, 0, 0, nullptr, nullptr));                               // no render function
        assert(!lg_hosted_detach(k, 0) && !lg_hosted_detach(k, 9));                              // nothing attached
        const uint64_t nine[9] = {}; assert(!lg_hosted_tracks(k, nine, 9) && !lg_hosted_tracks(k, nullptr, 1) && lg_hosted_tracks(k, nullptr, 0));
        LGHostedStats stats{}; stats.calls = 9;
        assert(lg_hosted_stats(k, 0, &stats) == 1 && stats.calls == 0 && stats.failures == 0);
        assert(!lg_hosted_stats(k, 4, &stats) && !lg_hosted_stats(k, 0, nullptr));
        // One slot per track; a busy slot refuses; a slot attached again after it was released.
        assert(lg_hosted_attach(k, 0, 7, 10, 0, silent, nullptr) && lg_hosted_compensation(k) == 138);
        assert(!lg_hosted_attach(k, 0, 8, 0, 0, silent, nullptr) && !lg_hosted_attach(k, 1, 7, 0, 0, silent, nullptr));
        assert(lg_hosted_attach(k, 1, 8, 300, 0, silent, nullptr) && lg_hosted_compensation(k) == 428 && !lg_hosted_released(k, 1));
        assert(lg_hosted_detach(k, 1) && lg_hosted_released(k, 1) && lg_hosted_compensation(k) == 138);   // never adopted: at once
        assert(lg_hosted_attach(k, 1, 8, 0, 0, silent, nullptr));
        lg_destroy(k);
        const auto plain = kernel61::render(nullptr);
        const auto asked = kernel61::render([](LGKernel *kernel) { assert(lg_hosted_compensation(kernel) == 0); (void)lg_hosted_detach(kernel, 0); });
        assert(kernel61::peak(plain) > 0.01f && kernel61::identical(plain, asked));
    }

    // Note-ons at the exact frame across sub-blocks (blocks of 100 frames); offs from the durations; the transport.
    {
        // At 120 BPM and 48 kHz a tick is 25 frames: ticks 5, 6, 10, 11, 21, 26, 51, 52 straddle 128-frame boundaries.
        const int ticks[8] = {5, 6, 10, 11, 21, 26, 51, 52};
        std::vector<LGNote> notes;
        for (int i = 0; i < 8; i++) notes.push_back({ticks[i], 240 + 24 * i, 60 + i, 70 + i, 1, -1, 0});
        notes.push_back({0, 960, 40, 100, 0, -1, 0});   // track 0 keeps its built-in voice
        Rig rig(notes);
        rig.play();
        rig.run(48000, 100);
        for (int i = 0; i < 8; i++) {
            const auto *on = rig.find(0x90, uint8_t(60 + i)), *off = rig.find(0x80, uint8_t(60 + i));
            assert(on && off && on->data2 == 70 + i);
            assert(on->frame == rig.playStart + 25 * ticks[i]);
            assert(off->frame - on->frame == (240 + 24 * i) * 25);
        }
        assert(rig.fake.count(0x90) == 8 && rig.fake.count(0x80) == 8 && rig.fake.contiguous);
        // The transport of each sub-block: sampleTime 128n; after the start: playing, 120 BPM, beat at its first frame.
        int afterStart = 0, flagged = 0;
        for (const auto &t : rig.fake.transports) {
            assert(t.sampleTime % 128 == 0 && t.bpm == 120 && t.loopStartBeat == 0 && t.loopEndBeat == 16 && t.looping == 0);
            if (t.sampleTime < rig.playStart) { assert(t.playing == 0); continue; }
            assert(t.playing == 1 && std::abs(t.beat - double(t.sampleTime - rig.playStart) * 2 / Rate) < 1e-9);
            if (afterStart++ == 0) assert(t.changed == 1);
            flagged += t.changed;
        }
        assert(afterStart > 90 && flagged == 1 && rig.fake.transports.front().changed == 1 && rig.stats().sleeps > 0);   // asleep after the last note
        const auto s = rig.stats();
        assert(s.calls == uint64_t(rig.fake.calls) && s.events == 16 && s.dropped == 0 && s.failures == 0 && s.worstMicroseconds < 100000);
        std::printf("hosted_instrument: 8 note-ons at their exact frames across sub-blocks (blocks of 100), offs from durations, %d sub-block transports\n", afterStart);
    }

    // Live MIDI as it is, with the sustain pedal; stop sends all notes off (live notes and the pedal too).
    {
        std::vector<LGNote> notes{{0, 7680, 48, 90, 1, -1, 0}};   // a long sequenced note
        Rig rig(notes);
        rig.play();
        const int64_t t0 = rig.now();
        rig.push(t0 + 100, 0x90, 64, 110); rig.push(t0 + 300, 0xB0, 64, 127); rig.push(t0 + 500, 0x80, 64, 0);
        rig.run(2048, 256);
        const auto *on = rig.find(0x90, 64), *pedal = rig.find(0xB0, 64), *off = rig.find(0x80, 64);
        assert(on && pedal && off && on->frame == t0 + 100 && pedal->frame == t0 + 300 && off->frame == t0 + 500 && on->data2 == 110 && pedal->data2 == 127);
        assert(rig.fake.held() == 2);   // the sequenced note and the live note under the pedal
        lg_play(rig.k, 0);
        const int64_t stop = rig.now();
        rig.run(512, 256);
        assert(rig.fake.held() == 0 && rig.find(0xB0, 123, stop) && rig.find(0xB0, 64, stop)->data2 == 0 && rig.find(0x80, 48, stop)->frame == stop);
        std::printf("hosted_instrument: live MIDI and the pedal pass as they are; stop releases the live, sustained and sequenced notes\n");
    }

    // Panic, seek and the loop seam.
    {
        std::vector<LGNote> notes{{0, 3840, 50, 90, 1, -1, 0}};
        Rig rig(notes, 3840, true);   // a one-bar loop: the seam every 96,000 frames
        rig.play();
        rig.run(4096, 256);
        const int64_t held = rig.now();
        rig.push(held + 10, 0x90, 70, 100);   // a live note held across the seam
        rig.run(1024, 256);
        // A preview on the hosted track (0.65 s) half a second before the seam ends at the seam.
        rig.run(int(96000 - 24000 - (rig.now() - rig.playStart)), 256);
        lg_note_preview(rig.k, 72, 1, 0);
        rig.run(48000, 256);
        const int64_t seam = rig.playStart + 96000;
        const auto *previewOn = rig.find(0x90, 72), *previewOff = rig.find(0x80, 72);
        assert(previewOn && previewOff && previewOff->frame == seam && previewOff->frame - previewOn->frame < 31200);
        assert(rig.find(0x80, 50, seam - 1)->frame == seam && rig.find(0x90, 50, seam)->frame == seam);   // the bar's note again
        assert(!rig.find(0x80, 70) && rig.fake.held() == 2);   // the live note survives the seam
        // A seek into the middle of the bar: the sequenced note ends there and starts again for what is left of it.
        lg_seek(rig.k, 1920);
        const int64_t seek = rig.now();
        rig.run(512, 256);
        assert(rig.find(0x80, 50, seek)->frame == seek && rig.find(0x90, 50, seek)->frame == seek && !rig.find(0x80, 70));
        const auto *again = rig.find(0x80, 50, seek + 1);
        rig.run(48000, 256);
        again = rig.find(0x80, 50, seek + 1);
        assert(again && again->frame == seek + 1920 * 25);   // the remaining half bar
        lg_panic(rig.k);
        const int64_t panic = rig.now();
        rig.run(512, 256);
        assert(rig.fake.held() == 0 && rig.find(0x80, 70, panic) && rig.find(0xB0, 123, panic));
        std::printf("hosted_instrument: the loop seam ends sequenced notes and previews and keeps a live note; seek re-triggers what is left; panic ends everything\n");
    }

    // Pads as GM notes on channel 10 (song pads and live pad hits); overflow counted; a failed call is silent.
    {
        std::vector<LGNote> notes;
        for (int pad = 0; pad < 16; pad++) notes.push_back({pad * 240, 120, 36, 100, 1, pad, 1});
        for (int i = 0; i < 600; i++) notes.push_back({3840, 120, 30 + i % 90, 90, 1, -1, 0});   // 600 notes on one frame
        notes.push_back({7680, 120, 125, 90, 1, -1, 0});
        std::sort(notes.begin(), notes.end(), [](const LGNote &a, const LGNote &b) { return a.tick < b.tick; });
        Rig rig(notes);
        rig.play();
        rig.run(4 * 3840 * 25 + 4096, 256);
        constexpr int gm[16] = {36, 38, 42, 46, 39, 37, 45, 47, 50, 49, 51, 54, 56, 75, 70, 82};
        for (int pad = 0; pad < 16; pad++) { const auto *hit = rig.find(0x99, uint8_t(gm[pad])); assert(hit && hit->frame == rig.playStart + pad * 240 * 25); }
        assert(lg_pad_hits(rig.k, 0) >= 1);
        const auto s = rig.stats();
        assert(s.dropped > 0 && rig.find(0x90, 125) && rig.find(0x90, 125)->frame == rig.playStart + 7680 * 25);   // later notes play
        lg_pad(rig.k, 3, 90);
        const int64_t hit = rig.now();
        rig.run(512, 256);
        assert(rig.find(0x99, 46, hit) && rig.find(0x99, 46, hit)->frame == hit);
        rig.fake.failNext = 3;
        const auto before = rig.stats();
        rig.run(1024, 256);
        assert(rig.stats().failures == before.failures + 3);
        std::printf("hosted_instrument: pads arrive as GM notes on channel 10; %llu events dropped on a 600-note frame, later notes still play; failed calls counted\n",
                    (unsigned long long)s.dropped);
    }

    // Project tracks (live): the slot follows its track's identity; the keyboard bend becomes pitch bend and CC1; a
    // mono track's note curve bends it; non-finite output counts as a failure; an idle unit sleeps and wakes.
    {
        LGKernel *k = lg_create(Rate);
        hostedtest::Fake fake{Rate, 0, hostedtest::Fake::Sine};
        std::vector<LGNote> notes{{0, 1920, 60, 90, 1, -1, 0}, {3840, 1920, 62, 90, 1, -1, 0}};
        std::array<LGProjectTrack, 2> tracks{{{{0, 0, 1}, 2, 0, 0, 501}, {{0, 0, 1}, 2, 3, 2, 502}}};
        assert(lg_submit_project(k, notes.data(), 2, 120, 0, 4 * 3840, 0, 1, 1, tracks.data(), 2, 0, 0, 0));
        std::array<LGTrackExpression, 2> expression{}; expression[1].mono = 1;
        assert(lg_track_expression(k, expression.data(), 2));
        const LGCurvePoint points[2] = {{0, 0, 0}, {0.1f, -100, 0}};
        const LGNoteCurve curve{1, 3840, 62, 0, 2, 0, 0, 0};
        assert(lg_note_curves(k, &curve, 1, points, 2, 1));
        assert(lg_hosted_attach(k, 2, 502, 0, 0, hostedtest::render, &fake));
        std::vector<float> l(256), r(256);
        for (int i = 0; i < 8; i++) lg_render(k, l.data(), r.data(), 256);
        lg_seek(k, 0); lg_play(k, 1);
        const int64_t start = int64_t(lg_clock(k));
        lg_pitch_bend(k, 502, 1.0f, 0.5f);
        for (int i = 0; i < 40; i++) lg_render(k, l.data(), r.data(), 256);
        bool bent = false, modulated = false;
        for (const auto &e : fake.received) {
            if (e.status == 0xE0 && (e.data1 | (e.data2 << 7)) == 12288) bent = true;
            if (e.status == 0xB0 && e.data1 == 1 && e.data2 == 64) modulated = true;
        }
        assert(bent && modulated && fake.count(0x90, 60) == 1);
        lg_pitch_bend(k, 502, 0, 0);
        for (int i = 0; i < 400; i++) lg_render(k, l.data(), r.data(), 256);   // past the second note's curve
        int curveBend = -1; int64_t curveAt = -1;
        for (const auto &e : fake.received) if (e.status == 0xE0 && e.frame > start + 96000) { curveBend = e.data1 | (e.data2 << 7); curveAt = e.frame; }
        assert(fake.count(0x90, 62) == 1 && curveBend == 4096 && curveAt >= start + 96000 + 4800 && curveAt <= start + 96000 + 4800 + 64);
        // An idle unit sleeps (silent for 2,048 frames, nothing held) and wakes for the next note at its frame.
        lg_play(k, 0);
        for (int i = 0; i < 64; i++) lg_render(k, l.data(), r.data(), 256);
        LGHostedStats s{}; assert(lg_hosted_stats(k, 2, &s));
        const int64_t calls = fake.calls;
        for (int i = 0; i < 16; i++) lg_render(k, l.data(), r.data(), 256);
        assert(s.sleeps > 0 && fake.calls == calls);
        lg_note_preview_track(k, 77, 502);
        const int64_t woken = int64_t(lg_clock(k));
        for (int i = 0; i < 4; i++) lg_render(k, l.data(), r.data(), 256);
        assert(fake.calls > calls && frameOf(fake, 0x90, 77) == woken);
        // Detach: released within the 10 ms fade (and a block); a broken unit's NaNs are silenced and counted.
        assert(lg_hosted_detach(k, 2) && !lg_hosted_released(k, 2));
        for (int i = 0; i < 3; i++) lg_render(k, l.data(), r.data(), 256);
        assert(lg_hosted_released(k, 2));
        const int64_t frozen = fake.calls;
        for (int i = 0; i < 4; i++) lg_render(k, l.data(), r.data(), 256);
        assert(fake.calls == frozen);
        assert(lg_hosted_attach(k, 2, 502, 0, 0, broken, nullptr));
        for (int i = 0; i < 4; i++) lg_render(k, l.data(), r.data(), 256);   // the line fills (128 frames) and it starts
        lg_note_preview_track(k, 60, 502);
        for (int i = 0; i < 16; i++) { lg_render(k, l.data(), r.data(), 256); for (int f = 0; f < 256; f++) assert(std::isfinite(l[size_t(f)]) && std::isfinite(r[size_t(f)])); }
        assert(lg_hosted_stats(k, 2, &s) && s.failures > 0 && s.failures == s.calls);
        lg_destroy(k);
        std::printf("hosted_instrument: project identities; bend 12288 and CC1 64 from the keyboard, bend 4096 from a mono note curve; idle sleep and wake; detach released; NaNs silenced\n");
    }
}
