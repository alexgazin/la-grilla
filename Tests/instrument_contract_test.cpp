// 59 · The per-instrument contract metrics (scripts/instruments verify, architect A9) proven on
// synthetic banks played through the kernel: range coverage finds a missing zone, the peak meter
// sees clipping, the K-weighted level of a velocity-100 note tracks the bank gain within ±0.1 dB
// and stays within ±1.5 dB of a reference bank of the same loudness, a loop seam that lines up
// passes and one with a phase jump clicks, and two renders are identical. 84: a take tells which key
// it sounds (its partials). File sha256 against the manifest is checked by scripts/instruments/build.py
// verify (it needs the committed files).
#include "GrillaKernel.h"
#include "../Tools/InstrumentLab/InstrumentMetrics.hpp"
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

namespace {
constexpr double Rate = 48000, BankRate = 32000;
constexpr int ZoneFrames = 32000;   // 1 s

double hz(int pitch) { return 440 * std::pow(2.0, (pitch - 69) / 12.0); }

struct Bank { std::vector<LGSampleZone2> zones; std::vector<int16_t> pcm; };

// A decaying harmonic tone; `amplitude` is the peak in full scale.
void addZone(Bank &b, int pitch, int top, double amplitude) {
    const int offset = int(b.pcm.size());
    b.pcm.resize(b.pcm.size() + ZoneFrames);
    const double f = hz(pitch);
    for (int i = 0; i < ZoneFrames; i++) {
        const double t = i / BankRate;
        const double x = (std::sin(2 * lgmetrics::Pi * f * t) + 0.3 * std::sin(4 * lgmetrics::Pi * f * t)) / 1.3;
        const double env = std::exp(-1.5 * t) * std::min(1.0, (ZoneFrames - i) / 320.0);
        b.pcm[size_t(offset + i)] = int16_t(std::lround(32767 * amplitude * x * env));
    }
    b.zones.push_back({pitch, top, 0, offset, ZoneFrames, 0});
}

Bank grid(int lo, int hi, int step, double amplitude, int skip = -1) {
    Bank b;
    for (int p = lo; p <= hi; p += step) {
        if (p == skip) continue;
        addZone(b, p, 127, amplitude);
    }
    return b;
}

std::vector<float> render(const Bank &b, const std::vector<LGNote> &notes, double seconds) {
    auto *bank = lg_sample_create_v2(int(BankRate), b.zones.data(), int(b.zones.size()), b.pcm.data(), int(b.pcm.size()), 0);
    assert(bank);
    auto *k = lg_create(Rate);
    std::array<LGSampleBank *, 8> instruments{};
    std::array<LGSampleBank *, 16> pads{};
    instruments[0] = bank;
    std::array<LGProjectTrack, 1> tracks = {{{{0, 0, 1}, 2, 0, 0, 77}}};
    assert(lg_submit_project_samples(k, notes.data(), int(notes.size()), 120, 0, 3840 * 16, 0, 1, 1, tracks.data(), 1, 0, 0, 0,
                                     instruments.data(), pads.data()));
    lg_seek(k, 0);
    std::array<float, 1> a{}, c{};
    lg_render(k, a.data(), c.data(), 1);
    lg_play(k, 1);
    const int frames = int(seconds * Rate);
    std::vector<float> l(static_cast<size_t>(frames)), r(static_cast<size_t>(frames)), out;
    for (int pos = 0; pos < frames; pos += 512) lg_render(k, l.data() + pos, r.data() + pos, std::min(512, frames - pos));
    lg_destroy(k);
    lg_sample_release(bank);
    out.reserve(size_t(frames) * 2);
    for (int i = 0; i < frames; i++) { out.push_back(l[size_t(i)]); out.push_back(r[size_t(i)]); }
    return out;
}

std::vector<lgmetrics::ZoneKey> keys(const Bank &b) {
    std::vector<lgmetrics::ZoneKey> out;
    for (const auto &z : b.zones) out.push_back({z.pitch, z.velocityTop, 0});
    return out;
}

// A sustained sine zone looped at loopStart..frames. With a whole number of periods the seam is
// smooth; `phaseJump` shifts the material after loopStart by half a period (a click at the seam).
std::vector<float> loopZone(double f, int frames, int loopStart, bool phaseJump) {
    std::vector<float> zone(static_cast<size_t>(frames));
    for (int i = 0; i < frames; i++) {
        double phase = 2 * lgmetrics::Pi * f * i / BankRate;
        if (phaseJump && i >= loopStart && i < loopStart + 2048) phase += lgmetrics::Pi;
        zone[size_t(i)] = float(0.5 * std::sin(phase));
    }
    return zone;
}
}  // namespace

