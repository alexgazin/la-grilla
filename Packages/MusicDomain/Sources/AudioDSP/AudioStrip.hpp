#pragma once
// 60 · The audio lane strip (architect A1.3, group K): high-pass -> [live tune] -> [vocoder] -> 4-band
// EQ -> de-esser -> compressor -> saturation, then the fader, the pan and the post-fader sends
// (GrillaKernel.cpp). A design is computed on the control thread from an LGAudioLane and published with
// the audio layout; the state lives in the kernel (one StripState per lane, preallocated) and the
// audio thread only runs arithmetic on it: no allocation, locks, I/O or logging.
#include "Equalizer.hpp"
#include "GrillaKernel.h"
#include <algorithm>
#include <array>
#include <cmath>

namespace grilla {

constexpr double StripPi = 3.14159265358979323846;

// RBJ high-pass with Q = 1/sqrt(2) (Butterworth): -3 dB exactly at `hz`.
inline EQCoefficients stripHighPass(double rate, double hz) {
    if (!(hz > 0)) return {};
    const double w = 2 * StripPi * std::min(hz, rate * 0.45) / rate, c = std::cos(w), alpha = std::sin(w) / (2 * 0.70710678118654752);
    const double a0 = 1 + alpha;
    return {(1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0};
}

// The de-esser's band-pass detector (RBJ, constant 0 dB peak), as voiceDeess (VoiceChain.hpp).
inline EQCoefficients stripBandPass(double rate, double hz, double q) {
    const double w = 2 * StripPi * std::min(hz, rate * 0.45) / rate, c = std::cos(w), alpha = std::sin(w) / (2 * q);
    const double a0 = 1 + alpha;
    return {alpha / a0, 0, -alpha / a0, -2 * c / a0, (1 - alpha) / a0};
}

// The 2x oversampler's half-band FIR: 47 taps, Kaiser beta 6.76 (about 70 dB from 28.5 kHz at 96 kHz),
// passband to 19.5 kHz. Odd offsets from the centre are zero except the centre (0.5), so only the 24
// even-index taps are kept. Built once, before any audio thread runs (LGKernel's constructor).
inline const std::array<double, 24> &halfbandTaps() {
    static const std::array<double, 24> taps = [] {
        std::array<double, 24> t{};
        const auto bessel = [](double x) { double sum = 1, term = 1; for (int k = 1; k < 40; k++) { term *= (x / (2 * k)) * (x / (2 * k)); sum += term; } return sum; };
        const double beta = 6.76, norm = bessel(beta);
        double total = 0.5;
        for (int k = 0; k < 24; k++) {
            const int n = 2 * k, offset = n - 23;
            const double sinc = std::sin(0.5 * StripPi * offset) / (StripPi * offset);
            const double r = double(offset) / 23.0;
            t[size_t(k)] = sinc * bessel(beta * std::sqrt(std::max(0.0, 1 - r * r))) / norm;
            total += t[size_t(k)];
        }
        for (auto &value : t) value *= 0.5 / (total - 0.5);   // the even taps sum to 0.5, the centre is 0.5: DC gain 1
        return t;
    }();
    return taps;
}

// log(cosh(x)), the antiderivative of tanh, without overflow.
inline double logCosh(double x) { x = std::abs(x); return x + std::log1p(std::exp(-2 * x)) - 0.69314718055994531; }

// Saturation: tanh with first-order antiderivative anti-aliasing, run at 2x through the half-band
// pair. A pure delay of OversampleLatency frames at the base rate (the lane reads its clips that much
// earlier, so a saturated lane stays aligned with the others).
constexpr int OversampleLatency = 23;
struct Oversampler {
    // Histories kept twice over (a write at i and i + N), so every window is contiguous: newest first.
    std::array<double, 48> input{}, evenOut{};
    std::array<double, 26> oddOut{};
    int at = 0, odd = 0;
    double previous = 0, previousF = 0;   // logCosh(previous), kept from the last call
    void reset() { input = {}; evenOut = {}; oddOut = {}; at = 0; odd = 0; previous = 0; previousF = 0; }
    double shape(double x, double drive) {
        const double u = x * drive, d = u - previous, f = logCosh(u);
        const double y = std::abs(d) < 1e-5 ? std::tanh(0.5 * (u + previous)) : (f - previousF) / d;
        previous = u; previousF = f;
        return y / drive;
    }
    float process(float x, double drive) {
        const auto &h = halfbandTaps();
        at = at == 0 ? 23 : at - 1;        // input[at + k] is x[n - k]
        input[size_t(at)] = input[size_t(at + 24)] = x;
        const double *window = input.data() + at;
        double even = 0;
        for (int k = 0; k < 24; k++) even += h[size_t(k)] * window[k];
        even *= 2;
        const double s0 = shape(even, drive), s1 = shape(window[11], drive);
        evenOut[size_t(at)] = evenOut[size_t(at + 24)] = s0;
        odd = odd == 0 ? 12 : odd - 1;
        oddOut[size_t(odd)] = oddOut[size_t(odd + 13)] = s1;
        const double *evens = evenOut.data() + at;
        double y = 0.5 * oddOut[size_t(odd + 12)];
        for (int k = 0; k < 24; k++) y += h[size_t(k)] * evens[k];
        return float(y);
    }
};

// One biquad with the EQChannel crossfade on a change (the strip's high-pass).
struct BiquadChannel {
    struct Stage {
        EQCoefficients c{}; double z1 = 0, z2 = 0; bool on = false;
        double run(double x) {
            if (!on) return x;
            const double y = x * c.b0 + z1;
            z1 = c.b1 * x - c.a1 * y + z2; z2 = c.b2 * x - c.a2 * y;
            if (std::abs(z1) < 1e-24) z1 = 0;
            if (std::abs(z2) < 1e-24) z2 = 0;
            return y;
        }
    };
    Stage current{}, previous{}; int fade = 0, total = 1;
    void set(bool on, const EQCoefficients &c, int frames, bool reset) {
        if (!reset && current.on == on && (!on || current.c == c)) return;
        previous = current; current = Stage{}; current.c = c; current.on = on;
        total = frames; fade = reset ? 0 : frames;
    }
    float process(float input) {
        const double x = current.run(input);
        if (!fade) return float(x);
        const double weight = double(fade--) / total;
        return float(x + (previous.run(input) - x) * weight);
    }
};

// A lane's strip as the control thread designed it.
struct StripDesign {
    bool modern = false, stereo = false;
    float gain = 0, panLeft = 0, panRight = 0;   // fader; pan: mono the 54 equal-power law, stereo a balance
    bool highPass = false; EQCoefficients highPassCoefficients{};
    bool eq = false; EQCurve eqCurve{};
    bool deess = false; double deessThresholdDB = 0, deessMaxDB = 0, deessCos = 1, deessSin = 0; EQCoefficients deessDetector{};
    bool comp = false; double compThresholdDB = 0, compRatio = 1, compKneeDB = 0, compMakeupDB = 0, compAttack = 1, compRelease = 1;
    bool saturation = false; double drive = 1;
    float sendRoom = 0, sendDelay = 0;
    int latency = 0;   // frames of delay the strip adds (the saturation's oversampling)
};

// The 54 lane gain: off below -61 dB or when muted.
inline float stripGain(float db, int audible) { return audible && db > -61 ? std::pow(10.f, std::clamp(db, -60.f, 6.f) / 20) : 0; }

// Whether an LGAudioLane is the 54 lane (zero apart from gain, pan and audible).
inline bool laneIsClassic(const LGAudioLane &lane) {
    if (lane.stereo != 0 || lane.highPassHz != 0 || lane.deessMaxDB != 0 || lane.compRatio > 1 || lane.saturation != 0 || lane.sendRoom != 0 || lane.sendDelay != 0) return false;
    for (const auto &band : lane.eq) if (band.kind != 0) return false;
    return true;
}

// Ranges of every LGAudioLane field (GrillaKernel.h); a disabled stage ignores its other fields.
inline bool laneValid(const LGAudioLane &l) {
    const auto finite = [](float v) { return std::isfinite(v); };
    if (!finite(l.gainDB) || !finite(l.pan) || l.pan < -1 || l.pan > 1 || (l.stereo != 0 && l.stereo != 1)) return false;
    if (!finite(l.highPassHz) || (l.highPassHz != 0 && (l.highPassHz < 20 || l.highPassHz > 1000))) return false;
    for (const auto &b : l.eq) {
        if (b.kind < 0 || b.kind > 5) return false;
        if (b.kind && (!(b.frequency >= 20 && b.frequency <= 20000) || !(b.q >= 0.25f && b.q <= 8) || !(b.gainDB >= -18 && b.gainDB <= 18))) return false;
    }
    if (!finite(l.deessMaxDB) || l.deessMaxDB < 0 || l.deessMaxDB > 24) return false;
    if (l.deessMaxDB > 0 && (!(l.deessHz >= 1000 && l.deessHz <= 16000) || !(l.deessThresholdDB >= -80 && l.deessThresholdDB <= 0))) return false;
    if (!finite(l.compRatio)) return false;
    if (l.compRatio > 1 && (l.compRatio > 40 || !(l.compThresholdDB >= -80 && l.compThresholdDB <= 0) || !(l.compAttackMs >= 0.01f && l.compAttackMs <= 500)
                            || !(l.compReleaseMs >= 1 && l.compReleaseMs <= 5000) || !(l.compKneeDB >= 0 && l.compKneeDB <= 24) || !(l.compMakeupDB >= -24 && l.compMakeupDB <= 24))) return false;
    if (!(l.saturation >= 0 && l.saturation <= 1) || !(l.sendRoom >= 0 && l.sendRoom <= 1) || !(l.sendDelay >= 0 && l.sendDelay <= 1)) return false;
    return true;
}

inline StripDesign designStrip(const LGAudioLane &l, double rate) {
    StripDesign d;
    d.modern = !laneIsClassic(l);
    d.stereo = l.stereo != 0;
    d.gain = stripGain(l.gainDB, l.audible);
    if (d.stereo) { d.panLeft = std::min(1.f, 1 - l.pan); d.panRight = std::min(1.f, 1 + l.pan); }
    else { const float angle = (std::clamp(l.pan, -1.f, 1.f) + 1) * float(StripPi / 4); d.panLeft = std::cos(angle); d.panRight = std::sin(angle); }
    if (l.highPassHz > 0) { d.highPass = true; d.highPassCoefficients = stripHighPass(rate, l.highPassHz); }
    for (size_t i = 0; i < 4; i++) d.eqCurve[i] = eqDesign(l.eq[i], rate);
    d.eq = d.eqCurve != EQCurve{};
    if (l.deessMaxDB > 0) {
        d.deess = true; d.deessThresholdDB = l.deessThresholdDB; d.deessMaxDB = l.deessMaxDB;
        d.deessDetector = stripBandPass(rate, std::min(double(l.deessHz) * 1.4, rate * 0.45), 1.2);
        const double w = 2 * StripPi * std::min(double(l.deessHz), rate * 0.45) / rate;
        d.deessCos = std::cos(w); d.deessSin = std::sin(w);
    }
    if (l.compRatio > 1) {
        d.comp = true; d.compThresholdDB = l.compThresholdDB; d.compRatio = l.compRatio; d.compKneeDB = l.compKneeDB; d.compMakeupDB = l.compMakeupDB;
        // Ballistics on the gain, stepped every 8 frames.
        d.compAttack = 1 - std::exp(-8 / (rate * double(l.compAttackMs) / 1000));
        d.compRelease = 1 - std::exp(-8 / (rate * double(l.compReleaseMs) / 1000));
    }
    if (l.saturation > 0) { d.saturation = true; d.drive = 1 + 4 * double(l.saturation); d.latency = OversampleLatency; }
    d.sendRoom = l.sendRoom; d.sendDelay = l.sendDelay;
    return d;
}

// The compressor's static curve: gain change in dB (<= 0) for a detector level in dB, soft knee.
inline double compressorCurve(double levelDB, double thresholdDB, double ratio, double kneeDB) {
    const double over = levelDB - thresholdDB, slope = 1 / ratio - 1;
    if (kneeDB > 0 && std::abs(over) <= kneeDB / 2) { const double x = over + kneeDB / 2; return slope * x * x / (2 * kneeDB); }
    return over > 0 ? slope * over : 0;
}

// One lane's strip state (audio thread only).
struct StripState {
    BiquadChannel highPassL{}, highPassR{};
    EQChannel eqL{}, eqR{};
    // De-esser: band detector on the linked (mid) signal, peak envelope, smoothed reduction, high shelf.
    double dz1 = 0, dz2 = 0, deessEnvelope = 0, deessApplied = 0; EQCoefficients shelf{}; std::array<double, 2> sz1{}, sz2{}; int deessCounter = 0;
    double deessAttack = 0, deessRelease = 0, deessSmooth = 0;
    // Compressor: RMS detector (10 ms mean square), the static curve every 8 frames with attack/release
    // ballistics on the reduction, the gain interpolated across the 8 frames.
    double compPower = 0, compReduction = 0, compGain = 1, compStep = 0, compAverage = 0; int compCounter = 0;
    Oversampler satL{}, satR{};
    float roomLevel = 0, delayLevel = 0;
    bool seen = false;
    void prepare(double rate) {
        deessAttack = std::exp(-1 / (rate * 0.002)); deessRelease = std::exp(-1 / (rate * 0.06)); deessSmooth = std::exp(-1 / (rate * 0.003));
        compAverage = 1 - std::exp(-1 / (rate * 0.01));
    }
    // Starts from silence (Play, a seek): the strip then equals an export from the same start.
    void reset() {
        // Copies: the channels clear `current` before they read what they are given.
        const EQCoefficients highPass = highPassL.current.c; const bool highPassOn = highPassL.current.on;
        const EQCurve eq = eqL.current.curve;
        highPassL.set(highPassOn, highPass, 1, true); highPassR.set(highPassOn, highPass, 1, true);
        eqL.set(eq, 1, true); eqR.set(eq, 1, true);
        dz1 = dz2 = deessEnvelope = deessApplied = 0; shelf = {}; sz1 = {}; sz2 = {}; deessCounter = 0;
        compPower = 0; compReduction = 0; compGain = 1; compStep = 0; compCounter = 0;
        satL.reset(); satR.reset();
    }
    // A new design: filters crossfade over 8 ms; levels glide in render.
    void adopt(const StripDesign &d, double rate) {
        const int frames = std::max(1, int(rate * 0.008));
        const bool first = !seen; seen = true;
        highPassL.set(d.highPass, d.highPassCoefficients, frames, first); highPassR.set(d.highPass, d.highPassCoefficients, frames, first);
        eqL.set(d.eq ? d.eqCurve : EQCurve{}, frames, first); eqR.set(d.eq ? d.eqCurve : EQCurve{}, frames, first);
        if (first) { roomLevel = d.sendRoom; delayLevel = d.sendDelay; }
        // A stage switched on starts from rest, not from what it held when it was last on.
        if (d.deess && !deessWas) { dz1 = dz2 = deessEnvelope = deessApplied = 0; shelf = {}; sz1 = {}; sz2 = {}; deessCounter = 0; }
        if (d.comp && !compWas) { compPower = 0; compReduction = 0; compGain = 1; compStep = 0; compCounter = 0; }
        if (d.saturation && !satWas) { satL.reset(); satR.reset(); }
        deessWas = d.deess; compWas = d.comp; satWas = d.saturation;
    }
    bool deessWas = false, compWas = false, satWas = false;
    void deess(const StripDesign &d, float &l, float &r, bool stereo) {
        const double mid = stereo ? 0.5 * (double(l) + double(r)) : double(l);
        const auto &c = d.deessDetector;
        const double band = mid * c.b0 + dz1;
        dz1 = c.b1 * mid - c.a1 * band + dz2; dz2 = c.b2 * mid - c.a2 * band;
        const double level = std::abs(band);
        deessEnvelope = level > deessEnvelope ? deessAttack * deessEnvelope + (1 - deessAttack) * level : deessRelease * deessEnvelope + (1 - deessRelease) * level;
        const double db = 20 * std::log10(std::max(1e-9, deessEnvelope));
        const double target = std::min(d.deessMaxDB, std::max(0.0, db - d.deessThresholdDB));
        deessApplied = deessSmooth * deessApplied + (1 - deessSmooth) * target;
        if ((deessCounter++ & 31) == 0) {
            // High shelf at the de-esser frequency, slope 1, gain -applied (the voiceDeess law).
            const double a = std::pow(10, -deessApplied / 40), alpha = d.deessSin / 2 * std::sqrt(2.0), root = 2 * std::sqrt(a) * alpha, cw = d.deessCos;
            const double a0 = (a + 1) - (a - 1) * cw + root;
            shelf = {a * ((a + 1) + (a - 1) * cw + root) / a0, -2 * a * ((a - 1) + (a + 1) * cw) / a0, a * ((a + 1) + (a - 1) * cw - root) / a0,
                     2 * ((a - 1) - (a + 1) * cw) / a0, ((a + 1) - (a - 1) * cw - root) / a0};
        }
        float *channels[2] = {&l, &r};
        for (int i = 0; i < (stereo ? 2 : 1); i++) {
            const double x = *channels[i], y = x * shelf.b0 + sz1[size_t(i)];
            sz1[size_t(i)] = shelf.b1 * x - shelf.a1 * y + sz2[size_t(i)]; sz2[size_t(i)] = shelf.b2 * x - shelf.a2 * y;
            *channels[i] = float(y);
        }
        if (std::abs(dz1) < 1e-24) dz1 = 0;
        if (std::abs(dz2) < 1e-24) dz2 = 0;
    }
    void compress(const StripDesign &d, float &l, float &r, bool stereo) {
        const double power = stereo ? 0.5 * (double(l) * l + double(r) * r) : double(l) * l;
        compPower += compAverage * (power - compPower);
        if ((compCounter++ & 7) == 0) {
            const double wanted = compressorCurve(10 * std::log10(compPower + 1e-20), d.compThresholdDB, d.compRatio, d.compKneeDB);
            compReduction += (wanted < compReduction ? d.compAttack : d.compRelease) * (wanted - compReduction);
            const double target = std::pow(10, (compReduction + d.compMakeupDB) / 20);
            compStep = (target - compGain) / 8;
        }
        compGain += compStep;
        l = float(l * compGain);
        if (stereo) r = float(r * compGain);
    }
};

}  // namespace grilla
