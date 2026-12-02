// 61 · Plug-in delay compensation (BUILD61_ARCHITECT §A3.2, §B1; group A).
// - With no slot attached D = 0 and every source plays undelayed, bit-identical to build 60 (the build-60 goldens
//   pin the WAVs in `swift test`; here: a kernel that only asked the hosted API renders like one that never did).
// - With a slot attached the internal mix is the D = 0 mix delayed by exactly D frames, bit for bit.
// - An internal kick and a hosted kick on the same tick sum sample-aligned for L = 0, 37 and 1,000; two slots
//   with different latencies line up with the internal kick and each other.
// - A change of D while stopped is heard at once with a 10 ms crossfade; while playing it waits for the loop seam
//   and crossfades there (exactly (1 − w)·old + w·new); a detach lowers D at the next seam and is released.
#include "GrillaHosted.h"
#include "hosted_common.hpp"
#include "kernel61_common.hpp"
#include <cmath>
#include <cstdio>
#include <memory>

namespace {
constexpr double Rate = 48000;
constexpr int Block = 256, Warm = 2048;   // the song starts at frame Warm of every render below (the line has filled)

// A DC one-shot sample (0.5) at pitch 60: the kernel plays it as 0.5 × velocity × its 1 ms attack, like the fake.
LGSampleBank *dcBank() {
    std::vector<int16_t> pcm(4800, 16384);
    const LGSampleZone zone{60, 0, 4800, 0};
    return lg_sample_create(48000, &zone, 1, pcm.data(), int(pcm.size()));
}

struct Kicks {
    bool internal = true, first = true, second = false;   // which kicks are audible
    int slots = 0, latency[2] = {0, 0};                   // slots attached (track 1, then track 2)
    int warmBlock = Block;                                // OfflineRenderer warms up with one 2,400-frame block
};

// Track 0: the internal kick (sampled); tracks 1 and 2: hosted kicks (the fake); all on tick 960 (frame 24,000).
std::vector<float> kicks(const Kicks &c, int frames = 30000) {
    LGKernel *k = lg_create(Rate);
    LGSampleBank *bank = dcBank();
    assert(k && bank);
    std::vector<LGNote> notes{{960, 480, 60, 100, 0, -1, 0}, {960, 480, 60, 100, 1, -1, 0}, {960, 480, 60, 100, 2, -1, 0}};
    std::array<LGSampleBank *, 8> instruments{}; std::array<LGSampleBank *, 16> pads{};
    instruments[0] = bank;
    assert(lg_submit_samples(k, notes.data(), 3, 120, 0, 2 * 3840, 0, 1, instruments.data(), pads.data()));
    lg_mix(k, 0, 0, 0, c.internal); lg_mix(k, 1, 0, 0, c.first); lg_mix(k, 2, 0, 0, c.second);
    const uint64_t ids[3] = {11, 12, 13};
    assert(lg_hosted_tracks(k, ids, 3));
    std::unique_ptr<hostedtest::Fake> fakes[2] = {std::make_unique<hostedtest::Fake>(Rate, c.latency[0]), std::make_unique<hostedtest::Fake>(Rate, c.latency[1])};
    for (int s = 0; s < c.slots; s++) assert(lg_hosted_attach(k, s, ids[s + 1], c.latency[s], 0, hostedtest::render, fakes[s].get()));
    std::vector<float> out(size_t(Warm + frames)), l(4096), r(4096);
    for (int at = 0; at < Warm + frames;) {
        if (at == Warm) { lg_seek(k, 0); lg_play(k, 1); }
        const int n = at < Warm ? std::min(c.warmBlock, Warm - at) : Block;
        lg_render(k, l.data(), r.data(), n);
        std::copy(l.begin(), l.begin() + std::min<long>(n, long(out.size()) - at), out.begin() + at);
        at += n;
    }
    for (int s = 0; s < c.slots; s++) { LGHostedStats st{}; assert(lg_hosted_stats(k, s, &st) && st.failures == 0 && st.dropped == 0 && st.calls > 0); }
    lg_destroy(k); lg_sample_release(bank);
    return out;
}

float maxDifference(const std::vector<float> &a, const std::vector<float> &b, size_t from, size_t to) {
    float worst = 0;
    for (size_t i = from; i < to; i++) worst = std::max(worst, std::abs(a[i] - b[i]));
    return worst;
}

float maxStep(const std::vector<float> &a, size_t from, size_t to) {
    float worst = 0;
    for (size_t i = from + 1; i < to; i++) worst = std::max(worst, std::abs(a[i] - a[i - 1]));
    return worst;
}

// A one-bar loop (2 s) of held chords and a bass line on built-in voices, no limiter or glue (the master chain is
// then stateless, so a delayed input gives an exactly delayed output). Slot attaches happen at `frame`s.
struct Plan { int slot; uint64_t identity; int latency; int frame; bool detach = false; };
std::vector<float> loop(const std::vector<Plan> &plans, int frames, std::vector<int> *compensations = nullptr, std::vector<int> *releasedAt = nullptr) {
    LGKernel *k = lg_create(Rate);
    std::vector<LGNote> notes;
    for (int beat = 0; beat < 4; beat++) {
        for (int pitch : {60, 64, 67}) notes.push_back({beat * 960, 900, pitch + beat, 80, 0, -1, 0});
        notes.push_back({beat * 960, 480, 36 + beat * 2, 100, 1, -1, 2});
    }
    std::sort(notes.begin(), notes.end(), [](const LGNote &a, const LGNote &b) { return a.tick < b.tick; });
    assert(lg_submit(k, notes.data(), int(notes.size()), 120, 0, 3840, 1, 1));
    const uint64_t ids[4] = {21, 22, 23, 24};   // tracks 2 and 3 have no notes: their slots stay silent
    assert(lg_hosted_tracks(k, ids, 4));
    std::vector<std::unique_ptr<hostedtest::Fake>> fakes;
    for (const auto &p : plans) fakes.push_back(std::make_unique<hostedtest::Fake>(Rate, p.latency));
    std::vector<float> out(size_t(Warm + frames)), l(Block), r(Block);
    for (int at = 0; at < Warm + frames; at += Block) {
        for (size_t i = 0; i < plans.size(); i++) if (plans[i].frame == at) {
            if (plans[i].detach) assert(lg_hosted_detach(k, plans[i].slot) == 1);
            else assert(lg_hosted_attach(k, plans[i].slot, plans[i].identity, plans[i].latency, 0, hostedtest::render, fakes[i].get()) == 1);
            if (compensations) compensations->push_back(lg_hosted_compensation(k));
        }
        if (at == Warm) { lg_seek(k, 0); lg_play(k, 1); }
        lg_render(k, l.data(), r.data(), Block);
        std::copy(l.begin(), l.begin() + std::min<long>(Block, long(out.size()) - at), out.begin() + at);
        if (releasedAt) for (const auto &p : plans) if (p.detach && p.frame < at + Block && lg_hosted_released(k, p.slot) && (*releasedAt)[size_t(p.slot)] < 0) (*releasedAt)[size_t(p.slot)] = at + Block;
    }
    lg_destroy(k);
    return out;
}
}

