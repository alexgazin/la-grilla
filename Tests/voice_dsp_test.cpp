// 59 · Voice → MIDI v2 analyzer (GrillaVoice.h) on known signals: argument checks, the 10 ms frame
// grid and its alignment at every input rate, pYIN accuracy on tones and whistles, voicing on
// silence and noise, onsets, beatbox features, chroma, streaming before finish, chunk-size
// determinism, the take limit, and no allocation after create.
// 60 (group T): 10-minute takes. A 600 s take streamed in 4 096-frame chunks is analysed to the
// last frame (60 000), as accurately in its last minute as in its first, push past 600 s is
// refused, and nothing is allocated after create.
#include "GrillaVoice.h"
#include "GrillaVoiceCorpus.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <new>
#include <vector>

static std::atomic<uint64_t> allocations{0};
static std::atomic<bool> countAllocations{false};
[[gnu::noinline]] void *operator new(std::size_t count) {
    if (countAllocations.load()) ++allocations;
    if (void *p = std::malloc(count ? count : 1)) return p;
    throw std::bad_alloc();
}
[[gnu::noinline]] void *operator new[](std::size_t count) { return ::operator new(count); }
[[gnu::noinline]] void *operator new(std::size_t count, const std::nothrow_t &) noexcept {
    if (countAllocations.load()) ++allocations;
    return std::malloc(count ? count : 1);
}
[[gnu::noinline]] void *operator new[](std::size_t count, const std::nothrow_t &tag) noexcept { return ::operator new(count, tag); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

static int failures = 0;
#define CHECK(cond, ...)                                                   \
    do {                                                                   \
        if (!(cond)) {                                                     \
            std::printf("FAIL %s:%d: %s — ", __FILE__, __LINE__, #cond);   \
            std::printf(__VA_ARGS__);                                      \
            std::printf("\n");                                             \
            ++failures;                                                    \
        }                                                                  \
    } while (0)

static const double kPi = 3.14159265358979323846;

static std::vector<float> tone(double rate, double seconds, double hz, double amp, double start = 0, double stop = 1e9, int harmonics = 1) {
    std::vector<float> x(static_cast<size_t>(seconds * rate), 0.0f);
    for (size_t i = 0; i < x.size(); ++i) {
        double t = double(i) / rate;
        if (t < start || t >= stop) continue;
        double env = std::min(1.0, std::min((t - start) / 0.01, (stop - t) / 0.01));
        double v = 0;
        for (int h = 1; h <= harmonics; ++h) v += std::sin(2 * kPi * hz * h * (t - start)) / h;
        x[i] = float(amp * env * v);
    }
    return x;
}

struct Result {
    std::vector<LGVoiceFrame> frames;
    std::vector<float> onsets, strengths, chroma;
    std::vector<LGVoiceOnset> features;
    std::vector<LGVoiceNote> notes;
};

static Result analyze(const std::vector<float> &x, double rate, int mode, int chunk = 512, int seconds = 30) {
    Result r;
    LGVoiceAnalyzer *a = lg_voice_create(rate, mode, seconds);
    if (!a) return r;
    for (size_t i = 0; i < x.size(); i += size_t(chunk)) lg_voice_push(a, x.data() + i, int(std::min<size_t>(size_t(chunk), x.size() - i)));
    lg_voice_finish(a);
    r.frames.resize(size_t(lg_voice_frames(a, nullptr, 0)));
    lg_voice_frames(a, r.frames.data(), int(r.frames.size()));
    int n = lg_voice_onsets(a, nullptr, nullptr, 0);
    r.onsets.resize(size_t(n)); r.strengths.resize(size_t(n));
    lg_voice_onsets(a, r.onsets.data(), r.strengths.data(), n);
    r.features.resize(size_t(lg_voice_onset_features(a, nullptr, 0)));
    lg_voice_onset_features(a, r.features.data(), int(r.features.size()));
    r.chroma.resize(size_t(lg_voice_chroma(a, nullptr, 0)) * 12);
    lg_voice_chroma(a, r.chroma.data(), int(r.chroma.size() / 12));
    r.notes.resize(size_t(lg_voice_notes(a, nullptr, 0)));
    lg_voice_notes(a, r.notes.data(), int(r.notes.size()));
    lg_voice_destroy(a);
    return r;
}

static double cents(double f, double ref) { return 1200.0 * std::log2(f / ref); }

int main() {
    // Arguments.
    CHECK(!lg_voice_create(7999, LG_VOICE_MELODY, 10), "rate below 8 kHz");
    CHECK(!lg_voice_create(96001, LG_VOICE_MELODY, 10), "rate above 96 kHz");
    CHECK(!lg_voice_create(NAN, LG_VOICE_MELODY, 10), "NaN rate");
    CHECK(!lg_voice_create(48000, 4, 10) && !lg_voice_create(48000, -1, 10), "bad mode");
    CHECK(!lg_voice_create(48000, LG_VOICE_MELODY, 0), "no seconds");
    CHECK(!lg_voice_create(48000, LG_VOICE_MELODY, LG_VOICE_MAX_SECONDS + 1), "beyond 600 s");
    CHECK(lg_voice_push(nullptr, nullptr, 0) == 0 && lg_voice_finish(nullptr) == 0 && lg_voice_frames(nullptr, nullptr, 0) == 0, "NULL analyzer");
    CHECK(lg_voice_onsets(nullptr, nullptr, nullptr, 0) == 0 && lg_voice_chroma(nullptr, nullptr, 0) == 0 && lg_voice_notes(nullptr, nullptr, 0) == 0, "NULL readers");
    lg_voice_destroy(nullptr);
    {
        LGVoiceAnalyzer *ten = lg_voice_create(48000, LG_VOICE_MELODY, LG_VOICE_MAX_SECONDS);
        CHECK(LG_VOICE_MAX_SECONDS == 600 && ten != nullptr, "a 10-minute analyzer");
        lg_voice_destroy(ten);
    }

    // Frame grid: frame k is at k × 10 ms; count = floor((samples16k − 1) / 160) + 1.
    for (double rate : {16000.0, 22050.0, 44100.0, 48000.0, 8000.0}) {
        auto x = tone(rate, 2.0, 220.0, 0.3, 0.5, 1.5, 3);
        Result r = analyze(x, rate, LG_VOICE_MELODY, 333);
        long long n16 = (long long)std::ceil(double(x.size()) * 16000.0 / rate);
        CHECK(int(r.frames.size()) == int((n16 - 1) / 160 + 1), "frame count at %.0f Hz: %zu", rate, r.frames.size());
        bool grid = true;
        for (size_t k = 0; k < r.frames.size(); ++k) grid = grid && std::fabs(r.frames[k].time - float(k) * 0.01f) < 1e-5f;
        CHECK(grid, "frame times on the 10 ms grid at %.0f Hz", rate);
        // Voicing starts and ends within 20 ms of the tone, whatever the input rate (delay compensated).
        int first = -1, last = -1;
        for (size_t k = 0; k < r.frames.size(); ++k) if (r.frames[k].f0 > 0) { if (first < 0) first = int(k); last = int(k); }
        CHECK(first >= 48 && first <= 52, "voicing starts at frame %d (tone at 0.50 s, %.0f Hz)", first, rate);
        CHECK(last >= 148 && last <= 152, "voicing ends at frame %d (tone stops at 1.50 s, %.0f Hz)", last, rate);
        double worst = 0;
        for (int k = 60; k < 140; ++k) worst = std::max(worst, std::fabs(cents(r.frames[size_t(k)].f0, 220.0)));
        CHECK(worst < 1.0, "steady 220 Hz within 1 cent at %.0f Hz (worst %.3f)", rate, worst);
        CHECK(r.frames[100].voicedProb > 0.8f, "voiced probability %.2f", r.frames[100].voicedProb);
        CHECK(r.frames[20].voicedProb == 0.0f && r.frames[20].f0 == 0.0f, "silence before the tone is unvoiced");
    }

    // Pitch accuracy across the voice range and the whistle range (pure and harmonic tones).
    {
        int tested = 0, bad = 0;
        double worst = 0;
        for (int midi = 36; midi <= 100; midi += 3) {
            double hz = 440.0 * std::pow(2.0, (midi - 69) / 12.0);
            auto x = tone(48000, 1.0, hz, 0.25, 0.1, 0.9, midi > 84 ? 1 : 4);
            Result r = analyze(x, 48000, LG_VOICE_MELODY);
            for (int k = 25; k < 75; ++k) {
                double c = r.frames[size_t(k)].f0 > 0 ? std::fabs(cents(r.frames[size_t(k)].f0, hz)) : 1e9;
                worst = std::max(worst, c);
                bad += c > 5.0;
                ++tested;
            }
        }
        CHECK(bad == 0, "MIDI 36–100: %d of %d steady frames off by more than 5 cents (worst %.2f)", bad, tested, worst);
        std::printf("voice_dsp: pitch MIDI 36–100, worst steady error %.3f cents\n", worst);
    }

    // Silence and noise stay unvoiced; quiet noise makes no onsets.
    {
        std::vector<float> silence(48000, 0.0f);
        Result r = analyze(silence, 48000, LG_VOICE_MELODY);
        bool none = true;
        for (auto &f : r.frames) none = none && f.f0 == 0 && f.rms == 0 && f.voicedProb == 0;
        CHECK(none && r.onsets.empty() && r.notes.empty(), "digital silence");
        std::vector<float> noise(96000);
        uint32_t s = 12345;
        for (auto &v : noise) { s ^= s << 13; s ^= s >> 17; s ^= s << 5; v = (float(s) / 4294967296.0f - 0.5f) * 0.1f; }
        Result n = analyze(noise, 48000, LG_VOICE_MELODY);
        int voiced = 0;
        for (auto &f : n.frames) voiced += f.f0 > 0;
        CHECK(voiced <= int(n.frames.size()) / 20, "white noise voiced in %d of %zu frames", voiced, n.frames.size());
        CHECK(n.notes.empty(), "white noise makes %zu notes", n.notes.size());
        CHECK(n.frames[100].flatness > 0.4f, "noise flatness %.2f", n.frames[100].flatness);
    }

    // Frame features on a tone: rms, centroid, ratios, flatness.
    {
        auto x = tone(16000, 1.0, 1000.0, 0.5);
        Result r = analyze(x, 16000, LG_VOICE_MELODY);
        const LGVoiceFrame &f = r.frames[50];
        CHECK(std::fabs(f.rms - 0.3536f) < 0.01f, "rms of a 0.5 sine %.4f", f.rms);
        CHECK(std::fabs(f.centroid - 1000.0f) < 60.0f, "centroid %.1f", f.centroid);
        CHECK(f.lowRatio < 0.01f && f.highRatio < 0.01f && f.flatness < 0.05f, "ratios %.3f %.3f flatness %.3f", f.lowRatio, f.highRatio, f.flatness);
    }

    // Onsets: tone bursts at known times are found within 15 ms, the second at least 60 ms later.
    {
        std::vector<float> x(16000 * 4, 0.0f);
        const double times[5] = {0.5, 1.1, 1.7, 2.35, 3.0};
        for (double t0 : times) {
            auto b = tone(16000, 4.0, 330.0, 0.4, t0, t0 + 0.3, 4);
            for (size_t i = 0; i < x.size(); ++i) x[i] += b[i];
        }
        Result r = analyze(x, 16000, LG_VOICE_MELODY);
        CHECK(r.onsets.size() == 5, "5 onsets, found %zu", r.onsets.size());
        for (size_t i = 0; i < std::min<size_t>(5, r.onsets.size()); ++i) {
            CHECK(std::fabs(r.onsets[i] - times[i]) < 0.015, "onset %zu at %.3f (truth %.3f)", i, r.onsets[i], times[i]);
            CHECK(r.strengths[i] > 0, "positive strength");
        }
        CHECK(r.notes.size() == 5, "5 notes, found %zu", r.notes.size());
        for (auto &n : r.notes) CHECK(std::fabs(n.pitch - 63.98f) < 0.1f && n.confidence > 0.7f, "note pitch %.2f conf %.2f", n.pitch, n.confidence);
    }

    // Beatbox features and the default classes on the synthetic corpus (one clip, clean).
    {
        LGCorpusSpec spec{};
        spec.kind = LG_CORPUS_BEATBOX; spec.seed = 3; spec.sampleRate = 48000; spec.seconds = 12;
        std::vector<float> x(static_cast<size_t>(lg_corpus_length(&spec)));
        int count = 0;
        lg_corpus_render(&spec, nullptr, 0, nullptr, 0, &count, nullptr, 0);
        std::vector<LGCorpusEvent> truth(static_cast<size_t>(count));
        lg_corpus_render(&spec, x.data(), int(x.size()), truth.data(), count, &count, nullptr, 0);
        Result r = analyze(x, 48000, LG_VOICE_BEATBOX);
        double kickLow = 0, hatHigh = 0;
        int kicks = 0, hats = 0;
        for (auto &o : r.features) {
            CHECK(o.kind >= LG_BEATBOX_KICK && o.kind <= LG_BEATBOX_OPEN_HAT && o.confidence >= 0 && o.confidence <= 1, "class %d", o.kind);
            CHECK(o.peakDB < 0 && o.peakDB > -60 && o.zcr >= 0 && o.decay >= 0 && o.decay <= 0.6f, "features in range");
            if (o.kind == LG_BEATBOX_KICK) { kickLow += o.lowRatio; ++kicks; }
            if (o.kind == LG_BEATBOX_CLOSED_HAT || o.kind == LG_BEATBOX_OPEN_HAT) { hatHigh += o.highRatio; ++hats; }
        }
        CHECK(kicks > 0 && kickLow / kicks > 0.5, "kicks are low (%.2f)", kicks ? kickLow / kicks : 0.0);
        CHECK(hats > 0 && hatHigh / hats > 0.5, "hats are high (%.2f)", hats ? hatHigh / hats : 0.0);
        CHECK(r.features.size() == r.onsets.size(), "one feature row per onset");
    }

    // Chroma: a C major triad (C4 E4 G4) lights C, E and G; a beat-synchronous mean agrees.
    {
        std::vector<float> x(16000 * 2, 0.0f);
        for (double hz : {261.63, 329.63, 392.0}) {
            auto t = tone(16000, 2.0, hz, 0.2, 0.0, 2.0, 3);
            for (size_t i = 0; i < x.size(); ++i) x[i] += t[i];
        }
        LGVoiceAnalyzer *a = lg_voice_create(16000, LG_VOICE_CHORDS, 10);
        lg_voice_push(a, x.data(), int(x.size()));
        lg_voice_finish(a);
        int frames = lg_voice_chroma(a, nullptr, 0);
        CHECK(frames == lg_voice_frames(a, nullptr, 0), "one chroma vector per frame (%d)", frames);
        std::vector<float> c(static_cast<size_t>(frames) * 12);
        lg_voice_chroma(a, c.data(), frames);
        const float *mid = &c[100 * 12];
        float others = 0;
        for (int b = 0; b < 12; ++b) if (b != 0 && b != 4 && b != 7) others = std::max(others, mid[b]);
        CHECK(mid[0] > 0.6f && mid[4] > 0.6f && mid[7] > 0.6f && others < 0.5f, "C E G %.2f %.2f %.2f, others ≤ %.2f", mid[0], mid[4], mid[7], others);
        float bounds[3] = {0.2f, 1.0f, 1.8f}, sync[24];
        CHECK(lg_voice_chroma_sync(a, bounds, 3, sync) == 2, "two beat segments");
        CHECK(sync[0] > 0.6f && sync[4] > 0.6f && sync[7] > 0.6f && std::max({sync[0], sync[4], sync[7]}) == 1.0f, "beat-synchronous chroma");
        CHECK(lg_voice_poly_engine(a) == (lg_basic_pitch_available() ? LG_VOICE_POLY_BASIC_PITCH : LG_VOICE_POLY_KLAPURI), "chords mode engine");
        std::vector<LGVoiceNote> poly(64);
        int np = lg_voice_poly_notes(a, poly.data(), 64);
        int found = 0;
        for (int i = 0; i < np; ++i) found += (poly[size_t(i)].pitch == 60.0f || poly[size_t(i)].pitch == 64.0f || poly[size_t(i)].pitch == 67.0f);
        CHECK(found >= 3, "poly draft finds C4 E4 G4 (%d of %d notes)", found, np);
        lg_voice_destroy(a);
        LGVoiceAnalyzer *lite = lg_voice_create(16000, LG_VOICE_CHORDS_LITE, 10);
        lg_voice_push(lite, x.data(), int(x.size()));
        lg_voice_finish(lite);
        CHECK(lg_voice_poly_engine(lite) == LG_VOICE_POLY_KLAPURI, "chords-lite mode uses Klapuri");
        np = lg_voice_poly_notes(lite, poly.data(), 64);
        found = 0;
        for (int i = 0; i < np; ++i) found += (poly[size_t(i)].pitch == 60.0f || poly[size_t(i)].pitch == 64.0f || poly[size_t(i)].pitch == 67.0f);
        CHECK(found >= 3, "Klapuri draft finds C4 E4 G4 (%d of %d notes)", found, np);
        lg_voice_destroy(lite);
        LGVoiceAnalyzer *m = lg_voice_create(16000, LG_VOICE_MELODY, 10);
        CHECK(lg_voice_poly_notes(m, nullptr, 0) == 0 && lg_voice_poly_engine(m) == LG_VOICE_POLY_NONE, "no poly draft in melody mode");
        lg_voice_destroy(m);
    }

    // Streaming: frames older than the 1 s HMM lag are final while recording, and equal the
    // frames after finish; push past maxSeconds returns 0.
    {
        LGCorpusSpec spec{};
        spec.kind = LG_CORPUS_SUNG; spec.seed = 9; spec.sampleRate = 48000; spec.seconds = 8;
        std::vector<float> x(static_cast<size_t>(lg_corpus_length(&spec)));
        lg_corpus_render(&spec, x.data(), int(x.size()), nullptr, 0, nullptr, nullptr, 0);
        LGVoiceAnalyzer *a = lg_voice_create(48000, LG_VOICE_MELODY, 8);
        lg_voice_push(a, x.data(), 48000 * 4);
        int early = lg_voice_frames(a, nullptr, 0);
        CHECK(early >= 280 && early <= 300, "after 4 s, %d frames are final", early);
        std::vector<LGVoiceFrame> partial(static_cast<size_t>(early));
        lg_voice_frames(a, partial.data(), early);
        CHECK(lg_voice_push(a, x.data() + 48000 * 4, int(x.size()) - 48000 * 4) == 1, "the rest fits");
        std::vector<float> extra(4800, 0.1f);
        CHECK(lg_voice_push(a, extra.data(), 4800) == 0, "push past maxSeconds is refused");
        lg_voice_finish(a);
        CHECK(lg_voice_push(a, extra.data(), 10) == 0 && lg_voice_finish(a) == 1, "after finish");
        std::vector<LGVoiceFrame> all(static_cast<size_t>(lg_voice_frames(a, nullptr, 0)));
        lg_voice_frames(a, all.data(), int(all.size()));
        CHECK(std::memcmp(all.data(), partial.data(), partial.size() * sizeof(LGVoiceFrame)) == 0, "streamed frames are final");
        CHECK(all.size() == 800, "8 s = 800 frames (%zu)", all.size());
        lg_voice_destroy(a);
    }

    // Determinism: any chunking gives byte-identical results; no allocation after create.
    for (int mode : {LG_VOICE_MELODY, LG_VOICE_BEATBOX, LG_VOICE_CHORDS, LG_VOICE_CHORDS_LITE}) {
        LGCorpusSpec spec{};
        spec.kind = mode == LG_VOICE_BEATBOX ? LG_CORPUS_BEATBOX : (mode >= LG_VOICE_CHORDS ? LG_CORPUS_POLY : LG_CORPUS_VIBRATO);
        spec.seed = 4; spec.sampleRate = 44100; spec.seconds = 6; spec.snrDB = 25;
        std::vector<float> x(static_cast<size_t>(lg_corpus_length(&spec)));
        lg_corpus_render(&spec, x.data(), int(x.size()), nullptr, 0, nullptr, nullptr, 0);
        Result a = analyze(x, 44100, mode, 1);
        Result b = analyze(x, 44100, mode, 4410);
        Result c = analyze(x, 44100, mode, int(x.size()));
        bool same = a.frames.size() == b.frames.size() && a.frames.size() == c.frames.size() &&
                    std::memcmp(a.frames.data(), b.frames.data(), a.frames.size() * sizeof(LGVoiceFrame)) == 0 &&
                    std::memcmp(a.frames.data(), c.frames.data(), a.frames.size() * sizeof(LGVoiceFrame)) == 0 &&
                    a.onsets == b.onsets && a.onsets == c.onsets && a.chroma == b.chroma && a.chroma == c.chroma;
        CHECK(same, "chunk-size determinism (mode %d)", mode);

        LGVoiceAnalyzer *an = lg_voice_create(44100, mode, 6);
        std::vector<LGVoiceFrame> frames(700);
        std::vector<float> times(256), strengths(256), chroma(700 * 12);
        std::vector<LGVoiceOnset> features(256);
        std::vector<LGVoiceNote> notes(256);
        allocations = 0;
        countAllocations = true;
        for (size_t i = 0; i < x.size(); i += 441) lg_voice_push(an, x.data() + i, int(std::min<size_t>(441, x.size() - i)));
        lg_voice_frames(an, frames.data(), 700);
        lg_voice_finish(an);
        lg_voice_frames(an, frames.data(), 700);
        lg_voice_onsets(an, times.data(), strengths.data(), 256);
        lg_voice_onset_features(an, features.data(), 256);
        lg_voice_chroma(an, chroma.data(), 700);
        lg_voice_notes(an, notes.data(), 256);
        lg_voice_poly_notes(an, notes.data(), 256);
        countAllocations = false;
        CHECK(allocations == 0, "%llu allocations after create (mode %d)", (unsigned long long)allocations.load(), mode);
        lg_voice_destroy(an);
    }

    // 60 · A 10-minute take (LG_VOICE_MAX_SECONDS = 600), streamed like the app streams a take file:
    // a 60 s corpus clip ten times over in 4 096-frame chunks at 48 kHz. Every frame up to 600 s is
    // there, the last minute is transcribed as well as the first, the 601st second is refused, no
    // allocation happens after create, and the analysis stays near 1 % of real time.
    {
        LGCorpusSpec spec{};
        spec.kind = LG_CORPUS_SUNG; spec.seed = 31; spec.sampleRate = 48000; spec.seconds = 60; spec.voice = 1;
        std::vector<float> clip(static_cast<size_t>(lg_corpus_length(&spec)));
        int count = 0;
        lg_corpus_render(&spec, clip.data(), int(clip.size()), nullptr, 0, &count, nullptr, 0);
        std::vector<LGCorpusEvent> truth(static_cast<size_t>(count));
        lg_corpus_render(&spec, clip.data(), int(clip.size()), truth.data(), count, &count, nullptr, 0);
        clip.resize(48000 * 60);  // exactly 60 s, so ten copies are exactly 600 s
        LGVoiceAnalyzer *a = lg_voice_create(48000, LG_VOICE_MELODY, LG_VOICE_MAX_SECONDS);
        std::vector<LGVoiceFrame> frames(60100);
        std::vector<LGVoiceNote> notes(60 * 20 * 10 + 64);
        std::vector<float> extra(4800, 0.1f);
        allocations = 0;
        countAllocations = true;
        const std::clock_t start = std::clock();
        bool accepted = true;
        for (int copy = 0; copy < 10; ++copy)
            for (size_t i = 0; i < clip.size(); i += 4096) accepted = accepted && lg_voice_push(a, clip.data() + i, int(std::min<size_t>(4096, clip.size() - i))) == 1;
        const bool refused = lg_voice_push(a, extra.data(), int(extra.size())) == 0;
        lg_voice_finish(a);
        const double cpu = double(std::clock() - start) / CLOCKS_PER_SEC;
        const int frameCount = lg_voice_frames(a, frames.data(), int(frames.size()));
        const int noteCount = lg_voice_notes(a, notes.data(), int(notes.size()));
        countAllocations = false;
        CHECK(accepted && refused, "600 s accepted (%d), the 601st second refused (%d)", int(accepted), int(refused));
        CHECK(frameCount == 60000, "600 s = 60 000 frames (%d)", frameCount);
        CHECK(allocations == 0, "%llu allocations after create over 600 s", (unsigned long long)allocations.load());
        bool timed = frameCount > 0;
        for (int k = 0; k < frameCount; k += 997) timed = timed && std::fabs(frames[size_t(k)].time - float(k) * 0.01f) < 1e-3f;
        CHECK(timed && std::fabs(frames[59999].time - 599.99f) < 1e-3f, "frame times hold to 600 s (last %.3f)", frameCount ? frames[size_t(frameCount - 1)].time : 0.0f);
        // Note F1 in the first and the last minute against the clip's truth (shifted for the last).
        auto minuteScore = [&](int minute) {
            std::vector<LGCorpusEvent> est;
            for (int i = 0; i < noteCount; ++i) {
                const LGVoiceNote &n = notes[size_t(i)];
                if (n.onset < minute * 60.0f || n.onset >= minute * 60.0f + 60.0f) continue;
                LGCorpusEvent e{};
                e.onset = n.onset - minute * 60.0f; e.offset = e.onset + n.duration; e.pitch = std::round(n.pitch); e.type = LG_CORPUS_EVENT_NOTE;
                est.push_back(e);
            }
            return lg_corpus_note_score(truth.data(), int(truth.size()), est.data(), int(est.size()), 0.05f, 50.0f, 0).f1;
        };
        const float first = minuteScore(0), last = minuteScore(9);
        CHECK(first >= 0.85f && last >= first - 0.02f, "note F1 first minute %.3f, last minute %.3f", first, last);
        CHECK(cpu / 600.0 <= 0.03, "600 s analysed at %.2f%% of real time", 100.0 * cpu / 600.0);
        std::printf("voice_dsp: 600 s take: %d frames, note F1 %.3f (first minute) / %.3f (last minute), %.2f%% of real time, %llu allocations after create\n",
                    frameCount, first, last, 100.0 * cpu / 600.0, (unsigned long long)allocations.load());
        lg_voice_destroy(a);
    }

    // Non-finite input is treated as silence.
    {
        std::vector<float> x(16000, NAN);
        Result r = analyze(x, 16000, LG_VOICE_MELODY);
        bool clean = !r.frames.empty();
        for (auto &f : r.frames) clean = clean && std::isfinite(f.rms) && f.f0 == 0;
        CHECK(clean, "NaN input");
    }

    if (failures) {
        std::printf("voice_dsp: %d failure(s)\n", failures);
        return 1;
    }
    std::printf("voice_dsp: ok\n");
    return 0;
}
