// 60 · Offline resynthesis (GrillaTune.h: TuneRender.cpp, PSOLA.cpp; group T; architect A2.3 and B1
// tune_render_test). Graph targets are tracked (median ≤ 5 cents, pYIN on the render); the LPC
// formant proxy (order 18 at 16 kHz, lg_formants) moves ≤ 6 % at ±3 semitones and ≤ 10 % at ±7
// (PSOLA), ≤ 6 % at ±7 (WORLD), while naive resampling must fail at > 15 % (the control); a formant
// edit moves F1/F2 by its amount; note boundaries move to ±5 ms through the time map; renders are
// byte-identical; unedited audio passes untouched. Also the WORLD gate's speed: a 3-minute take
// rendered in ≤ 10 s.
#include "GrillaTune.h"
#include "GrillaVoice.h"
#include "GrillaVoiceCorpus.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <vector>

static int failures = 0;
#define CHECK(cond, ...)                                              \
    do {                                                              \
        if (!(cond)) {                                                \
            std::printf("FAIL %s:%d: ", __FILE__, __LINE__);          \
            std::printf(__VA_ARGS__);                                 \
            std::printf("\n");                                        \
            ++failures;                                               \
        }                                                             \
    } while (0)

static constexpr double kRate = 48000;

struct Track {
    std::vector<float> hz, voiced;
};
static Track analyze(const std::vector<float> &x, std::vector<LGVoiceNote> *notes = nullptr) {
    LGVoiceAnalyzer *a = lg_voice_create(kRate, LG_VOICE_MELODY, int(std::ceil(double(x.size()) / kRate)) + 1);
    lg_voice_push(a, x.data(), int(x.size()));
    lg_voice_finish(a);
    std::vector<LGVoiceFrame> f(size_t(lg_voice_frames(a, nullptr, 0)));
    lg_voice_frames(a, f.data(), int(f.size()));
    if (notes) {
        notes->resize(size_t(lg_voice_notes(a, nullptr, 0)));
        lg_voice_notes(a, notes->data(), int(notes->size()));
    }
    lg_voice_destroy(a);
    Track t;
    for (const LGVoiceFrame &fr : f) { t.hz.push_back(fr.f0); t.voiced.push_back(fr.voicedProb); }
    return t;
}
static double percentile(std::vector<double> v, double q) {
    if (v.empty()) return 1e9;
    std::sort(v.begin(), v.end());
    return v[size_t(std::min<double>(double(v.size() - 1), std::floor(q * double(v.size() - 1) + 0.5)))];
}
static double midiOf(double hz) { return 69.0 + 12.0 * std::log2(hz / 440.0); }
static double hzOf(double midi) { return 440.0 * std::pow(2.0, (midi - 69.0) / 12.0); }

static std::vector<float> render(int engine, const std::vector<float> &x, int channels, const Track &t, const std::vector<float> &target,
                                 const std::vector<float> *formant = nullptr, const std::vector<LGTimePoint> *map = nullptr, double *seconds = nullptr) {
    LGTuneRender *r = lg_tune_create(kRate, channels, engine, int(double(x.size()) / channels / kRate) + 2);
    std::vector<float> out(x.size() + size_t(kRate) * size_t(channels), 0.0f);
    std::clock_t start = std::clock();
    int n = r ? lg_tune_render(r, x.data(), int(x.size()) / channels, t.hz.data(), t.voiced.data(), int(t.hz.size()), target.empty() ? nullptr : target.data(),
                               formant ? formant->data() : nullptr, map ? map->data() : nullptr, map ? int(map->size()) : 0, out.data(), int(out.size()) / channels)
                : 0;
    if (seconds) *seconds = double(std::clock() - start) / CLOCKS_PER_SEC;
    lg_tune_destroy(r);
    out.resize(size_t(std::max(0, n)) * size_t(channels));
    return out;
}

