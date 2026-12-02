// 61 · Hosted slots on the render thread (BUILD61_ARCHITECT §A3.2, §B1; group A). With the operator-new hook of
// render_stress_test: 4 slots (latencies 0, 64, 300 and 1,000) on 4 project tracks next to 4 built-in tracks, dense
// 16ths, live MIDI into a slot, the keyboard bend: 0 allocations while rendering; every slot is called exactly once
// per 128 render frames (bounded work: never more than the sub-blocks a block ends), with blocks of 256 and 333;
// nothing dropped, nothing failed. A detach while playing is released within the 10 ms fade and the slot is never
// called again; with every slot detached D returns to 0 at the stop and the kernel leaves the hosted branches.
#include "GrillaHosted.h"
#include "GrillaMIDI.h"
#include "hosted_common.hpp"
#include <atomic>
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <new>

static thread_local bool insideRender = false;
static std::atomic<unsigned> renderAllocations{0};
[[gnu::noinline]] void *operator new(std::size_t size) { if (insideRender) renderAllocations++; if (auto *p = std::malloc(size ? size : 1)) return p; throw std::bad_alloc(); }
[[gnu::noinline]] void *operator new[](std::size_t size) { return ::operator new(size); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

namespace {
constexpr double Rate = 48000;
int64_t callsInRender = 0, callsOutside = 0;
int counted(void *context, int32_t slot, const LGHostedTransport *t, const LGHostedEvent *events, int32_t count, float *left, float *right, int32_t frames) {
    (insideRender ? callsInRender : callsOutside)++;
    assert(frames == LG_HOSTED_SUBBLOCK && count >= 0 && count <= LG_HOSTED_EVENTS);
    return hostedtest::render(context, slot, t, events, count, left, right, frames);
}
}

int main() {
    LGKernel *k = lg_create(Rate);
    LGMIDIHub *hub = lg_midi_create();
    std::vector<LGNote> notes;
    for (int t = 0; t < 8; t++) for (int tick = 0; tick < 4 * 3840; tick += 240) {
        const bool drum = t == 1 || t == 5;
        notes.push_back({tick, 200, 48 + (tick / 240 + t * 5) % 36, 80 + t, t, drum ? (tick / 240) % 16 : -1, drum ? 1 : t % 4 == 2 ? 2 : 0});
    }
    std::sort(notes.begin(), notes.end(), [](const LGNote &a, const LGNote &b) { return a.tick < b.tick; });
    std::array<LGProjectTrack, 8> tracks{};
    for (int t = 0; t < 8; t++) tracks[size_t(t)] = {{-12, float(t % 3 - 1) * 0.4f, 1}, 2, t == 1 || t == 5 ? 1 : 0, t, uint64_t(700 + t)};
    assert(lg_submit_project(k, notes.data(), int(notes.size()), 120, 0, 4 * 3840, 1, 1, 1, tracks.data(), 8, -6, 0, 0));
    LGTrackDynamics dynamics[8] = {}; dynamics[4].sidechainDB = 6; dynamics[6].reverbSend = 0.3f;
    assert(lg_dynamics(k, dynamics, 8, 1, -1));
    const int latency[4] = {0, 64, 300, 1000};
    std::vector<std::unique_ptr<hostedtest::Fake>> fakes;
    for (int s = 0; s < 4; s++) {
        fakes.push_back(std::make_unique<hostedtest::Fake>(Rate, latency[s], hostedtest::Fake::Sine));
        assert(lg_hosted_attach(k, s, uint64_t(704 + s), latency[s], 4800, counted, fakes.back().get()));
    }
    assert(lg_hosted_compensation(k) == 1128);
    lg_midi_configure_keyboard(hub, 256, 706, 6, 0);
    std::vector<float> l(4096), r(4096);
    for (int i = 0; i < 16; i++) lg_render_midi(k, hub, lg_clock(k), Rate, l.data(), r.data(), 256);   // stopped: fill, start
    lg_seek(k, 0); lg_play(k, 1);
    std::array<int64_t, 4> before{};
    for (int s = 0; s < 4; s++) before[size_t(s)] = fakes[size_t(s)]->calls;
    const uint64_t played = lg_clock(k);
    callsOutside = 0;   // from here on every call must come from inside a render
    int64_t frames = 0, worstPerBlock = 0;
    for (int block = 0; block < 2000; block++) {
        const int n = block < 1000 ? 256 : 333;
        if (block % 50 == 10) { const uint8_t on[3] = {0x90, uint8_t(60 + block % 12), 100}, off[3] = {0x80, uint8_t(60 + block % 12), 0}; lg_midi_push(hub, 256, lg_clock(k) + 100, on, 3); lg_midi_push(hub, 256, lg_clock(k) + 4000, off, 3); }
        if (block % 200 == 0) lg_pitch_bend(k, 706, float(block % 400 ? 1 : 0), 0.25f);
        const int64_t callsBefore = callsInRender;
        insideRender = true;
        lg_render_midi(k, hub, lg_clock(k), Rate, l.data(), r.data(), n);
        insideRender = false;
        worstPerBlock = std::max(worstPerBlock, callsInRender - callsBefore);
        assert(callsInRender - callsBefore <= 4 * ((n + 127) / 128));
        for (int f = 0; f < n; f++) assert(std::isfinite(l[size_t(f)]) && std::abs(l[size_t(f)]) <= 0.98f);
        frames += n;
    }
    if (renderAllocations != 0) std::fprintf(stderr, "allocations %u\n", renderAllocations.load());
    assert(renderAllocations == 0 && callsOutside == 0);
    // Exactly one call per 128 frames per slot (none sleeps: every slot has notes all the time).
    const int64_t subBlocks = int64_t((played + uint64_t(frames)) / 128 - played / 128);
    for (int s = 0; s < 4; s++) {
        LGHostedStats st{}; assert(lg_hosted_stats(k, s, &st));
        assert(fakes[size_t(s)]->calls - before[size_t(s)] == subBlocks && fakes[size_t(s)]->contiguous);
        if (!(st.dropped == 0 && st.failures == 0 && st.events > 150 && fakes[size_t(s)]->count(0x90) + fakes[size_t(s)]->count(0x99) > 90)) std::fprintf(stderr, "slot %d dropped %llu failures %llu events %llu ons %d\n", s, (unsigned long long)st.dropped, (unsigned long long)st.failures, (unsigned long long)st.events, fakes[size_t(s)]->count(0x90));
        assert(st.dropped == 0 && st.failures == 0 && st.events > 150 && fakes[size_t(s)]->count(0x90) + fakes[size_t(s)]->count(0x99) > 90);
    }
    assert(fakes[2]->count(0xE0) > 0 && fakes[2]->count(0x90, 60 + 10 % 12) > 0);   // the keyboard bend and live notes
    // Detach slot 1 while playing: released within the fade (and a block); never called again; nothing allocated.
    assert(lg_hosted_detach(k, 1) == 1 && lg_hosted_compensation(k) == 1128);
    int blocks = 0;
    insideRender = true;
    while (!lg_hosted_released(k, 1) && blocks < 16) { lg_render_midi(k, hub, lg_clock(k), Rate, l.data(), r.data(), 256); blocks++; }
    insideRender = false;
    assert(lg_hosted_released(k, 1) && blocks <= 2);
    const int64_t frozen = fakes[1]->calls;
    insideRender = true;
    for (int i = 0; i < 100; i++) lg_render_midi(k, hub, lg_clock(k), Rate, l.data(), r.data(), 256);
    insideRender = false;
    assert(fakes[1]->calls == frozen && fakes[1]->held() == 0 && renderAllocations == 0);
    // Detach the rest; the stop is a safe point: D fades to 0 and the hosted branches end.
    for (int s : {0, 2, 3}) assert(lg_hosted_detach(k, s) == 1);
    assert(lg_hosted_compensation(k) == 0);
    lg_play(k, 0);
    insideRender = true;
    for (int i = 0; i < 8; i++) lg_render_midi(k, hub, lg_clock(k), Rate, l.data(), r.data(), 256);
    insideRender = false;
    for (int s = 0; s < 4; s++) assert(lg_hosted_released(k, s));
    assert(renderAllocations == 0);
    lg_destroy(k); lg_midi_destroy(hub);
    std::printf("hosted_rt: 4 slots (L 0/64/300/1000) + 4 built-in tracks, %lld frames in blocks of 256 and 333: 0 allocations, %lld calls per slot (one per 128 frames, at most %lld per block for 4 slots), detach released in %d block(s)\n",
                (long long)frames, (long long)subBlocks, (long long)worstPerBlock, blocks);
}
