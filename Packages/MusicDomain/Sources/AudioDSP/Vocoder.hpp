#pragma once
// 60 · Vocoder and talkbox insert (architect A11.8; DSP and lg_audio_vocoder by group K, manager decision).
// It sits in the lane strip after the live tune and before the EQ. The voice (the modulator) shapes a
// carrier that the kernel plays itself: a 6-voice polyBLEP saw, pulse or supersaw on the pitches of a
// source track's notes, of the chord track (lg_tune_chords) or of one fixed note ("robot"). The carrier
// is never heard on its own.
// - Channel vocoder (mode 0): 8...32 log-spaced bands from 120 Hz, two-stage band-pass analysis and
//   synthesis, envelope followers (attack/release), band remapping for the formant shift and a
//   sibilance pass-through (high-passed voice while the voice is unvoiced).
// - Talkbox (mode 1): causal LPC over 20 ms every 10 ms (pre-emphasised, Hann window, Levinson-Durbin),
//   reflection coefficients interpolated per sample through an all-pole lattice on the carrier: the
//   voice's envelope on the carrier, no look-ahead and no added latency. The order follows the rate
//   (rate / 1090, 44 at 48 kHz): order 20 at 48 kHz merges F1 and F2 of an open vowel.
// Designs are computed on the control thread; process() never allocates, locks or does I/O.
#include "GrillaKernel.h"
#include <algorithm>
#include <array>
#include <cmath>