struct Clip {
    std::vector<float> audio;
    std::vector<LGCorpusTunedNote> notes;
    int32_t mask = 0;
};
static Clip detuned(uint32_t seed, int voice, float seconds) {
    LGCorpusSpec spec{};
    spec.kind = LG_CORPUS_SUNG; spec.seed = seed; spec.sampleRate = int(kRate); spec.seconds = seconds; spec.voice = voice;
    LGCorpusDetune d{10, 45, seed + 100, 0};
    Clip c;
    c.audio.resize(size_t(lg_corpus_length(&spec)));
    int count = 0;
    lg_corpus_render_detuned(&spec, &d, c.audio.data(), int(c.audio.size()), nullptr, 0, &count, &c.mask, nullptr, 0);
    c.notes.resize(size_t(count));
    lg_corpus_render_detuned(&spec, &d, c.audio.data(), int(c.audio.size()), c.notes.data(), count, &count, &c.mask, nullptr, 0);
    return c;
}

// The graph target: each note's intended pitch over its span, 0 (keep) elsewhere.
static std::vector<float> noteTargets(const Clip &c, size_t frames) {
    std::vector<float> target(frames, 0.0f);
    for (const LGCorpusTunedNote &n : c.notes)
        for (int k = int(std::ceil(n.onset / 0.01)); k <= int(std::floor(n.offset / 0.01)) && k < int(frames); ++k) target[size_t(k)] = float(hzOf(n.intended));
    return target;
}
static void coreErrors(const Track &t, const Clip &c, std::vector<double> &errors) {
    for (const LGCorpusTunedNote &n : c.notes)
        for (int k = int(std::ceil((n.onset + 0.04) / 0.01)); k <= int(std::floor((n.offset - 0.03) / 0.01)) && k < int(t.hz.size()); ++k)
            if (t.hz[size_t(k)] > 0) errors.push_back(std::fabs(midiOf(t.hz[size_t(k)]) - n.intended) * 100.0);
}

static std::vector<float> formants(const std::vector<float> &x) {
    std::vector<float> f(size_t(lg_formants(x.data(), int(x.size()), kRate, nullptr, 0)) * 2);
    lg_formants(x.data(), int(x.size()), kRate, f.data(), int(f.size() / 2));
    return f;
}

// The voiced onset near `around` (seconds): where the 5 ms RMS of the signal low-passed at 1 kHz
// first reaches half its peak over [around - 80 ms, around + 150 ms], interpolated (sub-millisecond).
static double voicedOnset(const std::vector<float> &x, double around) {
    const size_t a = size_t(std::max(0.0, (around - 0.08) * kRate)), b = std::min(x.size(), size_t((around + 0.15) * kRate));
    if (b <= a + 480) return -1;
    std::vector<double> low(b - a), rms(b - a, 0.0);
    double z1 = 0, z2 = 0;
    const double w = 2 * M_PI * 1000 / kRate, alpha = std::sin(w) / (2 * 0.7071), a0 = 1 + alpha;
    const double b0 = (1 - std::cos(w)) / 2 / a0, b1 = (1 - std::cos(w)) / a0, a1 = -2 * std::cos(w) / a0, a2 = (1 - alpha) / a0;
    for (size_t i = 0; i < low.size(); ++i) {
        double v = x[a + i], y = b0 * v + z1;
        z1 = b1 * v - a1 * y + z2;
        z2 = b0 * v - a2 * y;
        low[i] = y;
    }
    const size_t half = 120;
    double peak = 0, sum = 0;
    for (size_t i = 0; i < low.size(); ++i) {
        sum += low[i] * low[i];
        if (i >= 2 * half) sum -= low[i - 2 * half] * low[i - 2 * half];
        if (i >= 2 * half) { rms[i - half] = std::sqrt(std::max(0.0, sum) / (2 * half)); peak = std::max(peak, rms[i - half]); }
    }
    for (size_t i = half + 1; i + half < rms.size(); ++i)
        if (rms[i] >= 0.5 * peak && rms[i - 1] < 0.5 * peak) {
            double f = (0.5 * peak - rms[i - 1]) / std::max(1e-12, rms[i] - rms[i - 1]);
            return (double(a) + double(i - 1) + f) / kRate;
        }
    return -1;
}

