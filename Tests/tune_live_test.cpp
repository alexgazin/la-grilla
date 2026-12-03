// 60 · Live tune insert (LiveTune.hpp, group T; architect A2.2 and B1 tune_live_test).
// Corpus singing (GrillaVoiceCorpus.h) with every note detuned by ±10–45 cents is tuned at robot
// speed and measured with pYIN (lg_voice_*) on the output, in the note cores (first 40 ms and last
// 30 ms of each note left out): median ≤ 5 cents and p95 ≤ 12 (at 20 dB SNR: median ≤ 8). Also:
// vibrato kept at "natural" (depth ±20 %), output cores inside the mask for the 9 handpan layouts
// and major/minor, chord-follow, constant reported latency (= ceil(rate / minHz), exact on the dry
// path and on an in-tune voice), seam bursts ≤ +6 dB, ≤ 1 % of real time per lane, 0 allocations,
// and the same output whatever the block size.
#include "LiveTune.hpp"
#include "GrillaVoice.h"
#include "GrillaVoiceCorpus.h"
#include "GrillaTune.h"

#include <algorithm>
#include <atomic>
#include <ctime>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <new>
#include <string>
#include <vector>

static std::atomic<bool> counting{false};
static std::atomic<long> allocations{0};
[[gnu::noinline]] void *operator new(std::size_t size) {
    if (counting) allocations++;
    if (void *p = std::malloc(size ? size : 1)) return p;
    throw std::bad_alloc();
}
[[gnu::noinline]] void *operator new[](std::size_t size) { return ::operator new(size); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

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

struct Clip {
    std::vector<float> audio;
    std::vector<LGCorpusTunedNote> notes;
    int32_t mask = 0;
};

static Clip detuned(int kind, uint32_t seed, int voice, float seconds, float snr, int keepVibrato, float minCents = 10, float maxCents = 45) {
    LGCorpusSpec spec{};
    spec.kind = kind; spec.seed = seed; spec.sampleRate = int(kRate); spec.seconds = seconds; spec.snrDB = snr; spec.voice = voice;
    LGCorpusDetune d{minCents, maxCents, seed * 7 + 3, keepVibrato};
    Clip c;
    c.audio.resize(size_t(lg_corpus_length(&spec)));
    int count = 0;
    lg_corpus_render_detuned(&spec, &d, c.audio.data(), int(c.audio.size()), nullptr, 0, &count, &c.mask, nullptr, 0);
    c.notes.resize(size_t(count));
    lg_corpus_render_detuned(&spec, &d, c.audio.data(), int(c.audio.size()), c.notes.data(), count, &count, &c.mask, nullptr, 0);
    return c;
}

static std::vector<LGVoiceFrame> analyze(const std::vector<float> &x) {
    LGVoiceAnalyzer *a = lg_voice_create(kRate, LG_VOICE_MELODY, int(std::ceil(double(x.size()) / kRate)) + 1);
    lg_voice_push(a, x.data(), int(x.size()));
    lg_voice_finish(a);
    std::vector<LGVoiceFrame> f(size_t(lg_voice_frames(a, nullptr, 0)));
    lg_voice_frames(a, f.data(), int(f.size()));
    lg_voice_destroy(a);
    return f;
}

static LGLiveTune params(float minHz, float retuneMs, float keepVibrato, int32_t mask, float formant = 0, float mix = 1) {
    LGLiveTune p{};
    p.enabled = 1; p.applyOnPlayback = 1; p.applyOnMonitor = 1; p.pitchClassMask = mask; p.followChords = 0;
    p.retuneMs = retuneMs; p.keepVibrato = keepVibrato; p.minHz = minHz; p.maxHz = 1000; p.formantSemitones = formant; p.mix = mix; p.referenceHz = 440;
    return p;
}

// Tunes a mono clip in `block`-frame blocks; maskAt(sample) gives the mask per block.
template <class MaskAt>
static std::vector<float> tune(const std::vector<float> &x, const LGLiveTune &p, int block, MaskAt &&maskAt, double *seconds = nullptr) {
    lgtune::LiveTune t;
    t.init(kRate, 1);
    t.setParams(p);
    std::vector<float> y = x;
    const std::clock_t start = std::clock();  // process CPU time, so a busy machine does not inflate it
    for (size_t i = 0; i < y.size(); i += size_t(block)) {
        float *ch[1] = {y.data() + i};
        t.process(ch, 1, int(std::min<size_t>(size_t(block), y.size() - i)), maskAt(int64_t(i)));
    }
    if (seconds) *seconds = double(std::clock() - start) / CLOCKS_PER_SEC;
    return y;
}
static std::vector<float> tune(const std::vector<float> &x, const LGLiveTune &p, int block = 256) {
    const int32_t mask = p.pitchClassMask;
    return tune(x, p, block, [mask](int64_t) { return mask; });
}

static double percentile(std::vector<double> v, double q) {
    if (v.empty()) return 1e9;
    std::sort(v.begin(), v.end());
    size_t i = size_t(std::min<double>(double(v.size() - 1), std::floor(q * double(v.size() - 1) + 0.5)));
    return v[i];
}
static double midiOf(double hz) { return 69.0 + 12.0 * std::log2(hz / 440.0); }

// Per-frame |output - intended| in the note cores (output times shifted by the latency).
static void coreErrors(const std::vector<LGVoiceFrame> &frames, const std::vector<LGCorpusTunedNote> &notes, double shift,
                       std::vector<double> &errors, bool sung = false) {
    for (const LGCorpusTunedNote &n : notes) {
        double a = n.onset + 0.04 + shift, b = n.offset - 0.03 + shift;
        for (int k = int(std::ceil(a / 0.01)); k <= int(std::floor(b / 0.01)) && k < int(frames.size()); ++k) {
            if (k < 0 || frames[size_t(k)].f0 <= 0) continue;
            errors.push_back(std::fabs(midiOf(frames[size_t(k)].f0) - (sung ? n.sung : n.intended)) * 100.0);
        }
    }
}

// Vibrato depth of a note core: the peak deviation (√2 × RMS) of the pitch around its 120 ms moving
// average, in cents.
static double vibratoDepth(const std::vector<LGVoiceFrame> &frames, double a, double b) {
    std::vector<double> p;
    for (int k = int(std::ceil(a / 0.01)); k <= int(std::floor(b / 0.01)) && k < int(frames.size()); ++k)
        if (k >= 0 && frames[size_t(k)].f0 > 0) p.push_back(midiOf(frames[size_t(k)].f0) * 100.0);
    if (p.size() < 30) return -1;
    double sum = 0;
    int used = 0;
    for (size_t i = 6; i + 6 < p.size(); ++i) {
        double m = 0;
        for (size_t j = i - 6; j <= i + 6; ++j) m += p[j];
        m /= 13.0;
        sum += (p[i] - m) * (p[i] - m);
        ++used;
    }
    return used ? std::sqrt(2.0 * sum / used) : -1;
}

int main() {
    // --- Latency: ceil(rate / minHz), constant, exact on the dry path -----------------------------
    CHECK(lgtune::latencyFrames(48000, 150) == 320 && lgtune::latencyFrames(48000, 100) == 480 && lgtune::latencyFrames(48000, 70) == 686,
          "48 kHz latencies %d %d %d", lgtune::latencyFrames(48000, 150), lgtune::latencyFrames(48000, 100), lgtune::latencyFrames(48000, 70));
    CHECK(lgtune::latencyFrames(44100, 150) == 294 && lgtune::latencyFrames(44100, 70) == 630 && lgtune::latencyFrames(48000, 0) == 480,
          "44.1 kHz and default latencies");
    {
        lgtune::LiveTune t;
        CHECK(!t.init(4000, 1) && !t.init(48000, 3) && t.init(48000, 2), "init arguments");
        for (float minHz : {70.0f, 100.0f, 150.0f}) {
            t.setParams(params(minHz, 0, 0, 0xFFF));
            const int L = t.latencyFrames();
            // White noise is unvoiced: the output is the input delayed by exactly L frames.
            std::vector<float> l(9600), r(9600);
            uint32_t s = 12345;
            for (size_t i = 0; i < l.size(); ++i) {
                s = s * 1664525u + 1013904223u;
                l[i] = float(int32_t(s) >> 8) / 8388608.0f * 0.3f;
                r[i] = -0.5f * l[i];
            }
            std::vector<float> lo = l, ro = r;
            float *ch[2] = {lo.data(), ro.data()};
            t.reset();
            t.process(ch, 2, int(lo.size()), 0xFFF);
            bool exact = true;
            for (size_t i = 0; i < lo.size(); ++i) {
                float el = i >= size_t(L) ? l[i - size_t(L)] : 0.0f, er = i >= size_t(L) ? r[i - size_t(L)] : 0.0f;
                exact = exact && lo[i] == el && ro[i] == er;
            }
            CHECK(exact, "noise passes dry, delayed by exactly %d frames (minHz %.0f)", L, minHz);
        }
    }
    // An in-tune voice at robot speed: the corrected output lines up with the input delayed by L.
    {
        const int L = lgtune::latencyFrames(kRate, 150);
        std::vector<float> x(size_t(kRate * 2));
        double ph = 0;
        for (size_t i = 0; i < x.size(); ++i) {
            double f = 440.0 * std::pow(2.0, (64.0 - 69.0) / 12.0);
            ph += f / kRate;
            double v = 0;
            for (int h = 1; h <= 12; ++h) v += std::sin(2 * M_PI * h * ph + 0.3 * h) / h;
            x[i] = float(0.25 * v);
        }
        std::vector<float> y = tune(x, params(150, 0, 0, 0xFFF));
        double best = -1e9;
        int lag = 0;
        for (int d = L - 40; d <= L + 40; ++d) {
            double c = 0, ex = 0, ey = 0;
            for (size_t i = size_t(kRate * 0.5); i < size_t(kRate * 1.5); ++i) { c += double(y[i]) * x[i - size_t(d)]; ex += double(x[i - size_t(d)]) * x[i - size_t(d)]; ey += double(y[i]) * y[i]; }
            c /= std::sqrt(ex * ey);
            if (c > best) { best = c; lag = d; }
        }
        CHECK(lag == L && best > 0.999, "an in-tune voice comes out %d frames late (L = %d), correlation %.5f", lag, L, best);
        std::printf("tune_live: latency 320/480/686 frames at 48 kHz (6.7/10/14.3 ms); in-tune voice lag %d frames, r = %.5f\n", lag, best);
    }

    // --- Accuracy at robot speed --------------------------------------------------------------
    struct Run { int kind, voice; float minHz, snr; };
    const Run runs[] = {{LG_CORPUS_SUNG, 0, 70, 0}, {LG_CORPUS_SUNG, 0, 100, 0}, {LG_CORPUS_SUNG, 1, 150, 0}, {LG_CORPUS_REPEATED, 1, 150, 0},
                        {LG_CORPUS_SUNG, 0, 70, 20}, {LG_CORPUS_SUNG, 1, 150, 20}};
    std::vector<double> clean, noisy, before;
    double tunedSeconds = 0, tuneCpu = 0;
    for (const Run &run : runs) {
        std::vector<double> errs;
        for (uint32_t seed = 1; seed <= 4; ++seed) {
            Clip c = detuned(run.kind, seed * 11 + uint32_t(run.voice), run.voice, 20, run.snr, 0);
            double cpu = 0;
            const int32_t mask = c.mask;
            std::vector<float> y = tune(c.audio, params(run.minHz, 0, 0, mask), 256, [mask](int64_t) { return mask; }, &cpu);
            tuneCpu += cpu;
            tunedSeconds += double(c.audio.size()) / kRate;
            const double shift = lgtune::latencyFrames(kRate, run.minHz) / kRate;
            coreErrors(analyze(y), c.notes, shift, errs);
            if (run.snr == 0 && seed <= 2) coreErrors(analyze(c.audio), c.notes, 0, before);
        }
        std::printf("tune_live: kind %d voice %d minHz %.0f snr %.0f: median %.2f cents, p95 %.2f (%zu core frames)\n", run.kind, run.voice, run.minHz,
                    run.snr, percentile(errs, 0.5), percentile(errs, 0.95), errs.size());
        (run.snr == 0 ? clean : noisy).insert((run.snr == 0 ? clean : noisy).end(), errs.begin(), errs.end());
    }
    const double cleanMedian = percentile(clean, 0.5), cleanP95 = percentile(clean, 0.95), noisyMedian = percentile(noisy, 0.5);
    CHECK(cleanMedian <= 5.0 && cleanP95 <= 12.0, "robot accuracy: median %.2f cents (≤ 5), p95 %.2f (≤ 12)", cleanMedian, cleanP95);
    CHECK(noisyMedian <= 8.0, "robot accuracy at 20 dB SNR: median %.2f cents (≤ 8)", noisyMedian);
    std::printf("tune_live: GATE pitch error median %.2f cents, p95 %.2f (clean, %zu frames); 20 dB SNR median %.2f, p95 %.2f; detuned input median %.1f cents\n",
                cleanMedian, cleanP95, clean.size(), noisyMedian, percentile(noisy, 0.95), percentile(before, 0.5));

    // --- Vibrato kept at "natural" ---------------------------------------------------------------
    {
        std::vector<double> ratios;
        for (uint32_t seed = 1; seed <= 3; ++seed) {
            Clip c = detuned(LG_CORPUS_VIBRATO, 40 + seed, 1, 20, 0, 1);
            std::vector<float> y = tune(c.audio, params(150, 400, 1, c.mask));
            auto fi = analyze(c.audio), fo = analyze(y);
            const double shift = lgtune::latencyFrames(kRate, 150) / kRate;
            for (const LGCorpusTunedNote &n : c.notes) {
                if (n.vibratoCents < 30 || n.offset - n.onset < 0.8) continue;
                double a = n.onset + 0.35, b = n.offset - 0.08;
                double din = vibratoDepth(fi, a, b), dout = vibratoDepth(fo, a + shift, b + shift);
                if (din > 0 && dout > 0) ratios.push_back(dout / din);
            }
        }
        double lo = percentile(ratios, 0.1), med = percentile(ratios, 0.5), hi = percentile(ratios, 0.9);
        CHECK(!ratios.empty() && med >= 0.8 && med <= 1.2 && lo >= 0.7 && hi <= 1.3, "vibrato kept at natural: depth ratio median %.2f (p10 %.2f, p90 %.2f)", med, lo, hi);
        std::printf("tune_live: natural speed keeps vibrato: output/input depth median %.2f (p10 %.2f, p90 %.2f) over %zu notes\n", med, lo, hi, ratios.size());
    }

    // --- The 9 handpan layouts, major and minor: output cores inside the mask ------------------
    {
        struct Scale { const char *name; int root; std::vector<int> intervals; };
        const Scale scales[] = {{"kurd", 2, {0, 2, 3, 5, 7, 8, 10}}, {"celtic", 2, {0, 2, 3, 5, 7, 10}}, {"amara", 2, {0, 2, 3, 5, 7, 10}},
                                {"pygmy", 2, {0, 2, 3, 7, 10}},      {"integral", 2, {0, 2, 3, 7, 8, 10}}, {"hijaz", 2, {0, 2, 3, 5, 7, 8, 11}},
                                {"equinox", 5, {0, 2, 3, 7, 8, 10}}, {"aegean", 0, {0, 4, 6, 7, 11}},     {"mixolydian", 2, {0, 2, 4, 5, 7, 9, 10}},
                                {"major", 0, {0, 2, 4, 5, 7, 9, 11}}, {"minor", 9, {0, 2, 3, 5, 7, 8, 10}}};
        double worst = 1.0;
        std::string report;
        int index = 0;
        for (const Scale &s : scales) {
            int32_t mask = 0;
            for (int i : s.intervals) mask |= 1 << ((s.root + i) % 12);
            Clip c = detuned(LG_CORPUS_SUNG, 60 + uint32_t(index), index % 2, 14, 0, 0);
            const float minHz = index % 2 ? 150.0f : 70.0f;
            std::vector<float> y = tune(c.audio, params(minHz, 0, 0, mask));
            auto fo = analyze(y);
            const double shift = lgtune::latencyFrames(kRate, minHz) / kRate;
            int inside = 0, total = 0;
            for (const LGCorpusTunedNote &n : c.notes) {
                for (int k = int(std::ceil((n.onset + 0.04 + shift) / 0.01)); k <= int(std::floor((n.offset - 0.03 + shift) / 0.01)) && k < int(fo.size()); ++k) {
                    if (fo[size_t(k)].f0 <= 0) continue;
                    double m = midiOf(fo[size_t(k)].f0);
                    int r = int(std::lround(m));
                    ++total;
                    inside += lgpsola::allowed(r, mask) && std::fabs(m - r) * 100 <= 15;
                }
            }
            double share = total ? double(inside) / total : 0;
            worst = std::min(worst, share);
            char line[64];
            std::snprintf(line, sizeof line, " %s %.1f%%", s.name, 100 * share);
            report += line;
            CHECK(share >= 0.98, "%s: %.1f%% of core frames within 15 cents of a scale note", s.name, 100 * share);
            ++index;
        }
        std::printf("tune_live: cores inside the mask (within 15 cents):%s\n", report.c_str());
    }

    // --- Chord-follow: the mask follows the chord track ----------------------------------------
    {
        // C, Am, F, G for 1.5 s each (ticks = samples / 25 here).
        const int32_t c = (1 << 0) | (1 << 4) | (1 << 7), am = (1 << 9) | (1 << 0) | (1 << 4), f = (1 << 5) | (1 << 9) | (1 << 0),
                      g = (1 << 7) | (1 << 11) | (1 << 2);
        std::vector<LGTuneChord> chords;
        const int32_t masks[4] = {c, am, f, g};
        const int span = int(1.5 * kRate / 25);
        for (int i = 0; i < 16; ++i) chords.push_back(LGTuneChord{i * span, span, masks[i % 4]});
        CHECK(lgtune::chordMaskAt(chords.data(), int(chords.size()), 0, 0xFFF) == c && lgtune::chordMaskAt(chords.data(), int(chords.size()), span + 3, 0xFFF) == am &&
              lgtune::chordMaskAt(chords.data(), int(chords.size()), -5, 0x0AB5) == 0x0AB5 &&
              lgtune::chordMaskAt(chords.data(), int(chords.size()), 16 * span + 1, 0x0AB5) == 0x0AB5 && lgtune::chordMaskAt(nullptr, 0, 10, 7) == 7,
              "chordMaskAt");
        Clip clip = detuned(LG_CORPUS_SUNG, 77, 0, 20, 0, 0);
        LGLiveTune p = params(70, 0, 0, clip.mask);
        p.followChords = 1;
        const int32_t songMask = clip.mask;
        std::vector<float> y = tune(clip.audio, p, 256, [&](int64_t sample) { return lgtune::chordMaskAt(chords.data(), int(chords.size()), sample / 25, songMask); });
        auto fo = analyze(y);
        const double shift = lgtune::latencyFrames(kRate, 70) / kRate;
        int inside = 0, total = 0;
        for (const LGCorpusTunedNote &n : clip.notes) {
            for (int k = int(std::ceil((n.onset + 0.04 + shift) / 0.01)); k <= int(std::floor((n.offset - 0.03 + shift) / 0.01)) && k < int(fo.size()); ++k) {
                if (fo[size_t(k)].f0 <= 0) continue;
                double t = k * 0.01 - shift;  // input time the frame came from
                double into = std::fmod(t, 1.5);
                if (into < 0.06 || into > 1.44) continue;  // around chord changes
                int32_t mask = masks[int(t / 1.5) % 4];
                double m = midiOf(fo[size_t(k)].f0);
                int r = int(std::lround(m));
                ++total;
                inside += lgpsola::allowed(r, mask) && std::fabs(m - r) * 100 <= 15;
            }
        }
        double share = total ? double(inside) / total : 0;
        CHECK(share >= 0.97, "chord-follow: %.1f%% of core frames on a chord tone", 100 * share);
        std::printf("tune_live: chord-follow puts %.1f%% of core frames on the chord's tones (%d frames)\n", 100 * share, total);
    }

    // --- Seams: no clicks at voicing changes and target switches -------------------------------
    {
        double worst = -100;
        for (uint32_t seed = 1; seed <= 3; ++seed) {
            Clip c = detuned(LG_CORPUS_SUNG, 90 + seed, seed % 2, 15, 0, 0);
            const float minHz = seed % 2 ? 150.0f : 70.0f;
            std::vector<float> y = tune(c.audio, params(minHz, 0, 0, c.mask));
            const int L = lgtune::latencyFrames(kRate, minHz);
            // High band (> 4 kHz) energy per 5 ms against the dry input in the same window.
            lgpsola::Biquad h1, h2, d1, d2;
            h1.highpass(4000, 0.7071, kRate); h2.highpass(4000, 0.7071, kRate); d1.highpass(4000, 0.7071, kRate); d2.highpass(4000, 0.7071, kRate);
            const size_t w = size_t(0.005 * kRate);
            double eo = 0, ed = 0, peakDry = 0;
            std::vector<std::pair<double, double>> windows;
            for (size_t i = size_t(L); i < y.size(); ++i) {
                double a = h2.run(h1.run(y[i])), b = d2.run(d1.run(c.audio[i - size_t(L)]));
                eo += a * a; ed += b * b;
                if ((i - size_t(L)) % w == w - 1) { windows.push_back({eo, ed}); peakDry = std::max(peakDry, ed); eo = ed = 0; }
            }
            // Each window against the loudest dry window within ±10 ms (a grain may carry the voice up
            // to a period later than the dry path, so a late tail is not a click); windows under
            // -40 dB of the loudest compare with that floor.
            for (size_t k = 0; k < windows.size(); ++k) {
                double reference = 0;
                for (size_t j = k >= 2 ? k - 2 : 0; j <= std::min(windows.size() - 1, k + 2); ++j) reference = std::max(reference, windows[j].second);
                double floor = peakDry * 1e-4;
                double ratio = 10 * std::log10((windows[k].first + floor) / (reference + floor));
                worst = std::max(worst, ratio);
            }
        }
        CHECK(worst <= 6.0, "seam burst %.2f dB (≤ +6)", worst);
        std::printf("tune_live: worst 5 ms high-band burst against the dry voice %+.2f dB\n", worst);
    }

    // --- Formant shift: +3 semitones moves F1/F2 by about x1.19 and leaves the pitch --------------
    {
        const int32_t vowels[6] = {0, 2, 4, 0, 2, 4};
        const float pitches[6] = {48, 50, 52, 53, 55, 57};
        LGCorpusVowelSpec vs{int(kRate), 0, 7, 1.2f, 0, 0};
        std::vector<float> x(size_t(lg_corpus_vowels_length(&vs, 6)));
        const int frames = int(std::ceil(double(x.size()) / kRate / 0.01));
        std::vector<float> truth(size_t(frames) * 2);
        lg_corpus_vowels(&vs, vowels, pitches, 6, x.data(), int(x.size()), truth.data(), frames);
        std::vector<float> y = tune(x, params(70, 0, 0, 0xFFF, 3.0f));
        const int L = lgtune::latencyFrames(kRate, 70);
        std::vector<float> aligned(y.begin() + L, y.end());
        auto formants = [](const std::vector<float> &v) {
            std::vector<float> f(size_t(lg_formants(v.data(), int(v.size()), kRate, nullptr, 0)) * 2);
            lg_formants(v.data(), int(v.size()), kRate, f.data(), int(f.size() / 2));
            return f;
        };
        std::vector<float> fx = formants(x), fy = formants(aligned);
        std::vector<double> moves;
        for (int k = 0; k < frames && 2 * k + 1 < int(std::min(fx.size(), fy.size())); ++k)
            if (truth[size_t(2 * k)] > 0 && fx[size_t(2 * k)] > 0 && fy[size_t(2 * k)] > 0)
                moves.push_back(0.5 * (fy[size_t(2 * k)] / fx[size_t(2 * k)] + fy[size_t(2 * k + 1)] / fx[size_t(2 * k + 1)]));
        std::vector<double> pitchErr;
        auto fo = analyze(aligned);
        for (int i = 0; i < 6; ++i) {
            double on = 0.2 + i * 1.4;
            for (int k = int((on + 0.1) / 0.01); k < int((on + 1.1) / 0.01) && k < int(fo.size()); ++k)
                if (fo[size_t(k)].f0 > 0) pitchErr.push_back(std::fabs(midiOf(fo[size_t(k)].f0) - pitches[i]) * 100);
        }
        const double move = percentile(moves, 0.5), expected = std::pow(2.0, 3.0 / 12.0);
        CHECK(std::fabs(move / expected - 1) <= 0.06 && percentile(pitchErr, 0.5) <= 5, "live formant +3 st: F1/F2 x%.3f (expected x%.3f), pitch median %.2f cents",
              move, expected, percentile(pitchErr, 0.5));
        std::printf("tune_live: formant +3 st moves F1/F2 by x%.3f (expected x%.3f); pitch stays (median %.2f cents)\n", move, expected, percentile(pitchErr, 0.5));
    }

    // --- CPU, allocations, block-size independence, stereo ------------------------------------
    {
        const double ratio = tuneCpu / tunedSeconds;
        CHECK(ratio <= 0.01, "CPU %.3f%% of real time per lane (≤ 1 %%)", 100 * ratio);
        std::printf("tune_live: CPU %.3f%% of real time per mono lane over %.0f s (this machine)\n", 100 * ratio, tunedSeconds);

        Clip c = detuned(LG_CORPUS_SUNG, 5, 1, 6, 0, 0);
        LGLiveTune p = params(150, 30, 0.5f, c.mask, 2.0f, 0.8f);
        std::vector<float> ref = tune(c.audio, p, 256);
        bool same = true;
        for (int block : {1, 37, 64, 512, 4096}) {
            std::vector<float> y = tune(c.audio, p, block);
            same = same && y == ref;
        }
        CHECK(same, "the output does not depend on the block size");

        lgtune::LiveTune t;
        t.init(kRate, 2);
        std::vector<float> l = c.audio, r = c.audio;
        allocations = 0;
        counting = true;
        t.setParams(p);
        for (size_t i = 0; i < l.size(); i += 256) {
            float *ch[2] = {l.data() + i, r.data() + i};
            if (i == 48000 * 3) { LGLiveTune q = p; q.minHz = 70; t.setParams(q); t.setParams(p); }
            t.process(ch, 2, int(std::min<size_t>(256, l.size() - i)), c.mask);
        }
        counting = false;
        CHECK(allocations == 0, "%ld allocations in setParams/process", long(allocations));
        // Stereo with equal channels equals the mono insert on each.
        lgtune::LiveTune m;
        m.init(kRate, 1);
        m.setParams(p);
        std::vector<float> mono = c.audio, sl = c.audio, sr = c.audio;
        lgtune::LiveTune s;
        s.init(kRate, 2);
        s.setParams(p);
        for (size_t i = 0; i < mono.size(); i += 256) {
            int frames = int(std::min<size_t>(256, mono.size() - i));
            float *a[1] = {mono.data() + i};
            float *b[2] = {sl.data() + i, sr.data() + i};
            m.process(a, 1, frames, c.mask);
            s.process(b, 2, frames, c.mask);
        }
        CHECK(sl == mono && sr == mono, "stereo with equal channels equals mono");
    }

    if (failures) {
        std::printf("tune_live: %d failure(s)\n", failures);
        return 1;
    }
    std::printf("tune_live: ok\n");
    return 0;
}