int main() {
    // Step 0's contract still holds: no slot, D 0, bit-identical.
    {
        const auto plain = kernel61::render(nullptr);
        const auto checked = kernel61::render([](LGKernel *k) { assert(lg_hosted_compensation(k) == 0); LGHostedStats s{}; lg_hosted_stats(k, 0, &s); const uint64_t ids[2] = {5, 6}; assert(lg_hosted_tracks(k, ids, 2)); });
        assert(kernel61::identical(plain, checked));
        // Attached and detached before the render thread saw it: released at once, nothing changes.
        hostedtest::Fake fake;
        const auto cancelled = kernel61::render([&](LGKernel *k) { assert(lg_hosted_attach(k, 0, 9, 100, 0, hostedtest::render, &fake)); assert(lg_hosted_compensation(k) == 228); assert(lg_hosted_detach(k, 0) == 1 && lg_hosted_released(k, 0) == 1 && lg_hosted_compensation(k) == 0); });
        assert(kernel61::identical(plain, cancelled) && fake.calls == 0);
    }

    // With a slot attached (on a track without notes), the internal mix is exactly the D = 0 mix delayed by D,
    // through the glue and the limiter: (glue and limiter at rest on silence) bit for bit.
    {
        constexpr int warm = 2048;   // the internal line holds D frames, D is adopted and its crossfade is over
        const auto stoppedBlock = [](LGKernel *k, float *l, float *r, int n) { lg_render_midi(k, nullptr, 0, 0, l, r, n); };
        for (int latency : {0, 37, 1000}) {
            hostedtest::Fake fake(Rate, latency);
            const auto setup = [&](LGKernel *k) {
                const uint64_t ids[4] = {1, 2, 3, 4};
                assert(lg_hosted_tracks(k, ids, 4) && lg_hosted_attach(k, 0, 4, latency, 0, hostedtest::render, &fake));
                std::vector<float> l(Block), r(Block); for (int at = 0; at < warm; at += Block) lg_render(k, l.data(), r.data(), Block);   // adopted while stopped
            };
            const auto warmOnly = [&](LGKernel *k) { std::vector<float> l(Block), r(Block); for (int at = 0; at < warm; at += Block) lg_render(k, l.data(), r.data(), Block); };
            const auto plain = kernel61::render(warmOnly, 48000 * 3, stoppedBlock);
            const auto delayed = kernel61::render(setup, 48000 * 3, stoppedBlock);
            const size_t d = size_t(128 + latency);
            for (size_t i = 0; i < d * 2; i++) assert(delayed[i] == 0);
            assert(std::memcmp(delayed.data() + d * 2, plain.data(), (plain.size() - d * 2) * sizeof(float)) == 0);
            assert(kernel61::peak(plain) > 0.01f && fake.calls > 0);
        }
        std::printf("hosted_pdc: with a slot the internal mix is the D = 0 mix delayed by exactly D (L 0, 37, 1000), bit for bit\n");
    }

    // An internal and a hosted kick on the same tick: the same onset frame, the same attack, and their sum is the sum
    // of the two alone (sample-aligned), for L = 0, 37 and 1,000.
    for (int latency : {0, 37, 1000}) {
        Kicks c; c.slots = 1; c.latency[0] = latency;
        Kicks internalOnly = c; internalOnly.first = false;
        Kicks hostedOnly = c; hostedOnly.internal = false;
        const auto a = kicks(internalOnly), b = kicks(hostedOnly), both = kicks(c);
        const int64_t d = 128 + latency, expected = Warm + 24000 + d + 1;   // the attack's first non-zero frame
        const int64_t onsetA = hostedtest::onset(a, 0, 1e-6f), onsetB = hostedtest::onset(b, 0, 1e-6f);
        assert(onsetA == expected && onsetB == expected);
        assert(maxDifference(a, b, size_t(expected - 1), size_t(expected + 47)) < 1e-6f);
        float sum = 0; for (size_t i = 0; i < both.size(); i++) sum = std::max(sum, std::abs(both[i] - a[i] - b[i]));
        assert(sum < 1e-6f && kernel61::peak(both) > 0.3f);
        std::printf("hosted_pdc: L %d: internal and hosted kick onsets at frame %lld (song frame 24000 + D %lld + 1), attacks within 1e-6, sum aligned\n",
                    latency, (long long)(onsetA - Warm), (long long)d);
    }
    // Two slots (L 37 and 1,000) and the internal kick line up: D = 1,128.
    {
        Kicks c; c.slots = 2; c.latency[0] = 37; c.latency[1] = 1000; c.second = true;
        Kicks onlyInternal = c; onlyInternal.first = onlyInternal.second = false;
        Kicks onlyFirst = c; onlyFirst.internal = onlyFirst.second = false;
        Kicks onlySecond = c; onlySecond.internal = onlySecond.first = false;
        const auto a = kicks(onlyInternal), b = kicks(onlyFirst), s = kicks(onlySecond);
        const int64_t expected = Warm + 24000 + 1128 + 1;
        assert(hostedtest::onset(a, 0, 1e-6f) == expected && hostedtest::onset(b, 0, 1e-6f) == expected && hostedtest::onset(s, 0, 1e-6f) == expected);
        assert(maxDifference(b, s, 0, b.size()) < 1e-6f && maxDifference(a, b, size_t(expected - 1), size_t(expected + 47)) < 1e-6f);
        std::printf("hosted_pdc: two slots (L 37, 1000) and the internal kick all start at song frame %lld (D 1128)\n", (long long)(expected - Warm));
    }

    // Export-shaped: attached while stopped, one warm-up block of 2,400 frames (then the 48 frames to the song), the
    // largest latency (8,192): the mix was silent, so the slot started on the first frame and D = 8,320 is in force.
    {
        Kicks c; c.slots = 1; c.latency[0] = LG_HOSTED_MAX_LATENCY; c.warmBlock = 2400;
        Kicks internalOnly = c; internalOnly.first = false;
        Kicks hostedOnly = c; hostedOnly.internal = false;
        const auto a = kicks(internalOnly, 34048), b = kicks(hostedOnly, 34048);
        const int64_t expected = Warm + 24000 + 8320 + 1;
        assert(hostedtest::onset(a, 0, 1e-6f) == expected && hostedtest::onset(b, 0, 1e-6f) == expected);
        assert(maxDifference(a, b, size_t(expected - 1), size_t(expected + 47)) < 1e-6f);
        std::printf("hosted_pdc: export-shaped warm-up (one 2400-frame block), L 8192: both kicks at song frame %lld (D 8320)\n", (long long)(expected - Warm));
    }

    // A change of D while stopped is heard as soon as the line holds D frames: a preview note rings, a slot (L 1,000)
    // attaches at frame 2,048; the mix is untouched while the line fills, the frame 1,128 frames later (3,176, inside a
    // block) begins the crossfade (10 ms) from the note to the note D frames late, then it plays exactly D frames late.
    {
        const auto ring = [&](bool attach) {
            LGKernel *k = lg_create(Rate);
            assert(lg_submit(k, nullptr, 0, 120, 0, 3840, 1, 1));
            const uint64_t ids[2] = {1, 2}; assert(lg_hosted_tracks(k, ids, 2));
            hostedtest::Fake fake(Rate, 1000);
            std::vector<float> out(48000), l(Block), r(Block);
            lg_note_preview(k, 69, 0, 0);
            for (int at = 0; at < 48000; at += Block) {
                if (attach && at == 2048) { assert(lg_hosted_attach(k, 0, 2, 1000, 0, hostedtest::render, &fake)); assert(lg_hosted_compensation(k) == 1128); }
                lg_render(k, l.data(), r.data(), Block);
                std::copy(l.begin(), l.begin() + std::min<long>(Block, long(out.size()) - at), out.begin() + at);
            }
            lg_destroy(k);
            return out;
        };
        const auto plain = ring(false), changed = ring(true);
        constexpr size_t heard = 2048 + 1128;
        assert(std::memcmp(plain.data(), changed.data(), heard * sizeof(float)) == 0);
        // The crossfade: (1 − w) × the note now + w × the note D frames ago, w = j / 480.
        for (size_t j = 0; j < 480; j++) {
            const float w = float(j) / 480, expected = plain[heard + j] * (1 - w) + plain[heard + j - 1128] * w;
            assert(std::abs(changed[heard + j] - expected) < 1e-6f);
        }
        for (size_t i = heard + 480; i < plain.size(); i++) assert(changed[i] == plain[i - 1128]);
        assert(maxStep(changed, 3000, 5000) <= maxStep(plain, 2000, 5000) * 1.25f && kernel61::peak(plain) > 0.01f);
        std::printf("hosted_pdc: D changed while stopped: the line fills untouched, then a 480-frame crossfade at frame %zu, then exactly 1128 frames late\n", heard);
    }

    // While playing a change of D waits for the loop seam and crossfades there: slot A (L 37) from the start; slot B
    // (L 1,000) attached half a second in. Until the seam the mix equals A alone (D 165); over the 480 frames after it,
    // (1 − w)·A + w·(A and B from the start, D 1,128); then exactly A and B from the start.
    {
        constexpr int frames = 48000 * 5, seam = Warm + 96000;
        std::vector<int> compensations;
        const auto onlyA = loop({{0, 23, 37, 0}}, frames);
        const auto both = loop({{0, 23, 37, 0}, {1, 24, 1000, 0}}, frames);
        const auto changed = loop({{0, 23, 37, 0}, {1, 24, 1000, Warm + 24064}}, frames, &compensations);
        assert(compensations.size() == 2 && compensations[0] == 165 && compensations[1] == 1128);   // asked at once
        assert(std::memcmp(changed.data(), onlyA.data(), size_t(seam) * sizeof(float)) == 0);       // heard at the seam
        for (int j = 0; j < 480; j++) {
            const float w = float(j) / 480;
            assert(std::abs(changed[size_t(seam + j)] - (onlyA[size_t(seam + j)] * (1 - w) + both[size_t(seam + j)] * w)) < 1e-6f);
        }
        assert(std::memcmp(changed.data() + seam + 480, both.data() + seam + 480, (changed.size() - size_t(seam) - 480) * sizeof(float)) == 0);
        assert(kernel61::peak(onlyA) > 0.01f);
        // A detach lowers D at the next seam (1,128 → 165) and is released within the 10 ms fade (and a block).
        std::vector<int> asked; std::vector<int> releasedAt{-1, -1};
        const auto dropped = loop({{0, 23, 37, 0}, {1, 24, 1000, 0}, {1, 24, 1000, Warm + 24064, true}}, frames, &asked, &releasedAt);
        assert(asked.back() == 165 && releasedAt[1] > 0 && releasedAt[1] - (Warm + 24064) <= 1024);
        assert(std::memcmp(dropped.data(), both.data(), size_t(seam) * sizeof(float)) == 0);
        assert(std::memcmp(dropped.data() + seam + 480, onlyA.data() + seam + 480, (dropped.size() - size_t(seam) - 480) * sizeof(float)) == 0);
        std::printf("hosted_pdc: while playing D waits for the loop seam (165 -> 1128 and back), crossfades exactly over 480 frames; the detached slot released after %d frames\n",
                    releasedAt[1] - (Warm + 24064));
    }
}
