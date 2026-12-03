// 60 · Live tune: the per-lane real-time pitch-correction insert (architect A2.2), group T; group K
// wires it into the audio strip (clips or monitored input -> [live tune] -> high-pass -> ...).
//
// What it does, per lane (mono or stereo, the channels share one pitch analysis and one set of marks):
//   1. Detection, causal: the mono sum is low-passed and decimated to about 8 kHz; YIN (CMNDF,
//      threshold 0.12) over a window of 1/minHz with lags up to 1/minHz runs every 4 ms; the period
//      is then refined at the full rate (difference function around the coarse lag, parabolic).
//      Voiced when the aperiodicity is under 0.25 and the window is above -50 dBFS (two hops to
//      switch either way); a jump of more than 0.7 octave in one hop needs a second hop to agree.
//   2. Target: MIDI = 69 + 12 log2(f / referenceHz); the nearest pitch whose class is in the mask
//      (the song's scale or PitchSet, which covers the 9 handpan layouts, or the chord tones at the
//      current tick, which the caller passes per block). Leaving a target needs 15 cents past the
//      midpoint held for 40 ms; robot (retuneMs < 1) needs neither; a target that leaves the mask
//      (a chord change) is dropped at once.
//   3. Correction in cents = target - p, where p blends the 3 Hz low-passed pitch (vibrato kept)
//      and the raw pitch by keepVibrato; smoothed with tau = retuneMs (0 robot ... 400 natural). The
//      output pitch is f0 * 2^(cents / 1200).
//   4. TD-PSOLA (PSOLA.hpp): analysis marks one period apart on peaks of the signal low-passed at
//      1.5 f0; Hann grains of two periods; synthesis marks spaced by the output period; a formant
//      shift resamples each grain by 2^(formantSemitones / 12); fractional marks are read with
//      4-point Hermite interpolation. Unvoiced or low-confidence audio passes dry, with a 10 ms
//      crossfade either way. mix blends the corrected and the dry signal.
//   5. Constant latency: the output is always the input delayed by L = ceil(rate / minHz) frames
//      (high 150 Hz: 320 frames at 48 kHz, 6.7 ms; mid 100 Hz: 480, 10 ms; low 70 Hz: 686, 14.3 ms),
//      voiced or not, so playback can read the lane L frames early (plugin delay compensation).
//      A grain needs one period of input after its mark, so for notes below 2 minHz the corrected
//      voice may sit up to (2 T0 - L) later than the dry one (under 4 ms over the corpus ranges).
//
// LGLiveTune (GrillaKernel.h) as the insert reads it. enabled, applyOnPlayback, applyOnMonitor and
// followChords are the caller's (group K) business: it calls process() only where the tune applies,
// passes chordMaskAt(...) as the mask when followChords is set, and keeps a disabled lane on the
// 54 path (no insert, no delay: bit-identical). pitchClassMask: 12 bits, 0 = every semitone.
// retuneMs 0...2000 (< 1 = robot). keepVibrato 0...1. minHz: 0 = 100, else 50...400 (sets the
// latency). maxHz: 0 = 1000, else 2 minHz...1600. formantSemitones -12...12. mix 0...1 is the wet
// share as given (0 = dry but still delayed; the domain's nil maps to 1). referenceHz: A4, 400...480,
// else 440.
//
// Group K, wiring: one LiveTune per lane, init() at kernel creation (or when a lane first enables the
// tune, then published to the audio thread); lg_audio_tune publishes the LGLiveTune and the audio
// thread calls setParams() at the next block; lg_tune_latency returns latencyFrames(rate, minHz)
// for an enabled lane (0 otherwise); playback clips on a tuned lane read latencyFrames() early.
//
// Threads and memory. init() allocates everything (about 0.45 MB at 48 kHz, sized for minHz down
// to 50 Hz) and belongs on the control thread. setParams(), reset() and process() never allocate,
// lock, log or do I/O and are for the audio thread (setParams at a block boundary). Deterministic:
// the same input, parameters and block boundaries give the same output; the output does not
// depend on how the input is cut into blocks.
#pragma once
#include "GrillaKernel.h"
#include "PSOLA.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace lgtune {

