// 60 · Artificial double tracking (architect A1.3, A3, B1): a clip with adtCents and adtDelayMs reads
// through a seeded, position-addressable delay wander. A 12-cent request detunes by 8...12 cents at
// most (never more than requested), the delay stays within 15...30 ms around 22 ms, the wander depends
// only on the clip's own position (a seek renders the same samples byte for byte), and the seed chooses
// the wander. ADT 0 is the plain clip.
#include "GrillaKernel.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

namespace {
constexpr double Rate = 48000, Pi = 3.14159265358979323846, Bpm = 187.5;   // 1/16 tick per frame: every tick is exact
constexpr double TicksPerSecond = Bpm * 16;

struct Run { std::vector<float> l; };
Run play(const std::vector<float> &take, float cents, float delayMs, uint64_t seed, int seekFrame = -1, int warmFrames = 0, int frames = 48000 * 8) {
    LGKernel *k = lg_create(Rate);
    const LGNote none[1] = {};
    assert(lg_submit(k, none, 0, Bpm, 0, 491520, 0, 1));
    LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
    LGAudioClip2 c{}; c.lane = 0; c.startTick = 0; c.endTick = double(take.size()) / Rate * TicksPerSecond; c.adtCents = cents; c.adtDelayMs = delayMs; c.seed = seed;
    LGAudioLane lane{}; lane.audible = 1;
    assert(lg_audio_submit2(k, &c, &buffer, nullptr, 1, &lane, 1) == 1);
    lg_audio_release(buffer);
    lg_seek(k, 0); lg_play(k, 1);
    std::vector<float> l(256), r(256);
    for (int done = 0; done < warmFrames; done += 256) lg_render(k, l.data(), r.data(), 256);
    if (seekFrame >= 0) lg_seek(k, int(seekFrame / Rate * TicksPerSecond));
    Run out;
    out.l.resize(size_t(frames));
    for (int at = 0; at < frames; at += 256) { const int n = std::min(256, frames - at); lg_render(k, l.data(), r.data(), n); std::memcpy(out.l.data() + at, l.data(), size_t(n) * sizeof(float)); }
    lg_destroy(k);
    return out;
}
}

int main() {
    // A 1 kHz sine: the detune is the frequency's deviation, read from zero crossings over 20 ms.
    std::vector<float> tone(size_t(Rate * 12));
    for (size_t i = 0; i < tone.size(); i++) tone[i] = float(0.3 * std::sin(2 * Pi * 1000 * double(i) / Rate));
    const auto detune = [](const std::vector<float> &x, double &peak, double &rmsCents) {
        std::vector<double> crossings;
        for (size_t i = 4800; i + 1 < x.size(); i++)
            if (x[i] <= 0 && x[i + 1] > 0) crossings.push_back(double(i) + x[i] / (x[i] - x[i + 1]));
        double sum = 0; int count = 0; peak = 0;
        for (size_t i = 0; i + 20 < crossings.size(); i += 20) {
            const double hz = 20 * Rate / (crossings[i + 20] - crossings[i]), cents = 1200 * std::log2(hz / 1000);
            peak = std::max(peak, std::fabs(cents)); sum += cents * cents; count++;
        }
        rmsCents = std::sqrt(sum / count);
    };
    double peak = 0, rmsCents = 0;
    detune(play(tone, 12, 22, 0x5EED, -1, 0, int(Rate * 11)).l, peak, rmsCents);
    assert(peak >= 8 && peak <= 12.05 && rmsCents >= 4);
    // ADT 0 is the plain clip: no detune at all.
    double plainPeak = 0, plainRMS = 0;
    detune(play(tone, 0, 0, 0x5EED, -1, 0, int(Rate * 3)).l, plainPeak, plainRMS);
    assert(plainPeak < 0.01);

    // The delay: clicks every 0.1 s come out 15...30 ms later, and the delay moves.
    std::vector<float> clicks(size_t(Rate * 8), 0.f);
    for (size_t i = 4800; i < clicks.size(); i += 4800) clicks[i] = 0.5f;
    const auto late = play(clicks, 12, 22, 0x5EED, -1, 0, int(Rate * 7));
    double lowMs = 1e9, highMs = -1e9;
    for (size_t click = 9600; click < size_t(Rate * 6.5); click += 4800) {
        double weight = 0, at = 0;
        for (size_t i = click; i < click + 2400; i++) { const double v = std::fabs(late.l[i]); weight += v; at += v * double(i); }
        assert(weight > 0.1);
        const double ms = (at / weight - double(click)) / Rate * 1000;
        lowMs = std::min(lowMs, ms); highMs = std::max(highMs, ms);
    }
    assert(lowMs >= 15 && highMs <= 30 && highMs - lowMs > 0.5);

    // Position-addressable: seeking to 5 s renders exactly the samples a continuous run has there.
    const auto continuous = play(tone, 12, 22, 0x5EED, -1, 0, int(Rate * 8));
    const auto sought = play(tone, 12, 22, 0x5EED, int(Rate * 5), int(Rate * 1), int(Rate * 2));
    assert(std::memcmp(sought.l.data(), continuous.l.data() + size_t(Rate * 5), size_t(Rate * 2) * sizeof(float)) == 0);
    // Another seed is another wander.
    const auto other = play(tone, 12, 22, 0xD0B1E, -1, 0, int(Rate * 8));
    assert(std::memcmp(other.l.data() + size_t(Rate * 5), continuous.l.data() + size_t(Rate * 5), size_t(Rate) * sizeof(float)) != 0);
    std::printf("adt: 12 cents asked: peak %.2f cents, RMS %.2f cents; delay %.2f...%.2f ms; a seek renders the continuous samples byte for byte; the seed picks the wander\n", peak, rmsCents, lowMs, highMs);
}
