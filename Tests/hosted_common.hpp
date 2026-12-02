#pragma once
// 61 · A fake AUv3 instrument for the hosted-slot tests (group A): a deterministic, sample-accurate synth behind
// the LGHostedRender callback. It records every event it is given (with its absolute frame) and every transport,
// holds notes like a MIDI instrument (sustain pedal, CC123), and can delay its output by a latency like a real
// unit. Its "kick" shape copies the kernel's sampled voice on a DC sample (level × velocity × the 1 ms attack),
// so an internal kick and a hosted kick on the same tick can be compared sample for sample. Nothing in render
// allocates: the logs are reserved up front and stop growing when full.
#include "GrillaHosted.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <vector>

namespace hostedtest {

struct Received { int64_t frame; uint8_t status, data1, data2; };

struct Fake {
    enum Shape { Kick, Sine };
    double rate = 48000; int latency = 0; Shape shape = Kick; float level = 0.5f; double attackFrames = 48;
    struct Voice { bool on = false, keyDown = false; int key = -1; int64_t age = 0; double phase = 0, step = 0; float velocity = 0; int64_t releaseAge = -1; };
    std::array<Voice, 128> voices{};
    std::array<bool, 16> sustain{};
    std::vector<float> fifoL, fifoR; size_t fifoAt = 0;
    std::vector<Received> received; std::vector<LGHostedTransport> transports;
    int64_t calls = 0, lastSampleTime = -1; bool contiguous = true; int failNext = 0;

    explicit Fake(double sampleRate = 48000, int latencyFrames = 0, Shape s = Kick) : rate(sampleRate), latency(latencyFrames), shape(s), attackFrames(sampleRate * 0.001) {
        fifoL.assign(size_t(latency) + 1, 0.f); fifoR.assign(size_t(latency) + 1, 0.f);
        received.reserve(1 << 16); transports.reserve(1 << 16);
    }
    int held() const { int n = 0; for (const auto &v : voices) if (v.on && v.releaseAge < 0) n++; return n; }
    int count(uint8_t status, uint8_t data1 = 255) const {
        int n = 0; for (const auto &e : received) if (e.status == status && (data1 == 255 || e.data1 == data1)) n++; return n;
    }
    void noteOff(int channel, int key) {
        for (auto &v : voices) if (v.on && v.key == channel * 128 + key && v.releaseAge < 0) { v.keyDown = false; if (!sustain[size_t(channel)]) v.releaseAge = v.age; }
    }
    void apply(const LGHostedEvent &e, int64_t frame) {
        if (received.size() < received.capacity()) received.push_back({frame, e.status, e.data1, e.data2});
        const int kind = e.status & 0xF0, channel = e.status & 15;
        if (kind == 0x90 && e.data2 > 0) {
            auto *v = &voices[0];
            for (auto &x : voices) if (!x.on) { v = &x; break; }
            *v = Voice{}; v->on = true; v->keyDown = true; v->key = channel * 128 + e.data1; v->velocity = float(e.data2 / 127.0);
            v->step = 440 * std::pow(2.0, (e.data1 - 69) / 12.0) / rate;
        } else if (kind == 0x80 || kind == 0x90) noteOff(channel, e.data1);
        else if (kind == 0xB0 && e.data1 == 64) {
            sustain[size_t(channel)] = e.data2 >= 64;
            if (!sustain[size_t(channel)]) for (auto &v : voices) if (v.on && v.key / 128 == channel && !v.keyDown && v.releaseAge < 0) v.releaseAge = v.age;
        } else if (kind == 0xB0 && (e.data1 == 123 || e.data1 == 120)) {
            for (auto &v : voices) if (v.on && v.key / 128 == channel && v.releaseAge < 0) { v.keyDown = false; v.releaseAge = v.age; }
        }
    }
    float sample() {
        float x = 0;
        for (auto &v : voices) {
            if (!v.on) continue;
            float value;
            if (shape == Kick) value = level * v.velocity * float(std::min(1.0, double(v.age) / attackFrames));
            else { value = level * v.velocity * float(std::sin(2 * 3.14159265358979323846 * v.phase) * std::min(1.0, double(v.age) / attackFrames)); v.phase += v.step; v.phase -= std::floor(v.phase); }
            if (v.releaseAge >= 0) {
                const double gone = double(v.age - v.releaseAge) / (rate * 0.005);   // 5 ms release
                if (gone >= 1) { v.on = false; continue; }
                value *= float(1 - gone);
            }
            x += value; v.age++;
        }
        return x;
    }
    int render(const LGHostedTransport *t, const LGHostedEvent *events, int32_t count, float *left, float *right, int32_t frames) {
        calls++;
        if (lastSampleTime >= 0 && t->sampleTime != lastSampleTime + frames) contiguous = false;
        lastSampleTime = t->sampleTime;
        if (transports.size() < transports.capacity()) transports.push_back(*t);
        if (failNext > 0) { failNext--; return 0; }
        int e = 0;
        for (int f = 0; f < frames; f++) {
            while (e < count && events[e].frame <= f) { apply(events[e], t->sampleTime + events[e].frame); e++; }
            const float x = sample();
            // The unit's latency: what it makes now comes out `latency` frames later.
            fifoL[fifoAt] = x; fifoR[fifoAt] = x;
            const size_t outAt = (fifoAt + 1) % fifoL.size();
            left[f] = fifoL[outAt]; right[f] = fifoR[outAt];
            fifoAt = outAt;
        }
        return 1;
    }
};

inline int render(void *context, int32_t, const LGHostedTransport *t, const LGHostedEvent *events, int32_t count, float *left, float *right, int32_t frames) {
    return static_cast<Fake *>(context)->render(t, events, count, left, right, frames);
}

// The first frame whose |left| exceeds `threshold` at or after `from`, or −1.
inline int64_t onset(const std::vector<float> &left, int64_t from = 0, float threshold = 1e-4f) {
    for (size_t i = size_t(std::max<int64_t>(0, from)); i < left.size(); i++) if (std::abs(left[i]) > threshold) return int64_t(i);
    return -1;
}

}