enum { kMaxChannels = 2, kMarkSlots = 128 };
constexpr float kMinHzFloor = 50.0f, kMinHzCeiling = 400.0f;

// minHz as the insert uses it: 0, negative or not finite = 100 Hz (the mid range), else 50...400.
inline float effectiveMinHz(float minHz) {
    if (!std::isfinite(minHz) || minHz <= 0) return 100.0f;
    return std::min(kMinHzCeiling, std::max(kMinHzFloor, minHz));
}
// The constant look-ahead in frames: ceil(rate / minHz). lg_tune_latency reports this.
inline int latencyFrames(double rate, float minHz) {
    if (!(rate > 0)) return 0;
    return int(std::ceil(rate / double(effectiveMinHz(minHz)) - 1e-9));
}
// The 12-bit mask in force at `tick` with followChords: the chord whose [tick, tick + duration)
// holds it (chords sorted by tick), else `fallback` (the song's mask). Audio-thread safe.
inline int32_t chordMaskAt(const LGTuneChord *chords, int count, int64_t tick, int32_t fallback) {
    if (!chords || count <= 0) return fallback;
    int lo = 0, hi = count - 1, found = -1;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        if (int64_t(chords[mid].tick) <= tick) { found = mid; lo = mid + 1; } else hi = mid - 1;
    }
    if (found < 0) return fallback;
    const LGTuneChord &c = chords[found];
    if (tick >= int64_t(c.tick) + int64_t(c.duration) || (c.pitchClassMask & 0xFFF) == 0) return fallback;
    return c.pitchClassMask & 0xFFF;
}

class LiveTune {
public:
    // What the insert decided on its last hop (audio thread; the caller copies them to atomics for
    // a UI).
    struct State {
        int voiced = 0;
        float hz = 0;          // detected f0 (0 = unvoiced)
        float aperiodicity = 1;
        int target = -1;       // MIDI note it corrects to (-1 = none)
        float cents = 0;       // smoothed correction applied
        float outputHz = 0;    // f0 after correction
    };

    // Control thread: allocates for `rate` (8 000...192 000 Hz) and up to kMaxChannels channels.
    bool init(double sampleRate, int channelCount) {
        if (!(sampleRate >= 8000 && sampleRate <= 192000) || channelCount < 1 || channelCount > kMaxChannels) return false;
        rate = sampleRate;
        channels = channelCount;
        decimation = std::max(1, int(std::lround(rate / 8000.0)));
        decRate = rate / decimation;
        hopDec = std::max(8, int(std::lround(decRate * 0.004)));
        const int floorL = lgtune::latencyFrames(rate, kMinHzFloor);
        ringSize = 1;
        while (ringSize < int64_t(8) * floorL + 1024) ringSize <<= 1;
        ringMask = ringSize - 1;
        const int floorTauDec = int(std::ceil(decRate / kMinHzFloor)) + 2;
        decSize = 1;
        while (decSize < int64_t(2) * floorTauDec + hopDec + 64) decSize <<= 1;
        decMask = decSize - 1;
        for (int c = 0; c < kMaxChannels; ++c) {
            input[c].assign(size_t(ringSize), 0.0f);
            acc[c].assign(size_t(ringSize), 0.0f);
        }
        mono.assign(size_t(ringSize), 0.0f);
        low.assign(size_t(ringSize), 0.0f);
        weight.assign(size_t(ringSize), 0.0f);
        dec.assign(size_t(decSize), 0.0f);
        spanDec.assign(size_t(2 * floorTauDec + 8), 0.0f);
        diff.assign(size_t(floorTauDec + 8), 0.0f);
        spanFull.assign(size_t(3 * floorL + 4 * decimation + 16), 0.0f);
        ready = true;
        LGLiveTune defaults{};
        defaults.enabled = 1;
        defaults.applyOnPlayback = 1;
        defaults.applyOnMonitor = 1;
        defaults.pitchClassMask = 0xFFF;
        defaults.retuneMs = 0;
        defaults.minHz = 100;
        defaults.maxHz = 1000;
        defaults.mix = 1;
        defaults.referenceHz = 440;
        params = LGLiveTune{};
        setParams(defaults);
        return true;
    }
    bool initialized() const { return ready; }