int main() {
    const bool world = lg_tune_available(LG_TUNE_WORLD) == 1;
    CHECK(lg_tune_available(LG_TUNE_PSOLA) == 1 && lg_tune_available(2) == 0 && lg_tune_available(-1) == 0, "availability");
    CHECK(!lg_tune_create(4000, 1, LG_TUNE_PSOLA, 10) && !lg_tune_create(48000, 3, LG_TUNE_PSOLA, 10) && !lg_tune_create(48000, 1, 7, 10) &&
              !lg_tune_create(48000, 1, LG_TUNE_PSOLA, 0),
          "create arguments");
    CHECK(lg_tune_render(nullptr, nullptr, 0, nullptr, nullptr, 0, nullptr, nullptr, nullptr, 0, nullptr, 0) == 0 && lg_pitch_marks(nullptr, 0, 48000, nullptr, 0, nullptr, 0) == 0 &&
              lg_formants(nullptr, 0, 48000, nullptr, 0) == 0,
          "NULL arguments");

    // --- Marks: one per period ---------------------------------------------------------------
    {
        std::vector<float> x(static_cast<size_t>(kRate));
        double ph = 0;
        for (size_t i = 0; i < x.size(); ++i) {
            ph += 200.0 / kRate;
            x[i] = float(0.4 * std::sin(2 * M_PI * ph) + 0.2 * std::sin(4 * M_PI * ph + 0.5) + 0.1 * std::sin(6 * M_PI * ph + 1.0));
        }
        std::vector<float> hz(100, 200.0f);
        std::vector<int32_t> marks(400);
        int n = lg_pitch_marks(x.data(), int(x.size()), kRate, hz.data(), int(hz.size()), marks.data(), int(marks.size()));
        bool spaced = n >= 195 && n <= 201;
        for (int i = 1; i < n; ++i) spaced = spaced && std::abs((marks[size_t(i)] - marks[size_t(i - 1)]) - 240) <= 1;
        CHECK(spaced, "200 Hz marks: %d, 240 frames apart", n);
        CHECK(lg_pitch_marks(x.data(), int(x.size()), kRate, hz.data(), int(hz.size()), nullptr, 0) == n, "mark count with a NULL output");
    }

    // --- Formants: the LPC proxy, pitch shifts, the naive control -------------------------------
    // The formant error is the median over the stable vowel cores of the per-frame mean of
    // |dF1|/F1 and |dF2|/F2 (lg_corpus_formant_drift .mean); F1 and F2 are reported too. The gate
    // runs on the low voice (f0 110-220 Hz): with a high voice the harmonics are too sparse for an
    // LPC proxy, and both engines read 30-40 % at +7 st there (reported, not gated).
    const int32_t vowels[6] = {0, 2, 4, 0, 2, 4};  // a i u a i u
    struct VowelSet { std::vector<float> x, truth, formants; Track track; int frames = 0; };
    auto vowelSet = [&](int voice) {
        VowelSet v;
        float pitches[6] = {48, 50, 52, 53, 55, 57};
        if (voice) for (float &p : pitches) p += 12;
        LGCorpusVowelSpec spec{int(kRate), voice, 7, 1.2f, 0, 0};
        v.x.resize(size_t(lg_corpus_vowels_length(&spec, 6)));
        v.frames = int(std::ceil(double(v.x.size()) / kRate / 0.01));
        v.truth.resize(size_t(v.frames) * 2);
        lg_corpus_vowels(&spec, vowels, pitches, 6, v.x.data(), int(v.x.size()), v.truth.data(), v.frames);
        v.track = analyze(v.x);
        v.formants = formants(v.x);
        return v;
    };
    const VowelSet low = vowelSet(0), high = vowelSet(1);
    const std::vector<float> &vx = low.x, &truth = low.truth, &vf = low.formants;
    const Track &vt = low.track;
    const int truthFrames = low.frames;
    {
        LGCorpusFormantDrift accuracy = lg_corpus_formant_drift(truth.data(), truth.data(), vf.data(), std::min(truthFrames, int(vf.size() / 2)));
        CHECK(accuracy.frames > 300 && accuracy.mean <= 0.12, "lg_formants against the truth: F1 %.1f%%, F2 %.1f%% (%d frames)", 100 * accuracy.f1,
              100 * accuracy.f2, accuracy.frames);
        std::printf("tune_render: lg_formants against the corpus truth (a/i/u, low voice): F1 %.1f%%, F2 %.1f%% median error\n", 100 * accuracy.f1, 100 * accuracy.f2);
    }
    auto drift = [&](const VowelSet &v, const std::vector<float> &y) {
        std::vector<float> f = formants(y);
        int n = std::min({v.frames, int(v.formants.size() / 2), int(f.size() / 2)});
        return lg_corpus_formant_drift(v.truth.data(), v.formants.data(), f.data(), n);
    };
    auto shifted = [&](const Track &t, double semitones) {
        std::vector<float> target(t.hz.size(), 0.0f);
        for (size_t k = 0; k < target.size(); ++k) target[k] = t.hz[k] > 0 ? float(t.hz[k] * std::pow(2.0, semitones / 12.0)) : 0.0f;
        return target;
    };
    double psola3 = 0, psola7 = 0, world3 = 0, world7 = 0;
    for (int engine : {LG_TUNE_PSOLA, LG_TUNE_WORLD}) {
        const char *name = engine ? "WORLD" : "PSOLA";
        for (double st : {3.0, -3.0, 7.0, -7.0}) {
            LGCorpusFormantDrift d = drift(low, render(engine | LG_TUNE_UNGATED, vx, 1, vt, shifted(vt, st)));
            LGCorpusFormantDrift h = drift(high, render(engine | LG_TUNE_UNGATED, high.x, 1, high.track, shifted(high.track, st)));
            double &worst = engine ? (std::fabs(st) < 5 ? world3 : world7) : (std::fabs(st) < 5 ? psola3 : psola7);
            worst = std::max(worst, double(d.mean));
            CHECK(d.frames > 300, "%s %+.0f st: %d formant frames", name, st, d.frames);
            std::printf("tune_render: %s %+.0f st: formant error %.1f%% (F1 %.1f%%, F2 %.1f%%); high voice %.1f%% (F1 %.1f%%, F2 %.1f%%, not gated)\n", name, st,
                        100 * d.mean, 100 * d.f1, 100 * d.f2, 100 * h.mean, 100 * h.f1, 100 * h.f2);
        }
    }
    CHECK(psola3 <= 0.06, "PSOLA formant error at ±3 st %.1f%% (≤ 6 %%)", 100 * psola3);
    CHECK(psola7 <= 0.10, "PSOLA formant error at ±7 st %.1f%% (≤ 10 %%)", 100 * psola7);
    const bool worldFormants = world3 <= 0.06 && world7 <= 0.06;
    if (world) CHECK(worldFormants, "WORLD formant error ±3 st %.1f%%, ±7 st %.1f%% (≤ 6 %%)", 100 * world3, 100 * world7);
    {
        // Control: naive resampling (a faster read) by +3 semitones; frame i of the result holds
        // source time i x ratio.
        const double ratio = std::pow(2.0, 3.0 / 12.0);
        std::vector<float> naive(size_t(double(vx.size()) / ratio));
        for (size_t i = 0; i < naive.size(); ++i) {
            double p = double(i) * ratio;
            size_t b = size_t(p);
            double f = p - double(b);
            naive[i] = float(vx[b] + (b + 1 < vx.size() ? vx[b + 1] - vx[b] : 0.0f) * f);
        }
        std::vector<float> nf = formants(naive), aligned(vf.size(), 0.0f);
        for (size_t k = 0; k < aligned.size() / 2; ++k) {
            size_t i = size_t(std::lround(double(k) / ratio));
            if (2 * i + 1 < nf.size()) { aligned[2 * k] = nf[2 * i]; aligned[2 * k + 1] = nf[2 * i + 1]; }
        }
        LGCorpusFormantDrift n = lg_corpus_formant_drift(truth.data(), vf.data(), aligned.data(), std::min(truthFrames, int(vf.size() / 2)));
        CHECK(n.mean > 0.15, "naive resampling must fail the formant test: %.1f%% (F1 %.1f%%, F2 %.1f%%; > 15 %%)", 100 * n.mean, 100 * n.f1, 100 * n.f2);
        std::printf("tune_render: GATE formant error PSOLA ±3 st %.2f%% (≤ 6), ±7 st %.2f%% (≤ 10); WORLD ±3 %.2f%%, ±7 %.2f%% (≤ 6: %s); naive +3 st %.2f%% (F1 %.1f%%, F2 %.1f%%; must be > 15)\n",
                    100 * psola3, 100 * psola7, 100 * world3, 100 * world7, worldFormants ? "passes" : "fails", 100 * n.mean, 100 * n.f1, 100 * n.f2);
    }
    // A formant edit without a pitch change moves F1/F2 by its amount.
    for (int engine : {LG_TUNE_PSOLA, LG_TUNE_WORLD}) {
        std::vector<float> formant(vt.hz.size(), 3.0f);
        std::vector<float> y = render(engine | LG_TUNE_UNGATED, vx, 1, vt, {}, &formant);
        std::vector<float> f = formants(y);
        std::vector<double> moves;
        for (int k = 0; k < std::min(truthFrames, int(f.size() / 2)); ++k)
            if (truth[size_t(2 * k)] > 0 && vf[size_t(2 * k)] > 0 && f[size_t(2 * k)] > 0)
                moves.push_back(0.5 * (f[size_t(2 * k)] / vf[size_t(2 * k)] + f[size_t(2 * k + 1)] / vf[size_t(2 * k + 1)]));
        double m = percentile(moves, 0.5), expected = std::pow(2.0, 3.0 / 12.0);
        if (engine == LG_TUNE_PSOLA || world) CHECK(std::fabs(m / expected - 1) <= 0.06, "%s formant +3 st moves F1/F2 by x%.3f (expected x%.3f)", engine ? "WORLD" : "PSOLA", m, expected);
        std::printf("tune_render: %s formant +3 st moves F1/F2 by x%.3f (expected x%.3f)\n", engine ? "WORLD" : "PSOLA", m, expected);
    }

    // --- Graph target tracking ---------------------------------------------------------------
    for (int engine : {LG_TUNE_PSOLA, LG_TUNE_WORLD}) {
        std::vector<double> errors, before;
        for (uint32_t seed = 1; seed <= 4; ++seed) {
            Clip c = detuned(seed * 13, int(seed % 2), 16);
            Track t = analyze(c.audio);
            std::vector<float> y = render(engine | LG_TUNE_UNGATED, c.audio, 1, t, noteTargets(c, t.hz.size()));
            CHECK(y.size() == c.audio.size(), "the render keeps the length");
            coreErrors(analyze(y), c, errors);
            coreErrors(t, c, before);
        }
        double med = percentile(errors, 0.5), p95 = percentile(errors, 0.95);
        if (engine == LG_TUNE_PSOLA || world) CHECK(med <= 5.0, "%s graph tracking median %.2f cents (≤ 5)", engine ? "WORLD" : "PSOLA", med);
        std::printf("tune_render: GATE %s graph targets: median %.2f cents, p95 %.2f (%zu core frames; detuned input median %.1f)\n", engine ? "WORLD" : "PSOLA", med, p95,
                    errors.size(), percentile(before, 0.5));
    }

    // --- Unedited audio passes untouched; determinism; stereo -----------------------------------
    {
        Clip c = detuned(5, 0, 8);
        Track t = analyze(c.audio);
        std::vector<float> none = render(LG_TUNE_PSOLA, c.audio, 1, t, {});
        CHECK(none == c.audio, "no edits: the source, byte for byte");
        // Edit only the third note: everything 30 ms away from it is the source.
        std::vector<float> target(t.hz.size(), 0.0f);
        const LGCorpusTunedNote &n = c.notes[2];
        for (int k = int(std::ceil(n.onset / 0.01)); k <= int(std::floor(n.offset / 0.01)); ++k) target[size_t(k)] = float(hzOf(n.intended + 2));
        std::vector<float> one = render(LG_TUNE_PSOLA, c.audio, 1, t, target);
        bool untouched = true;
        for (size_t i = 0; i < one.size(); ++i) {
            double s = double(i) / kRate;
            if (s > n.onset - 0.03 && s < n.offset + 0.03) continue;
            untouched = untouched && one[i] == c.audio[i];
        }
        CHECK(untouched, "audio away from the edited note is the source, byte for byte");
        std::vector<float> again = render(LG_TUNE_PSOLA, c.audio, 1, t, target);
        CHECK(again == one, "PSOLA renders are byte-identical");
        if (world) {
            std::vector<float> w1 = render(LG_TUNE_WORLD, c.audio, 1, t, target), w2 = render(LG_TUNE_WORLD, c.audio, 1, t, target);
            CHECK(w1 == w2 && !w1.empty(), "WORLD renders are byte-identical");
        }
        std::vector<float> stereo(c.audio.size() * 2);
        for (size_t i = 0; i < c.audio.size(); ++i) stereo[2 * i] = stereo[2 * i + 1] = c.audio[i];
        std::vector<float> st = render(LG_TUNE_PSOLA, stereo, 2, t, target);
        bool same = st.size() == 2 * one.size();
        for (size_t i = 0; same && i < one.size(); ++i) same = st[2 * i] == one[i] && st[2 * i + 1] == one[i];
        CHECK(same, "a stereo take with equal channels renders as the mono one");
    }

    // --- Note boundaries move through the time map ------------------------------------------------
    {
        int checked = 0;
        std::vector<double> errs;
        for (uint32_t seed = 21; seed <= 26; ++seed) {
            Clip c = detuned(seed, int(seed % 2), 12);
            Track t = analyze(c.audio);
            for (size_t i = 2; i + 1 < c.notes.size() && i < 8; i += 3) {
                const LGCorpusTunedNote &prev = c.notes[i - 1], &n = c.notes[i];
                if (n.label == 0 || n.label == 5 || n.label == 4) continue;  // a clear onset: /t/, /m/, /s/ or a breath
                const double src = voicedOnset(c.audio, n.onset);
                if (src < 0) continue;
                if (n.offset - n.onset < 0.3) continue;
                for (double move : {0.04, -0.03}) {
                    // The note's start moves by `move`: its first 120 ms shift as a block (slope 1); the
                    // time before it stretches or shrinks from the previous note's middle, the rest of
                    // the note takes up the difference before its end.
                    const double anchorA = 0.5 * (prev.onset + prev.offset), anchorB = n.offset;
                    std::vector<LGTimePoint> map = {{float(anchorA), float(anchorA)}, {float(n.onset - 0.02), float(n.onset - 0.02 + move)},
                                                    {float(n.onset + 0.12), float(n.onset + 0.12 + move)}, {float(anchorB), float(anchorB)}};
                    std::vector<float> y = render(LG_TUNE_PSOLA, c.audio, 1, t, {}, nullptr, &map);
                    const double out = voicedOnset(y, n.onset + move);
                    const double error = out < 0 ? 1.0 : out - (src + move);
                    errs.push_back(std::fabs(error) * 1000);
                    if (std::fabs(error) > 0.005) std::printf("tune_render: seed %u note %zu (label %d) move %+.0f ms: onset off by %.1f ms\n", seed, i, n.label, move * 1000, error * 1000);
                    ++checked;
                    CHECK(y.size() == c.audio.size(), "a local time map keeps the length");
                }
            }
        }
        double worst = percentile(errs, 1.0);
        CHECK(checked >= 6 && worst <= 5.0, "moved note boundaries land within %.1f ms (≤ 5) over %d moves", worst, checked);
        std::printf("tune_render: GATE moved note starts (+40/-30 ms) land within %.2f ms (median %.2f) over %d moves\n", worst, percentile(errs, 0.5), checked);
        // A global stretch changes the length by its slope.
        Clip c = detuned(30, 0, 6);
        Track t = analyze(c.audio);
        std::vector<LGTimePoint> map = {{0.0f, 0.0f}, {6.0f, 6.6f}};
        std::vector<float> y = render(LG_TUNE_PSOLA, c.audio, 1, t, {}, nullptr, &map);
        CHECK(std::fabs(double(y.size()) - double(c.audio.size()) * 1.1) <= 2, "a 10 %% stretch: %zu frames from %zu", y.size(), c.audio.size());
        // A take without f0 (chords on a guitar) stretches through Signalsmith alone: the length
        // follows the map, the level stays within 1.5 dB, and the render repeats byte for byte.
        LGCorpusSpec poly{};
        poly.kind = LG_CORPUS_POLY; poly.seed = 4; poly.sampleRate = int(kRate); poly.seconds = 8;
        std::vector<float> guitar(size_t(lg_corpus_length(&poly)));
        lg_corpus_render(&poly, guitar.data(), int(guitar.size()), nullptr, 0, nullptr, nullptr, 0);
        Track silent;
        silent.hz.assign(800, 0.0f);
        silent.voiced.assign(800, 0.0f);
        std::vector<LGTimePoint> slower = {{0.0f, 0.0f}, {8.0f, 8.8f}};
        std::vector<float> stretched = render(LG_TUNE_PSOLA, guitar, 1, silent, {}, nullptr, &slower), again = render(LG_TUNE_PSOLA, guitar, 1, silent, {}, nullptr, &slower);
        double ein = 0, eout = 0;
        for (float v : guitar) ein += double(v) * v;
        for (float v : stretched) eout += double(v) * v;
        const double levelDB = 10 * std::log10((eout / double(std::max<size_t>(1, stretched.size()))) / (ein / double(guitar.size())));
        CHECK(std::fabs(double(stretched.size()) - double(guitar.size()) * 1.1) <= 2 && std::fabs(levelDB) <= 1.5 && stretched == again,
              "Signalsmith stretch: %zu frames, level %+.2f dB, repeatable %d", stretched.size(), levelDB, int(stretched == again));
        std::printf("tune_render: a chord take stretched 10 %% by Signalsmith: level %+.2f dB, byte-identical repeat\n", levelDB);
    }

    // --- Speed: a 3-minute take, every voiced frame two semitones up ------------------------------
    {
        LGCorpusSpec spec{};
        spec.kind = LG_CORPUS_SUNG; spec.seed = 99; spec.sampleRate = int(kRate); spec.seconds = 180; spec.voice = 0;
        std::vector<float> x(size_t(lg_corpus_length(&spec)));
        lg_corpus_render(&spec, x.data(), int(x.size()), nullptr, 0, nullptr, nullptr, 0);
        Track t = analyze(x);
        std::vector<float> target(t.hz.size(), 0.0f);
        for (size_t k = 0; k < target.size(); ++k) target[k] = t.hz[k] > 0 ? float(t.hz[k] * std::pow(2.0, 2.0 / 12.0)) : 0.0f;
        double ps = 0, ws = 0;
        std::vector<float> y = render(LG_TUNE_PSOLA, x, 1, t, target, nullptr, nullptr, &ps);
        CHECK(y.size() == x.size(), "3-minute PSOLA render");
        std::vector<float> w = render(LG_TUNE_WORLD | LG_TUNE_UNGATED, x, 1, t, target, nullptr, nullptr, &ws);
        if (world) CHECK(w.size() == x.size() && ws <= 10.0, "WORLD renders 3 minutes in %.1f s (≤ 10)", ws);
        std::printf("tune_render: GATE speed, 3-minute take +2 st: PSOLA %.2f s (real-time factor %.4f), WORLD %.2f s (%.4f; gate ≤ 10 s: %s) on this machine\n", ps,
                    ps / 180.0, ws, ws / 180.0, ws <= 10.0 ? "passes" : "fails");
    }

    if (failures) {
        std::printf("tune_render: %d failure(s)\n", failures);
        return 1;
    }
    std::printf("tune_render: ok (WORLD %s)\n", world ? "available" : "not available");
    return 0;
}