int main() {
    // 1. Range coverage: zones every 3 semitones cover [48, 72] within ⌈3/2⌉ + 1 = 3; a missing
    // zone leaves gaps.
    assert(lgmetrics::allowedDistance(3) == 3 && lgmetrics::allowedDistance(2) == 2 && lgmetrics::allowedDistance(4) == 3);
    assert(lgmetrics::coverageGaps(keys(grid(48, 72, 3, 0.5)), 48, 72, 3) == 0);
    assert(lgmetrics::coverageGaps(keys(grid(48, 72, 3, 0.5, 60)), 48, 72, 1) > 0);
    assert(lgmetrics::coverageGaps(keys(grid(48, 66, 3, 0.5)), 48, 72, 3) == 3);   // 70, 71, 72 are uncovered

    // 2. Clipping: the peak meter reads full scale correctly, and a velocity-127 triad through the
    // kernel stays under −1 dBFS for a bank at a sane level but not for a hot one.
    assert(std::abs(lgmetrics::peakDB({0.5f, -0.25f}) - 20 * std::log10(0.5)) < 1e-9);
    const std::vector<LGNote> triad = {{0, 1920, 60, 127, 0, -1, 0}, {0, 1920, 64, 127, 0, -1, 0}, {0, 1920, 67, 127, 0, -1, 0}};
    const auto hot = render(grid(48, 72, 3, 0.9), triad, 1.5), quiet = render(grid(48, 72, 3, 0.1), triad, 1.5);
    // The master limiter holds the hot triad at its ceiling; the contract's −1 dBFS line tells a
    // bank that leans on the limiter (hot) from one that does not (quiet).
    assert(lgmetrics::peakDB(quiet) < -1.0);
    assert(lgmetrics::peakDB(hot) > -1.0);

    // 3. Level: velocity 100 on the centre note; +6 dB in the bank is +6 dB out (±0.1), and a bank
    // with the same zone level as the reference is within the ±1.5 dB contract.
    const std::vector<LGNote> centre = {{0, 1920, 60, 100, 0, -1, 0}};
    const auto reference = render(grid(48, 72, 3, 0.2), centre, 1.5);
    const auto louder = render(grid(48, 72, 3, 0.4), centre, 1.5);
    const auto same = render(grid(45, 75, 3, 0.2), centre, 1.5);
    const double lr = lgmetrics::loudness(reference, 2, Rate, 0, size_t(Rate));
    const double ll = lgmetrics::loudness(louder, 2, Rate, 0, size_t(Rate));
    const double ls = lgmetrics::loudness(same, 2, Rate, 0, size_t(Rate));
    assert(std::abs((ll - lr) - 20 * std::log10(2.0)) < 0.1);
    assert(std::abs(ls - lr) <= 1.5);
    // A short hit is measured over the full window (silence counts), so it reads quieter.
    std::vector<float> hit(size_t(Rate) / 10 * 2), longer(size_t(Rate) * 2 * 2);
    for (size_t i = 0; i < longer.size(); i++) {
        const float v = float(0.25 * std::sin(2 * lgmetrics::Pi * 1000 * double(i / 2) / Rate));
        longer[i] = v;
        if (i < hit.size()) hit[i] = v;
    }
    assert(lgmetrics::loudness(hit, 2, Rate, 0, size_t(Rate)) < lgmetrics::loudness(longer, 2, Rate, 0, size_t(Rate)) - 9);

    // 4. Loop clicks: 250 Hz at 32 kHz has a period of 128 frames; a loop of 160 periods is seamless,
    // loop points half a period apart cancel in the kernel's crossfade (a dip).
    const int frames = 48000, loopStart = frames - 160 * 128;
    const auto smooth = lgmetrics::seam(loopZone(250, frames, loopStart, false), loopStart, frames);
    const auto clicky = lgmetrics::seam(loopZone(250, frames, loopStart, true), loopStart, frames);
    assert(!lgmetrics::seamClicks(smooth));
    assert(lgmetrics::seamClicks(clicky));
    assert(clicky.dipDB < smooth.dipDB - 3);

    // 5. Determinism: two renders of one bank are identical.
    const auto again = render(grid(48, 72, 3, 0.2), centre, 1.5);
    assert(again.size() == reference.size() && std::memcmp(again.data(), reference.data(), again.size() * sizeof(float)) == 0);

    // 6. Partials (84): a note of eight harmonics holds the first six of its key and nothing between them. On a key two
    // octaves lower (the clavisynth's fault) the same take holds none of the key's first three and its strongest partial lies
    // 24 semitones up; on a key an octave higher the partials between the harmonics are the strong ones. The channels are
    // out of phase: they count by energy, a sum would be silent.
    std::vector<float> take(size_t(BankRate * lgmetrics::PartialsSeconds) * 2);
    for (size_t i = 0; i < take.size() / 2; i++) {
        double x = 0;
        for (int h = 1; h <= 8; h++) x += std::sin(2 * lgmetrics::Pi * hz(60) * h * double(i) / BankRate) / h;
        take[i * 2] = float(0.2 * x);
        take[i * 2 + 1] = float(-0.2 * x);
    }
    const auto own = lgmetrics::partials(take, 2, BankRate, hz(60));
    assert(std::abs(own.at) < 0.1 && own.level[0] > -0.1 && *std::min_element(own.level.begin(), own.level.end()) > -17);
    assert(*std::max_element(own.between.begin(), own.between.end()) < -40);
    const auto twoDown = lgmetrics::partials(take, 2, BankRate, hz(36));
    assert(std::abs(twoDown.at - 24) < 0.1 && std::max({twoDown.level[0], twoDown.level[1], twoDown.level[2]}) < -40 && twoDown.level[3] > -0.1);
    const auto oneUp = lgmetrics::partials(take, 2, BankRate, hz(72));
    assert(oneUp.between[0] > oneUp.level[0] + 5 && oneUp.level[0] > oneUp.level[1]);

    std::puts("instrument contract metrics ok");
    return 0;
}