    // Audio thread at a block boundary (or control thread before the first block). Never allocates.
    // A new minHz changes the latency and clears the insert's state; other fields apply smoothly.
    void setParams(const LGLiveTune &t) {
        if (!ready) return;
        const int newLatency = lgtune::latencyFrames(rate, t.minHz);
        const bool clear = newLatency != latency;
        params = t;
        minHz = effectiveMinHz(t.minHz);
        maxHz = (std::isfinite(t.maxHz) && t.maxHz > 0) ? std::min(1600.0f, std::max(2.0f * minHz, t.maxHz)) : 1000.0f;
        maxHz = std::min(maxHz, float(0.3 * decRate));
        latency = newLatency;
        tauMaxDec = int(std::ceil(decRate / minHz)) + 1;
        tauMinDec = std::max(2, int(std::floor(decRate / maxHz)));
        windowDec = tauMaxDec;
        retuneMs = std::isfinite(t.retuneMs) ? std::max(0.0f, std::min(2000.0f, t.retuneMs)) : 0.0f;
        robot = retuneMs < 1.0f;
        const double hopSeconds = double(hopDec * decimation) / rate;
        retuneAlpha = robot ? 1.0f : float(1.0 - std::exp(-hopSeconds / (double(retuneMs) / 1000.0)));
        keepVibrato = std::isfinite(t.keepVibrato) ? std::max(0.0f, std::min(1.0f, t.keepVibrato)) : 0.0f;
        const float formant = std::isfinite(t.formantSemitones) ? std::max(-12.0f, std::min(12.0f, t.formantSemitones)) : 0.0f;
        resample = std::pow(2.0, double(formant) / 12.0);
        mix = std::isfinite(t.mix) ? std::max(0.0f, std::min(1.0f, t.mix)) : 1.0f;
        reference = (std::isfinite(t.referenceHz) && t.referenceHz >= 400 && t.referenceHz <= 480) ? t.referenceHz : 440.0f;
        holdHops = std::max(1, int(std::ceil(0.04 / hopSeconds - 1e-9)));
        // The pitch low-pass (3 Hz, Butterworth) runs at the hop rate.
        pitchLow.lowpass(3.0, 0.7071, 1.0 / hopSeconds);
        if (clear) reset();
    }
    const LGLiveTune &parameters() const { return params; }
    int latencyFrames() const { return latency; }
    double sampleRate() const { return rate; }
    const State &state() const { return last; }

    // Audio thread. Clears every buffer and the analysis (bounded memset, no allocation).
    void reset() {
        if (!ready) return;
        for (int c = 0; c < kMaxChannels; ++c) {
            std::fill(input[c].begin(), input[c].end(), 0.0f);
            std::fill(acc[c].begin(), acc[c].end(), 0.0f);
        }
        std::fill(mono.begin(), mono.end(), 0.0f);
        std::fill(low.begin(), low.end(), 0.0f);
        std::fill(weight.begin(), weight.end(), 0.0f);
        std::fill(dec.begin(), dec.end(), 0.0f);
        aa1.clear(); aa2.clear(); markLow.clear(); pitchLow.clear();
        markLow.lowpass(1000.0, 0.7071, rate);
        aa1.lowpass(0.35 * decRate, 0.5412, rate);
        aa2.lowpass(0.35 * decRate, 1.3066, rate);
        n = 0; nDec = 0; decPhase = 0;
        voiced = false; voicedRun = unvoicedRun = 0; jumpRun = 0;
        hz = 0; period = 0; aperiodicity = 1; pitchSmooth = 0; target = -1; pendingTarget = -1; pendingHops = 0;
        cents = 0; outHz = 0;
        marking = false; markCount = 0; markHead = 0; lastMark = 0;
        synth = false; nextSynth = 0; wet = 0;
        last = State{};
    }

