// 61 · Hosted slots, live = export (BUILD61_ARCHITECT §A3.2, §B1; group A).
// - Blocks of 64, 256, 1,000 and 4,096 frames give byte-identical output and identical events for every slot: the
//   sub-block grid is absolute (render frames), so every block size cuts the units' calls at the same frames.
//   The song plays two slots (L 37 and 1,000) next to built-in tracks, live MIDI arrives through the hub, the
//   keyboard bends a slot, a slot attaches during playback (heard at the loop seam) and another one detaches.
// - Synchronous (export-like: attach, then render on the same thread) equals threaded (a render thread like the
//   audio callback, the control thread attaching and starting it while it runs), from the start of the song on;
//   the render function is only ever called on the render thread.
#include "GrillaHosted.h"
#include "GrillaMIDI.h"
#include "hosted_common.hpp"
#include <atomic>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <memory>
#include <thread>

namespace {
constexpr double Rate = 48000;
constexpr int Start = 8192;   // the song starts on this frame in every block-size run

std::vector<LGNote> song() {
    std::vector<LGNote> notes;
    for (int tick = 0; tick < 3840; tick += 240) {
        notes.push_back({tick, 300, 48 + (tick / 240) % 12, 90, 0, -1, 0});        // built-in
        notes.push_back({tick + 13, 200, 60 + (tick / 240) % 7, 100, 1, -1, 0});   // slot A (L 37), off the grid
        notes.push_back({tick, 120, 36, 110, 2, (tick / 240) % 4, 1});             // slot B (L 1,000), pads
        notes.push_back({tick + 120, 200, 72 + (tick / 240) % 5, 80, 3, -1, 0});   // slot C, attached later
    }
    std::sort(notes.begin(), notes.end(), [](const LGNote &a, const LGNote &b) { return a.tick < b.tick; });
    return notes;
}

struct Run { std::vector<float> left, right; std::vector<std::vector<hostedtest::Received>> events; };

// Renders 5 s of a looped bar (2 s) after the start in blocks of `block` frames (one shorter block lands the start on
// frame `Start`). Plans by song frame: slot C attaches at 0.5 s (heard at the first seam), slot A detaches at 3.5 s.
Run blocks(int block) {
    LGKernel *k = lg_create(Rate);
    LGMIDIHub *hub = lg_midi_create();
    const auto notes = song();
    std::array<LGProjectTrack, 4> tracks{{{{0, 0, 1}, 2, 0, 0, 801}, {{-3, -0.5f, 1}, 2, 0, 1, 802}, {{-3, 0.5f, 1}, 2, 1, 9, 803}, {{-6, 0, 1}, 2, 0, 2, 804}}};
    assert(lg_submit_project(k, notes.data(), int(notes.size()), 120, 0, 3840, 1, 1, 1, tracks.data(), 4, -6, 0, 0));
    LGTrackDynamics dynamics[4] = {}; dynamics[0].sidechainDB = 6; dynamics[1].sidechainDB = 4; dynamics[1].reverbSend = 0.2f;
    assert(lg_dynamics(k, dynamics, 4, 1, -1) && lg_glue(k, 1));
    auto a = std::make_unique<hostedtest::Fake>(Rate, 37, hostedtest::Fake::Sine), b = std::make_unique<hostedtest::Fake>(Rate, 1000), c = std::make_unique<hostedtest::Fake>(Rate, 0, hostedtest::Fake::Sine);
    assert(lg_hosted_attach(k, 0, 802, 37, 0, hostedtest::render, a.get()) && lg_hosted_attach(k, 1, 803, 1000, 0, hostedtest::render, b.get()));
    lg_midi_configure_keyboard(hub, 256, 802, 1, 0);
    for (int i = 0; i < 6; i++) {   // live notes into slot A, pushed ahead with host time = render frame
        const uint8_t on[3] = {0x90, uint8_t(84 + i), 100}, off[3] = {0x80, uint8_t(84 + i), 0};
        assert(lg_midi_push(hub, 256, uint64_t(Start + 7000 + i * 31111), on, 3) && lg_midi_push(hub, 256, uint64_t(Start + 9000 + i * 31111), off, 3));
    }
    const int total = Start + 48000 * 5;
    Run run; run.left.resize(size_t(total)); run.right.resize(size_t(total));
    std::vector<float> l(static_cast<size_t>(block)), r(static_cast<size_t>(block));
    int at = 0;
    bool attachedC = false, detachedA = false, bent = false;
    // Control-thread calls are adopted at the next block start: every block size splits a block at each planned
    // frame, so the calls take effect on the same frames (the kernel's own processing never looks at block edges).
    const int planned[4] = {Start, Start + 24000, Start + 60000, Start + 168000};
    while (at < total) {
        int n = std::min(block, total - at);
        for (int frame : planned) if (at < frame && at + n > frame) n = frame - at;
        if (at == Start) { lg_seek(k, 0); lg_play(k, 1); }
        if (!attachedC && at >= Start + 24000) { assert(lg_hosted_attach(k, 2, 804, 0, 0, hostedtest::render, c.get())); attachedC = true; }
        if (!detachedA && at >= Start + 168000) { assert(lg_hosted_detach(k, 0)); detachedA = true; }
        if (!bent && at >= Start + 60000) { lg_pitch_bend(k, 802, 0.5f, 0.3f); bent = true; }
        lg_render_midi(k, hub, uint64_t(at), Rate, l.data(), r.data(), n);
        std::memcpy(run.left.data() + at, l.data(), sizeof(float) * size_t(n)); std::memcpy(run.right.data() + at, r.data(), sizeof(float) * size_t(n));
        at += n;
    }
    for (int s = 0; s < 3; s++) { LGHostedStats st{}; assert(lg_hosted_stats(k, s, &st) && st.dropped == 0 && st.failures == 0); }
    lg_destroy(k); lg_midi_destroy(hub);
    run.events = {a->received, b->received, c->received};
    return run;
}

bool sameEvents(const Run &x, const Run &y) {
    for (size_t s = 0; s < x.events.size(); s++) {
        if (x.events[s].size() != y.events[s].size()) return false;
        for (size_t i = 0; i < x.events[s].size(); i++) {
            const auto &p = x.events[s][i], &q = y.events[s][i];
            if (p.frame != q.frame || p.status != q.status || p.data1 != q.data1 || p.data2 != q.data2) return false;
        }
    }
    return true;
}

std::atomic<std::thread::id> renderThread{};
std::atomic<int> wrongThread{0};
std::array<std::atomic<int>, LG_HOSTED_SLOTS> slotCalls{};
int threadChecked(void *context, int32_t slot, const LGHostedTransport *t, const LGHostedEvent *events, int32_t count, float *left, float *right, int32_t frames) {
    if (std::this_thread::get_id() != renderThread.load()) wrongThread++;
    slotCalls[size_t(slot)]++;
    return hostedtest::render(context, slot, t, events, count, left, right, frames);
}

// The song (no live MIDI, no plans) from its start: synchronous, or with a render thread.
std::vector<float> fromStart(bool threaded) {
    LGKernel *k = lg_create(Rate);
    const auto notes = song();
    std::array<LGProjectTrack, 4> tracks{{{{0, 0, 1}, 2, 0, 0, 801}, {{-3, -0.5f, 1}, 2, 0, 1, 802}, {{-3, 0.5f, 1}, 2, 1, 9, 803}, {{-6, 0, 1}, 2, 0, 2, 804}}};
    assert(lg_submit_project(k, notes.data(), int(notes.size()), 120, 0, 3840, 1, 1, 1, tracks.data(), 4, -6, 0, 0));
    hostedtest::Fake a(Rate, 37, hostedtest::Fake::Sine), b(Rate, 1000);
    constexpr int frames = 256 * 562;   // about 3 s, whole blocks
    std::vector<float> out(frames), l(256), r(256);
    if (!threaded) {
        renderThread = std::this_thread::get_id();
        assert(lg_hosted_attach(k, 0, 802, 37, 0, threadChecked, &a) && lg_hosted_attach(k, 1, 803, 1000, 0, threadChecked, &b));
        for (int i = 0; i < 8; i++) lg_render(k, l.data(), r.data(), 256);   // export: the line fills, then the song
        lg_seek(k, 0); lg_play(k, 1);
        for (int at = 0; at < frames; at += 256) { lg_render(k, l.data(), r.data(), 256); std::memcpy(out.data() + at, l.data(), sizeof(float) * 256); }
    } else {
        std::atomic<bool> started{false}, done{false};
        std::thread audio([&] {
            renderThread = std::this_thread::get_id();
            int written = -1;
            for (int block = 0; block < 100000 && written < frames; block++) {
                const bool was = lg_playing(k) != 0;
                lg_render(k, l.data(), r.data(), 256);
                if (written < 0 && !was && lg_playing(k)) written = 0;   // the song started on this block's first frame
                if (written >= 0) { std::memcpy(out.data() + written, l.data(), sizeof(float) * 256); written += 256; }
                started = true;
            }
            done = true;
        });
        while (!started) std::this_thread::yield();
        for (auto &calls : slotCalls) calls = 0;
        assert(lg_hosted_attach(k, 0, 802, 37, 0, threadChecked, &a) && lg_hosted_attach(k, 1, 803, 1000, 0, threadChecked, &b));
        while (slotCalls[0] < 8 || slotCalls[1] < 8) std::this_thread::yield();   // both play, D's crossfade is over (1,024 > 480 frames)
        lg_seek(k, 0); lg_play(k, 1);
        audio.join();
        assert(done);
    }
    lg_destroy(k);
    return out;
}
}

int main() {
    const Run reference = blocks(256);
    float peak = 0; for (float x : reference.left) peak = std::max(peak, std::abs(x));
    assert(peak > 0.01f && reference.events[0].size() > 50 && reference.events[1].size() > 20 && reference.events[2].size() > 10);
    for (int size : {64, 1000, 4096, 333}) {
        const Run run = blocks(size);
        assert(run.left == reference.left && run.right == reference.right);
        assert(sameEvents(run, reference));
        std::printf("hosted_parity: blocks of %d = blocks of 256, byte for byte, same events (%zu, %zu, %zu)\n", size, run.events[0].size(), run.events[1].size(), run.events[2].size());
    }
    const auto sync = fromStart(false), threaded = fromStart(true);
    assert(std::memcmp(sync.data(), threaded.data(), sync.size() * sizeof(float)) == 0 && wrongThread == 0);
    std::printf("hosted_parity: synchronous (export) = threaded (live render thread) from the song's start, byte for byte; callbacks only on the render thread\n");
}