namespace grilla {

constexpr int VocoderMaxBands = 32, VocoderVoices = 6, TalkboxOrder = 48, TalkboxRing = 2048;

struct VocoderBiquad {
    double b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    static VocoderBiquad bandPass(double rate, double hz, double q) {
        const double w = 2 * 3.14159265358979323846 * std::min(hz, rate * 0.45) / rate, c = std::cos(w), alpha = std::sin(w) / (2 * q), a0 = 1 + alpha;
        return {alpha / a0, 0, -alpha / a0, -2 * c / a0, (1 - alpha) / a0};
    }
    static VocoderBiquad highPass(double rate, double hz) {
        const double w = 2 * 3.14159265358979323846 * std::min(hz, rate * 0.45) / rate, c = std::cos(w), alpha = std::sin(w) / (2 * 0.7071067811865476), a0 = 1 + alpha;
        return {(1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0};
    }
};
struct VocoderFilterState {
    double z1 = 0, z2 = 0;
    double run(const VocoderBiquad &c, double x) {
        const double y = x * c.b0 + z1; z1 = c.b1 * x - c.a1 * y + z2; z2 = c.b2 * x - c.a2 * y;
        if (std::abs(z1) < 1e-24) z1 = 0;
        if (std::abs(z2) < 1e-24) z2 = 0;
        return y;
    }
};

// What lg_audio_vocoder designs from an LGVocoder (control thread).
struct VocoderDesign {
    bool on = false;
    int mode = 0, bands = 16, carrier = 0, sourceTrack = 0, fixedPitch = 48, wave = 0;
    double sibilance = 0, mix = 1, attack = 0, release = 0, rate = 48000;
    // Carrier tilt (brightness -1...1, 0 = as is), one-pole split at 1.5 kHz; glide coefficient
    // (1 = none) for a new note sliding from the last released one (group G's knobs).
    double tilt = 0, tiltCoef = 0, glide = 1;
    std::array<VocoderBiquad, VocoderMaxBands> analysis{}, synthesis{};
    std::array<double, VocoderMaxBands> bandGain{};
    VocoderBiquad sibilanceHighPass{};
    int hop = 480, window = 960, order = 44;
    std::array<float, TalkboxRing> hann{};
};

inline bool vocoderValid(const LGVocoder &v) {
    if (v.enabled != 0 && v.enabled != 1) return false;
    if (!v.enabled) return true;
    const auto finite = [](float x) { return std::isfinite(x); };
    return (v.mode == 0 || v.mode == 1) && v.bands >= 8 && v.bands <= 32 && v.carrier >= 0 && v.carrier <= 2 && v.sourceTrack >= 0 && v.sourceTrack <= 7
        && v.fixedPitch >= 24 && v.fixedPitch <= 96 && v.wave >= 0 && v.wave <= 3 && finite(v.formantShift) && v.formantShift >= -12 && v.formantShift <= 12
        && finite(v.sibilance) && v.sibilance >= 0 && v.sibilance <= 1 && finite(v.mix) && v.mix >= 0 && v.mix <= 1
        && finite(v.attackMs) && v.attackMs >= 0.1f && v.attackMs <= 200 && finite(v.releaseMs) && v.releaseMs >= 1 && v.releaseMs <= 1000
        && finite(v.brightness) && v.brightness >= -1 && v.brightness <= 1 && finite(v.glideMs) && v.glideMs >= 0 && v.glideMs <= 1000;
}

inline void vocoderDesign(const LGVocoder &v, double rate, VocoderDesign &d) {
    d = VocoderDesign{};
    d.on = v.enabled != 0; d.rate = rate;
    if (!d.on) return;
    d.mode = v.mode; d.bands = v.bands; d.carrier = v.carrier; d.sourceTrack = v.sourceTrack; d.fixedPitch = v.fixedPitch; d.wave = v.wave;
    d.sibilance = v.sibilance; d.mix = v.mix;
    d.tilt = v.brightness; d.tiltCoef = 1 - std::exp(-2 * 3.14159265358979323846 * 1500 / rate);
    // Within glideMs the slide covers 95 % of the interval (three time constants).
    d.glide = v.glideMs > 0 ? 1 - std::exp(-3 / (rate * double(v.glideMs) / 1000)) : 1;
    d.attack = 1 - std::exp(-1 / (rate * double(v.attackMs) / 1000));
    d.release = 1 - std::exp(-1 / (rate * double(v.releaseMs) / 1000));
    const double low = 120, high = std::min(8000.0, rate * 0.4), ratio = std::pow(high / low, 1.0 / (d.bands - 1));
    const double q = 1 / (std::sqrt(ratio) - 1 / std::sqrt(ratio)), shift = std::exp2(double(v.formantShift) / 12);
    for (int i = 0; i < d.bands; i++) {
        const double hz = low * std::pow(ratio, i);
        d.analysis[size_t(i)] = VocoderBiquad::bandPass(rate, hz, q);
        d.synthesis[size_t(i)] = VocoderBiquad::bandPass(rate, std::clamp(hz * shift, 60.0, rate * 0.45), q);
        // The saw's harmonics fall as 1/n: lift the upper bands so the vocoded voice keeps its brightness.
        d.bandGain[size_t(i)] = 6.0 * std::sqrt(hz / low) / std::sqrt(double(d.bands));
    }
    d.sibilanceHighPass = VocoderBiquad::highPass(rate, 5000);
    d.hop = std::max(32, int(std::lround(rate * 0.01))); d.window = std::min(TalkboxRing, 2 * d.hop);
    d.order = std::clamp(int(std::lround(rate / 1090)), 12, TalkboxOrder);
    for (int i = 0; i < d.window; i++) d.hann[size_t(i)] = float(0.5 - 0.5 * std::cos(2 * 3.14159265358979323846 * (i + 0.5) / d.window));
}

// One lane's vocoder state (audio thread only).
struct VocoderState {
    struct Oscillator { int pitch = -1; double phase = 0, phase2 = 0, phase3 = 0, step = 0, target = 0; double level = 0; bool held = false; };
    std::array<Oscillator, VocoderVoices> voices{};
    std::array<std::array<VocoderFilterState, 2>, VocoderMaxBands> analysisState{}, synthesisState{};
    std::array<double, VocoderMaxBands> envelope{};
    VocoderFilterState sibilanceState{};
    double highPower = 0, allPower = 0, carrierPower = 0;
    double tiltLow = 0, glide = 1;   // glide: the design's coefficient, refreshed by process()
    // Talkbox.
    std::array<float, TalkboxRing> ring{};
    int ringAt = 0, hopCounter = 0;
    double emphasis = 0, deemphasis = 0, gain = 0, gainStep = 0;
    std::array<double, TalkboxOrder + 1> k{}, kStep{}, backward{};
    bool fresh = true;   // the carrier's pitches are due at once
    void reset() { *this = VocoderState{}; }