    // Audio thread: tunes `frames` samples of `channelCount` planar channels in place (channelCount
    // <= the init count; extra channels are left alone). mask is the 12-bit pitch-class mask in force
    // for this block (song scale, or chordMaskAt with followChords). bypass = 1 outputs the input
    // delayed by the latency (the lane stays aligned while the tune is paused).
    void process(float *const *io, int channelCount, int frames, int32_t mask, int bypass = 0) {
        if (!ready || !io || frames <= 0) return;
        const int ch = std::max(1, std::min(channelCount, channels));
        blockMask = (mask & 0xFFF) ? (mask & 0xFFF) : 0xFFF;
        const float fade = float(1.0 / (0.010 * rate));
        for (int i = 0; i < frames; ++i) {
            float sum = 0;
            for (int c = 0; c < ch; ++c) {
                float x = io[c][i];
                x = std::isfinite(x) ? std::max(-4.0f, std::min(4.0f, x)) : 0.0f;
                input[c][size_t(n & ringMask)] = x;
                sum += x;
            }
            const float m = sum / float(ch);
            mono[size_t(n & ringMask)] = m;
            low[size_t(n & ringMask)] = markLow.run(m);
            const float d = aa2.run(aa1.run(m));
            ++n;
            if (++decPhase >= decimation) {
                decPhase = 0;
                dec[size_t(nDec & decMask)] = d;
                ++nDec;
                if (nDec % hopDec == 0) detect();
            }
            if (!bypass) {
                updateMarks();
                synthesize();
            }
            // Emit output index n - 1 - latency.
            const int64_t out = n - 1 - latency;
            const size_t slot = size_t(out & ringMask);
            const float target01 = (!bypass && synth && voiced) ? 1.0f : 0.0f;
            if (wet < target01) wet = std::min(target01, wet + fade);
            else if (wet > target01) wet = std::max(target01, wet - fade);
            const float norm = 1.0f / std::max(1.0f, weight[slot]);
            const float g = wet * mix;
            for (int c = 0; c < ch; ++c) {
                const float dry = out >= 0 ? input[c][slot] : 0.0f;
                const float tuned = acc[c][slot] * norm;
                io[c][i] = dry + (tuned - dry) * g;
                acc[c][slot] = 0;
            }
            weight[slot] = 0;
            if (wet <= 0 && !voiced && synth) { synth = false; marking = false; markCount = 0; }
        }
        aa1.flush(); aa2.flush(); markLow.flush(); pitchLow.flush();
    }

private:
    struct Mark { int64_t position; float period; };

    double rate = 48000, decRate = 8000;
    int channels = 1, decimation = 6, hopDec = 32;
    int64_t ringSize = 0, ringMask = 0, decSize = 0, decMask = 0;
    bool ready = false;
    LGLiveTune params{};
    float minHz = 100, maxHz = 1000, retuneMs = 0, retuneAlpha = 1, keepVibrato = 0, mix = 1, reference = 440;
    double resample = 1;
    bool robot = true;
    int latency = 0, tauMaxDec = 0, tauMinDec = 2, windowDec = 0, holdHops = 10;
    int32_t blockMask = 0xFFF;

    std::vector<float> input[kMaxChannels], acc[kMaxChannels], mono, low, weight, dec, spanDec, diff, spanFull;
    lgpsola::Biquad aa1, aa2, markLow, pitchLow;
    int64_t n = 0, nDec = 0;
    int decPhase = 0;

    bool voiced = false;
    int voicedRun = 0, unvoicedRun = 0, jumpRun = 0;
    float hz = 0, aperiodicity = 1, pitchSmooth = 0, cents = 0, outHz = 0;
    double period = 0;
    int target = -1, pendingTarget = -1, pendingHops = 0;

    bool marking = false;
    Mark marks[kMarkSlots] = {};
    int markCount = 0, markHead = 0;  // markHead = index of the next write
    int64_t lastMark = 0;

    bool synth = false;
    double nextSynth = 0;
    float wet = 0;
    State last;

    // --- Detection (every hop of the decimated signal) -------------------------------------------
    void detect() {
        const int span = windowDec + tauMaxDec;
        if (nDec < span) return;
        const int64_t start = nDec - span;
        double energy = 0;
        for (int j = 0; j < span; ++j) {
            float v = dec[size_t((start + j) & decMask)];
            spanDec[size_t(j)] = v;
            energy += double(v) * v;
        }
        const float levelDB = float(10.0 * std::log10(energy / span + 1e-20));
        // YIN difference function and its cumulative-mean normalisation.
        const float *x = spanDec.data();
        double running = 0;
        diff[0] = 1.0f;
        int chosen = -1;
        for (int tau = 1; tau <= tauMaxDec; ++tau) {
            double s = 0;
            for (int j = 0; j < windowDec; ++j) {
                float e = x[j] - x[j + tau];
                s += double(e) * e;
            }
            running += s;
            diff[size_t(tau)] = running > 0 ? float(s * tau / running) : 1.0f;
        }
        for (int tau = tauMinDec; tau < tauMaxDec; ++tau) {
            if (diff[size_t(tau)] < 0.12f) {
                while (tau + 1 < tauMaxDec && diff[size_t(tau + 1)] < diff[size_t(tau)]) ++tau;
                chosen = tau;
                break;
            }
        }
        if (chosen < 0) {
            float best = 1e9f;
            for (int tau = tauMinDec; tau < tauMaxDec; ++tau) if (diff[size_t(tau)] < best) { best = diff[size_t(tau)]; chosen = tau; }
        }
        bool candidate = false;
        double newPeriod = 0;
        float ap = 1;
        if (chosen > 0) {
            ap = diff[size_t(chosen)];
            double coarse = chosen;
            if (chosen > 1 && chosen < tauMaxDec) {
                float a = diff[size_t(chosen - 1)], b = diff[size_t(chosen)], c = diff[size_t(chosen + 1)];
                float den = a - 2 * b + c;
                if (den > 0) coarse += 0.5 * double(a - c) / den;
            }
            newPeriod = refine(coarse * decimation);
            double f = newPeriod > 0 ? rate / newPeriod : 0;
            candidate = ap < 0.25f && levelDB > -50.0f && f >= minHz * 0.97 && f <= maxHz * 1.03;
        }
        // Octave-jump guard: a jump of more than 0.7 octave while voiced needs a second hop.
        if (candidate && voiced && hz > 0) {
            double jump = std::fabs(std::log2((rate / newPeriod) / hz));
            if (jump > 0.7) {
                if (++jumpRun < 2) { candidate = false; ap = aperiodicity; }
            } else jumpRun = 0;
        } else jumpRun = 0;
        aperiodicity = ap;
        bool onset = false;
        if (candidate) {
            unvoicedRun = 0;
            ++voicedRun;
            if (!voiced && voicedRun >= 2) { voiced = true; onset = true; }
        } else {
            voicedRun = 0;
            if (voiced && ++unvoicedRun >= 2) voiced = false;
        }
        if (candidate) {
            period = newPeriod;
            hz = float(rate / newPeriod);
            markLow.lowpass(std::min(1.5 * hz, 0.4 * rate), 0.7071, rate);
            // Before the first mark of a voiced run, the recent history is filtered again with this
            // low-pass (bounded: six periods), so every mark of the run sits at the same phase.
            if (!marking) {
                const int64_t from = std::max<int64_t>(0, n - std::min<int64_t>(int64_t(6.0 * period) + 64, ringSize - 64));
                markLow.clear();
                markLow.prime(mono[size_t(from & ringMask)]);
                for (int64_t i = from; i < n; ++i) low[size_t(i & ringMask)] = markLow.run(mono[size_t(i & ringMask)]);
            }
        }
        if (!voiced) {
            last.voiced = 0; last.hz = 0; last.aperiodicity = aperiodicity; last.outputHz = 0;
            return;
        }
        // Target and correction.
        const float raw = 69.0f + 12.0f * std::log2(hz / reference);
        if (onset) {
            pitchLow.prime(raw);  // the 3 Hz low-pass starts settled at the current pitch
            pitchSmooth = raw;
            target = -1;
            pendingTarget = -1;
            pendingHops = 0;
        } else {
            pitchSmooth = pitchLow.run(raw);
            if (std::fabs(raw - pitchSmooth) > 1.5f) {  // a leap: restart the low-pass at the new pitch
                pitchLow.prime(raw);
                pitchSmooth = raw;
            }
        }
        const float p = keepVibrato * pitchSmooth + (1.0f - keepVibrato) * raw;
        const int nearest = lgpsola::nearestAllowed(p, blockMask);
        const bool valid = target >= 0 && lgpsola::allowed(target, blockMask);
        if (robot || !valid) {
            target = nearest;
            pendingHops = 0;
        } else if (nearest != target) {
            const float mid = 0.5f * float(target + nearest);
            const bool past = nearest > target ? p > mid + 0.15f : p < mid - 0.15f;
            if (past) {
                if (nearest == pendingTarget) ++pendingHops; else { pendingTarget = nearest; pendingHops = 1; }
                if (pendingHops >= holdHops) { target = nearest; pendingHops = 0; }
            } else pendingHops = 0;
        } else pendingHops = 0;
        const float wanted = std::max(-1200.0f, std::min(1200.0f, (float(target) - p) * 100.0f));
        if (onset) cents = robot ? wanted : 0.0f;
        else cents += (wanted - cents) * retuneAlpha;
        outHz = hz * float(std::pow(2.0, double(cents) / 1200.0));
        last.voiced = 1; last.hz = hz; last.aperiodicity = aperiodicity; last.target = target; last.cents = cents; last.outputHz = outHz;
    }