    // Pitches the carrier plays now (at most 6, from the kernel every 32 frames).
    void setPitches(const int *pitches, int count, double rate) {
        for (auto &o : voices) o.held = false;
        for (int i = 0; i < count; i++) {
            const int p = pitches[i];
            bool found = false;
            for (auto &o : voices) if (o.pitch == p) { o.held = true; found = true; break; }
            if (found) continue;
            Oscillator *free = nullptr;
            if (glide < 1) {
                // Glide: the new note takes over the loudest released voice and slides from its pitch.
                for (auto &o : voices) if (!o.held && o.pitch >= 0 && (!free || o.level > free->level)) free = &o;
            }
            const bool slide = free != nullptr;
            if (!free) for (auto &o : voices) if (!o.held && (!free || o.level < free->level)) free = &o;
            if (!free) continue;
            const double from = free->step, level = free->level;
            *free = Oscillator{};
            free->pitch = p; free->held = true; free->step = 440 * std::exp2((p - 69) / 12.0) / rate; free->target = free->step;
            free->phase2 = 0.37; free->phase3 = 0.71;
            if (slide) { free->step = from; free->level = level; }
        }
    }
    static double blep(double t, double dt) {
        if (t < dt) { t /= dt; return t + t - t * t - 1; }
        if (t > 1 - dt) { t = (t - 1) / dt; return t * t + t + t + 1; }
        return 0;
    }
    static double saw(double &phase, double dt) {
        phase += dt; if (phase >= 1) phase -= 1;
        return 2 * phase - 1 - blep(phase, dt);
    }
    double carrier(int wave, double rate) {
        // The warm pad (wave 3) is the supersaw with a slow attack and release.
        const double attack = 1 / ((wave == 3 ? 0.08 : 0.005) * rate), release = 1 / ((wave == 3 ? 0.3 : 0.02) * rate);
        double sum = 0;
        for (auto &o : voices) {
            if (o.pitch < 0) continue;
            o.level = o.held ? std::min(1.0, o.level + attack) : std::max(0.0, o.level - release);
            if (o.level <= 0 && !o.held) { o.pitch = -1; continue; }
            if (o.step != o.target) o.step = glide >= 1 ? o.target : o.step + glide * (o.target - o.step);
            double x;
            if (wave == 1) {
                const double dt = o.step; o.phase += dt; if (o.phase >= 1) o.phase -= 1;
                double t = o.phase + 0.5; if (t >= 1) t -= 1;
                x = (o.phase < 0.5 ? 1.0 : -1.0) + blep(o.phase, dt) - blep(t, dt);
            } else if (wave == 2 || wave == 3) {
                x = (saw(o.phase, o.step) + saw(o.phase2, o.step * 1.00695) + saw(o.phase3, o.step * 0.99309)) / 1.7;
            } else x = saw(o.phase, o.step);
            sum += x * o.level;
        }
        return sum * 0.5;
    }
    float process(const VocoderDesign &d, float input) {
        glide = d.glide;
        double c = carrier(d.wave, d.rate);
        if (d.tilt != 0) { tiltLow += d.tiltCoef * (c - tiltLow); c += d.tilt * (c - tiltLow); }
        const double x = input;
        double wet = 0;
        if (d.mode == 0) {
            for (int i = 0; i < d.bands; i++) {
                auto &a = analysisState[size_t(i)];
                const double band = a[1].run(d.analysis[size_t(i)], a[0].run(d.analysis[size_t(i)], x));
                const double level = std::abs(band);
                auto &e = envelope[size_t(i)];
                e += (level > e ? d.attack : d.release) * (level - e);
                auto &s = synthesisState[size_t(i)];
                wet += s[1].run(d.synthesis[size_t(i)], s[0].run(d.synthesis[size_t(i)], c)) * e * d.bandGain[size_t(i)];
            }
            if (d.sibilance > 0) {
                const double high = sibilanceState.run(d.sibilanceHighPass, x);
                highPower += 0.002 * (high * high - highPower); allPower += 0.002 * (x * x - allPower);
                const double unvoiced = std::clamp((highPower / (allPower + 1e-12) - 0.3) / 0.4, 0.0, 1.0);
                wet += high * d.sibilance * unvoiced * 2;
            }
        } else {
            // Talkbox: pre-emphasised voice into the ring; a new LPC every hop.
            const double emphasised = x - 0.97 * emphasis; emphasis = x;
            ring[size_t(ringAt)] = float(emphasised); ringAt = (ringAt + 1) % TalkboxRing;
            if (++hopCounter >= d.hop) { hopCounter = 0; analyse(d); }
            carrierPower += 0.0005 * (c * c - carrierPower);
            gain += gainStep;
            double f = c * gain / std::sqrt(carrierPower + 1e-9);
            for (int m = d.order; m >= 1; m--) {
                k[size_t(m)] += kStep[size_t(m)];
                f -= k[size_t(m)] * backward[size_t(m - 1)];
                backward[size_t(m)] = k[size_t(m)] * f + backward[size_t(m - 1)];
            }
            backward[0] = f;
            if (!std::isfinite(f) || std::abs(f) > 8) { backward = {}; f = 0; }
            deemphasis = f + 0.97 * deemphasis;
            if (std::abs(deemphasis) < 1e-20) deemphasis = 0;
            wet = deemphasis;
            // The backward state can hold denormals in silence.
            for (auto &b : backward) if (std::abs(b) < 1e-24) b = 0;
        }
        return float(x * (1 - d.mix) + wet * d.mix);
    }
    void analyse(const VocoderDesign &d) {
        std::array<double, TalkboxOrder + 1> r{};
        const int start = (ringAt - d.window + TalkboxRing) % TalkboxRing;
        for (int lag = 0; lag <= d.order; lag++) {
            double sum = 0;
            for (int i = lag; i < d.window; i++) {
                const double a = ring[size_t((start + i) % TalkboxRing)] * d.hann[size_t(i)], b = ring[size_t((start + i - lag) % TalkboxRing)] * d.hann[size_t(i - lag)];
                sum += a * b;
            }
            r[size_t(lag)] = sum;
        }
        std::array<double, TalkboxOrder + 1> target{}, a{}, previous{};
        double error = r[0] * (1 + 1e-9) + 1e-12;
        const double energy = error;
        a[0] = 1;
        for (int m = 1; m <= d.order; m++) {
            double acc = r[size_t(m)];
            for (int j = 1; j < m; j++) acc += a[size_t(j)] * r[size_t(m - j)];
            double reflection = -acc / error;
            reflection = std::clamp(reflection, -0.995, 0.995);
            previous = a;
            for (int j = 1; j < m; j++) a[size_t(j)] = previous[size_t(j)] + reflection * previous[size_t(m - j)];
            a[size_t(m)] = reflection;
            target[size_t(m)] = reflection;
            error *= 1 - reflection * reflection;
        }
        for (int m = 1; m <= d.order; m++) kStep[size_t(m)] = (target[size_t(m)] - k[size_t(m)]) / d.hop;
        // The residual's RMS sets the level (the window's mean square), de-emphasis restores the tilt.
        const double wanted = energy > 1e-10 ? std::sqrt(std::max(0.0, error) / (0.375 * d.window)) : 0.0;
        gainStep = (wanted - gain) / d.hop;
    }
};

}  // namespace grilla