    // Full-rate refinement of the period around `guess` (samples): the difference function over one
    // latency window at lags guess +- (decimation + 1), parabolic interpolation at its minimum.
    double refine(double guess) {
        const int lo = std::max(2, int(std::floor(guess)) - decimation - 1);
        const int hi = std::min(lo + 62, int(std::ceil(guess)) + decimation + 1);
        const int window = latency;
        const int span = window + hi + 1;
        if (n < span || span > int(spanFull.size())) return guess;
        const int64_t start = n - span;
        for (int j = 0; j < span; ++j) spanFull[size_t(j)] = mono[size_t((start + j) & ringMask)];
        const float *y = spanFull.data();
        double values[64];
        int bestLag = lo;
        for (int tau = lo; tau <= hi; ++tau) {
            double s = 0;
            for (int j = 0; j < window; ++j) {
                float e = y[j] - y[j + tau];
                s += double(e) * e;
            }
            values[tau - lo] = s;
            if (s < values[bestLag - lo]) bestLag = tau;
        }
        if (bestLag <= lo || bestLag >= hi) return double(bestLag);
        const double a = values[bestLag - lo - 1], b = values[bestLag - lo], c = values[bestLag - lo + 1];
        const double den = a - 2 * b + c;
        const double shift = den > 0 ? 0.5 * (a - c) / den : 0.0;
        return double(bestLag) + std::max(-0.5, std::min(0.5, shift));
    }

    // --- Analysis marks: one per period on peaks of the 1.5 f0 low-pass --------------------------
    void pushMark(int64_t position, float p) {
        marks[markHead] = Mark{position, p};
        markHead = (markHead + 1) % kMarkSlots;
        markCount = std::min(markCount + 1, int(kMarkSlots));
        lastMark = position;
    }
    int64_t peak(int64_t lo, int64_t hi, double centre, double halfWidth) const {
        int64_t best = lo;
        float bestScore = -1e30f;
        for (int64_t i = lo; i <= hi; ++i) {
            double z = halfWidth > 0 ? (double(i) - centre) / halfWidth : 0.0;
            float bias = float(1.0 - 0.3 * z * z);
            float score = low[size_t(i & ringMask)] * bias;
            if (score > bestScore) { bestScore = score; best = i; }
        }
        return best;
    }
    void updateMarks() {
        // Marks continue through the fade-out after the voice ends (at the last period), so the
        // grains follow the decaying voice instead of repeating an older, louder one.
        if (!voiced && !synth) { marking = false; markCount = 0; return; }
        if (period <= 0 || (!voiced && !marking)) return;
        const double p = period;
        if (!marking) {
            const int64_t hi = n - 1 - int64_t(std::ceil(p)), lo = hi - int64_t(std::floor(p)) + 1;
            if (lo < 0 || n - lo >= ringSize - 16) return;
            pushMark(peak(lo, hi, 0.5 * double(lo + hi), 0.0), float(p));
            marking = true;
        }
        for (int guard = 0; guard < 8; ++guard) {
            const double predicted = double(lastMark) + p;
            const int64_t lo = int64_t(std::ceil(predicted - 0.25 * p)), hi = int64_t(std::floor(predicted + 0.25 * p));
            if (hi > n - 1) break;
            pushMark(peak(lo, hi, predicted, 0.25 * p), float(p));
        }
    }

    // The usable mark nearest to t: its whole grain (one period either side) has arrived.
    bool nearestMark(double t, Mark &out) const {
        bool found = false;
        double bestDistance = 1e300;
        for (int k = 0; k < markCount; ++k) {
            const Mark &mk = marks[(markHead - 1 - k + kMarkSlots) % kMarkSlots];
            if (double(mk.position) + std::ceil(double(mk.period)) + 2 > double(n - 1)) continue;
            double distance = std::fabs(double(mk.position) - t);
            if (distance < bestDistance) { bestDistance = distance; out = mk; found = true; }
            else if (found && double(mk.position) < t) break;  // older marks only get farther
        }
        return found;
    }

    // --- Synthesis: lay grains down until they cover the next output sample ------------------------
    void synthesize() {
        const int64_t out = n - 1 - latency;
        if (!synth) {
            if (!voiced || !marking || outHz <= 0) return;
            Mark first;
            if (!nearestMark(double(n), first)) return;
            const double h = double(first.period) / resample;
            double t = double(first.position);
            const double step = double(first.period);
            if (t - h < double(out + 1)) t += std::ceil((double(out + 1) - (t - h)) / step) * step;
            nextSynth = t;
            synth = true;
        }
        for (int guard = 0; guard < 16; ++guard) {
            Mark mk;
            if (!nearestMark(nextSynth, mk)) {
                // No grain has arrived for a mark that is due: hand back to the dry signal.
                if (nextSynth - double(lastPeriod()) / resample <= double(out + 1)) synth = false;
                return;
            }
            const double h = double(mk.period) / resample;
            if (nextSynth - h > double(out + 1)) break;
            int64_t first = int64_t(std::ceil(nextSynth - h)), lastIndex = int64_t(std::floor(nextSynth + h));
            if (first <= out) first = out + 1;
            if (lastIndex - out >= ringSize - 8) lastIndex = out + ringSize - 8;
            const int ch = channels;
            lgpsola::grain(nextSynth, double(mk.position), h, resample, first, lastIndex, [&](int64_t i, float w, double pos) {
                const size_t slot = size_t(i & ringMask);
                weight[slot] += w;
                const double fl = std::floor(pos);
                const int64_t base = int64_t(fl);
                const float frac = float(pos - fl);
                for (int c = 0; c < ch; ++c) {
                    const float *src = input[c].data();
                    float v = lgpsola::hermite(src[size_t((base - 1) & ringMask)], src[size_t(base & ringMask)], src[size_t((base + 1) & ringMask)],
                                               src[size_t((base + 2) & ringMask)], frac);
                    acc[c][slot] += w * v;
                }
            });
            const double hzNow = outHz > 0 ? double(outHz) : rate / double(mk.period);
            nextSynth += rate / hzNow;
        }
    }
    float lastPeriod() const {
        if (markCount <= 0) return float(period);
        return marks[(markHead - 1 + kMarkSlots) % kMarkSlots].period;
    }
};

}  // namespace lgtune
