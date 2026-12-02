// 59 · Basic Pitch C++ port parity (architect §B4 gate): for each fixture in
// Tests/Fixtures/basic_pitch/*.lgbp the clip is regenerated from the synthetic corpus at 22.05 kHz,
// run through the port, and compared with the reference package's posteriorgrams (onnxruntime on
// basic-pitch 0.4.0's nmp.onnx, quantised to uint8; cells ≤ 38/255 stored as "≤ 38"): within 2/255
// on ≥ 99.9 % of cells, and the
// same note list after the reference decoding (onset 0.5, frame 0.3, 11 frames, melodia trick).
// Also: onset F1 on poly renders through the analyzer (≥ 0.80), streaming = one-shot, and the
// API edges.
//
// Tooling (not run in CI):
//   GRILLA_BASIC_PITCH_DUMP=<dir>    write the fixture clips (clip_<name>.f32 + .spec) for
//                                    scripts/voice/export_basic_pitch.py goldens
//   GRILLA_BASIC_PITCH_LAYERS=<dir>  compare the CQT + harmonic stack and the first conv layer
//                                    with ref_stack.f32 / ref_conv1.f32 from `export_basic_pitch.py
//                                    layers` (the day-5 go/no-go check)
#include "BasicPitch.hpp"
#include "GrillaVoice.h"
#include "GrillaVoiceCorpus.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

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

struct Fixture { const char *name; int kind; uint32_t seed; float seconds; int voice; float snr; int reverb; };
static const Fixture kFixtures[] = {
    {"poly_piano", LG_CORPUS_POLY, 2, 4, 0, 0, 0},
    {"poly_guitar", LG_CORPUS_POLY, 3, 4, 0, 0, 0},
    {"poly_room", LG_CORPUS_POLY, 8, 4, 0, 20, 1},
    {"sung", LG_CORPUS_SUNG, 5, 4, 1, 0, 0},
    {"hum", LG_CORPUS_HUM, 6, 4, 0, 0, 0},
    {"whistle", LG_CORPUS_WHISTLE, 7, 4, 0, 0, 0},
};

static std::vector<float> renderClip(const Fixture &f) {
    LGCorpusSpec spec{};
    spec.kind = f.kind; spec.seed = f.seed; spec.sampleRate = 22050; spec.seconds = f.seconds; spec.voice = f.voice;
    spec.snrDB = f.snr; spec.reverb = f.reverb;
    std::vector<float> x(static_cast<size_t>(lg_corpus_length(&spec)));
    lg_corpus_render(&spec, x.data(), int(x.size()), nullptr, 0, nullptr, nullptr, 0);
    return x;
}

static std::string fixtureDir() {
    std::string file = __FILE__;
    size_t slash = file.find_last_of('/');
    return (slash == std::string::npos ? std::string(".") : file.substr(0, slash)) + "/Fixtures/basic_pitch/";
}

static bool readFile(const std::string &path, std::vector<unsigned char> &out) {
    FILE *f = std::fopen(path.c_str(), "rb");
    if (!f) return false;
    std::fseek(f, 0, SEEK_END);
    long size = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    out.resize(size_t(std::max(0L, size)));
    size_t got = std::fread(out.data(), 1, out.size(), f);
    std::fclose(f);
    return got == out.size();
}

struct Golden {
    int32_t kind = 0, voice = 0;
    uint32_t seed = 0, frames = 0, floor = 0;
    float seconds = 0;
    std::vector<unsigned char> grams;  // frames × 440 (onset 88, note 88, contour 264)
    struct Note { int32_t start, end, pitch; float amplitude; };
    std::vector<Note> notes;
};

static bool parse(const std::vector<unsigned char> &b, Golden &g) {
    if (b.size() < 36 || std::memcmp(b.data(), "LGBP", 4) != 0) return false;
    uint32_t version, rleBytes;
    std::memcpy(&version, &b[4], 4);
    std::memcpy(&g.kind, &b[8], 4);
    std::memcpy(&g.seed, &b[12], 4);
    std::memcpy(&g.seconds, &b[16], 4);
    std::memcpy(&g.voice, &b[20], 4);
    std::memcpy(&g.frames, &b[24], 4);
    std::memcpy(&rleBytes, &b[28], 4);
    std::memcpy(&g.floor, &b[32], 4);
    if (version != 2 || g.floor > 64 || 36 + size_t(rleBytes) + 4 > b.size()) return false;
    size_t i = 36, end = 36 + rleBytes;
    while (i < end) {
        if (b[i] == 0) { if (i + 1 >= end) return false; g.grams.insert(g.grams.end(), b[i + 1], (unsigned char)g.floor); i += 2; }
        else { if (b[i] + g.floor > 255) return false; g.grams.push_back((unsigned char)(b[i] + g.floor)); ++i; }
    }
    if (g.grams.size() != size_t(g.frames) * 440) return false;
    uint32_t count;
    std::memcpy(&count, &b[end], 4);
    if (end + 4 + size_t(count) * 16 != b.size()) return false;
    for (uint32_t n = 0; n < count; ++n) {
        Golden::Note note;
        std::memcpy(&note, &b[end + 4 + n * 16], 16);
        g.notes.push_back(note);
    }
    return true;
}

int main() {
    std::printf("basic_pitch: weights %s\n", lg_basic_pitch_available() ? "built in (go)" : "absent (no-go: Klapuri fallback only)");
    if (!lg_basic_pitch_available()) {
        CHECK(lg_basic_pitch_create(22050, 10, 0) == nullptr, "no model without weights");
        std::printf(failures ? "basic_pitch: failures\n" : "basic_pitch: ok (no-go build)\n");
        return failures ? 1 : 0;
    }
    // API edges.
    CHECK(!lg_basic_pitch_create(7999, 10, 0) && !lg_basic_pitch_create(22050, 0, 0) && !lg_basic_pitch_create(22050, LG_VOICE_MAX_SECONDS + 1, 0), "bad arguments");
    CHECK(lg_basic_pitch_push(nullptr, nullptr, 0) == 0 && lg_basic_pitch_finish(nullptr) == 0 && lg_basic_pitch_notes(nullptr, nullptr, 0) == 0, "NULL model");
    lg_basic_pitch_destroy(nullptr);

    if (const char *dir = std::getenv("GRILLA_BASIC_PITCH_DUMP")) {
        for (const Fixture &f : kFixtures) {
            std::vector<float> x = renderClip(f);
            std::string base = std::string(dir) + "/clip_" + f.name;
            if (FILE *out = std::fopen((base + ".f32").c_str(), "wb")) { std::fwrite(x.data(), sizeof(float), x.size(), out); std::fclose(out); }
            if (FILE *out = std::fopen((base + ".spec").c_str(), "w")) { std::fprintf(out, "%d %u %g %d\n", f.kind, f.seed, double(f.seconds), f.voice); std::fclose(out); }
        }
        std::printf("basic_pitch: wrote %zu clips to %s\n", sizeof kFixtures / sizeof kFixtures[0], dir);
    }

    if (const char *dir = std::getenv("GRILLA_BASIC_PITCH_LAYERS")) {
        std::vector<float> x = renderClip(kFixtures[0]);
        std::vector<float> window(43844, 0.0f);
        std::copy(x.begin(), x.begin() + std::min<size_t>(x.size(), 43844), window.begin());
        std::vector<float> stacked, conv1;
        lgvoice::BasicPitch::firstLayers(window.data(), stacked, conv1);
        std::vector<unsigned char> raw;
        // The reference stack is [t][309][8] before its slice to 264 bins; conv1 is NCHW [8][t][264].
        auto compare = [&](const char *name, const std::vector<float> &mine, bool nchw) {
            std::vector<unsigned char> bytes;
            if (!readFile(std::string(dir) + "/" + name, bytes)) { std::printf("  %s: missing\n", name); return; }
            const float *ref = reinterpret_cast<const float *>(bytes.data());
            size_t n = bytes.size() / 4;
            std::vector<float> diffs;
            double scale = 0;
            for (size_t i = 0; i < mine.size(); ++i) {
                // mine is [t][f][c]; the reference conv output is NCHW [c][t][f].
                size_t c = i % 8, f = (i / 8) % 264, t = i / (8 * 264);
                size_t at = nchw ? (c * 172 + t) * 264 + f : (t * 309 + f) * 8 + c;
                if (at >= n) { diffs.push_back(1e9f); continue; }
                diffs.push_back(std::fabs(ref[at] - mine[i]));
                scale = std::max(scale, double(std::fabs(ref[at])));
            }
            std::vector<float> sorted = diffs;
            std::sort(sorted.begin(), sorted.end());
            float median = sorted[sorted.size() / 2], p99 = sorted[size_t(0.99 * double(sorted.size()))], worst = sorted.back();
            std::printf("  %s: %zu values, |diff| median %.2g, p99 %.2g, max %.2g (max |value| %.3g)\n", name, mine.size(), median, p99, worst, scale);
            // Float32 noise only: the largest differences sit in cells 60 dB under the window peak,
            // where the normalised log magnifies rounding in both implementations.
            CHECK(median <= 1e-5f && p99 <= 1e-3f && worst <= 5e-3f, "%s parity", name);
        };
        if (FILE *out = std::fopen((std::string(dir) + "/mine_stack.f32").c_str(), "wb")) { std::fwrite(stacked.data(), 4, stacked.size(), out); std::fclose(out); }
        if (FILE *out = std::fopen((std::string(dir) + "/mine_conv1.f32").c_str(), "wb")) { std::fwrite(conv1.data(), 4, conv1.size(), out); std::fclose(out); }
        std::printf("basic_pitch: first layers vs the reference graph\n");
        compare("ref_stack.f32", stacked, false);
        compare("ref_conv1.f32", conv1, true);
    }

    // Posteriorgram and note parity against the reference goldens.
    int fixtures = 0;
    for (const Fixture &f : kFixtures) {
        std::vector<unsigned char> bytes;
        Golden g;
        if (!readFile(fixtureDir() + f.name + ".lgbp", bytes) || !parse(bytes, g)) {
            CHECK(false, "fixture %s missing or unreadable", f.name);
            continue;
        }
        ++fixtures;
        CHECK(g.kind == f.kind && g.seed == f.seed && g.seconds == f.seconds && g.voice == f.voice, "%s spec", f.name);
        std::vector<float> x = renderClip(f);
        LGBasicPitch *b = lg_basic_pitch_create(22050, 10, 1);
        for (size_t i = 0; i < x.size(); i += 2205) lg_basic_pitch_push(b, x.data() + i, int(std::min<size_t>(2205, x.size() - i)));
        lg_basic_pitch_finish(b);
        int frames = lg_basic_pitch_frame_count(b);
        CHECK(frames == int(g.frames), "%s: %d frames, reference %u", f.name, frames, g.frames);
        std::vector<float> onset(size_t(frames) * 88), note(size_t(frames) * 88), contour(size_t(frames) * 264);
        lg_basic_pitch_posteriorgram(b, 0, onset.data(), frames);
        lg_basic_pitch_posteriorgram(b, 1, note.data(), frames);
        lg_basic_pitch_posteriorgram(b, 2, contour.data(), frames);
        size_t cells = 0, within = 0;
        int worst = 0;
        for (int t = 0; t < std::min(frames, int(g.frames)); ++t) {
            for (int c = 0; c < 440; ++c) {
                float v = c < 88 ? onset[size_t(t) * 88 + c] : (c < 176 ? note[size_t(t) * 88 + c - 88] : contour[size_t(t) * 264 + c - 176]);
                int q = int(std::lround(std::min(1.0f, std::max(0.0f, v)) * 255.0f));
                int ref = int(g.grams[size_t(t) * 440 + c]);
                // A floor cell only says "≤ floor/255" (the sigmoid baseline, far below the thresholds).
                int d = ref == int(g.floor) ? std::max(0, q - ref) : std::abs(q - ref);
                worst = std::max(worst, d);
                if (d > 2 && std::getenv("GRILLA_BASIC_PITCH_VERBOSE")) std::printf("    %s frame %d cell %d: port %d reference %d\n", f.name, t, c, q, ref);
                within += d <= 2;
                ++cells;
            }
        }
        double share = cells ? double(within) / cells : 0;
        std::vector<LGVoiceNote> notes(1024);
        int count = lg_basic_pitch_notes(b, notes.data(), 1024);
        // Reference note times from frame indices (basic_pitch.note_creation.model_frames_to_time).
        const double offset = 256.0 / 22050 * (172 - 43844.0 / 256) + 0.0018;
        auto seconds = [&](int i) { return i * 256.0 / 22050 - offset * std::floor(i / 172.0); };
        int same = 0;
        for (const Golden::Note &r : g.notes) {
            for (int i = 0; i < count; ++i) {
                const LGVoiceNote &n = notes[size_t(i)];
                if (int(n.pitch) == r.pitch && std::fabs(n.onset - seconds(r.start)) < 1e-4 && std::fabs(n.onset + n.duration - seconds(r.end)) < 1e-4 &&
                    std::fabs(n.confidence - r.amplitude) < 2e-3f) { ++same; break; }
            }
        }
        std::printf("basic_pitch %-12s %4d frames, %.4f%% cells within 2/255 (worst %d/255), notes %d/%zu identical (port %d)\n",
                    f.name, frames, share * 100, worst, same, g.notes.size(), count);
        CHECK(share >= 0.999, "%s: %.5f of cells within 2/255", f.name, share);
        CHECK(same == int(g.notes.size()) && count == int(g.notes.size()), "%s: notes %d of %zu identical, port has %d", f.name, same, g.notes.size(), count);
        lg_basic_pitch_destroy(b);

        // Streaming in odd chunks at another input rate still decodes to a close note list.
        if (f.kind == LG_CORPUS_POLY && f.snr == 0) {
            LGBasicPitch *s = lg_basic_pitch_create(22050, 10, 0);
            for (size_t i = 0; i < x.size(); i += 777) lg_basic_pitch_push(s, x.data() + i, int(std::min<size_t>(777, x.size() - i)));
            lg_basic_pitch_finish(s);
            std::vector<LGVoiceNote> again(1024);
            int n2 = lg_basic_pitch_notes(s, again.data(), 1024);
            bool equal = n2 == count;
            for (int i = 0; equal && i < n2; ++i) equal = std::memcmp(&again[size_t(i)], &notes[size_t(i)], sizeof(LGVoiceNote)) == 0;
            CHECK(equal, "%s: chunking changes the notes", f.name);
            CHECK(lg_basic_pitch_posteriorgram(s, 2, nullptr, 0) == 0, "no contour unless kept");
            lg_basic_pitch_destroy(s);
        }
    }
    CHECK(fixtures == int(sizeof kFixtures / sizeof kFixtures[0]), "%d fixtures", fixtures);

    // Onset F1 on our poly renders through the analyzer (48 kHz input, resampled to 22.05 kHz).
    {
        int ref = 0, est = 0, matched = 0;
        for (uint32_t seed = 40; seed < 44; ++seed) {
            LGCorpusSpec spec{};
            spec.kind = LG_CORPUS_POLY; spec.seed = seed; spec.sampleRate = 48000; spec.seconds = 12;
            std::vector<float> x(static_cast<size_t>(lg_corpus_length(&spec)));
            int count = 0;
            lg_corpus_render(&spec, nullptr, 0, nullptr, 0, &count, nullptr, 0);
            std::vector<LGCorpusEvent> truth(static_cast<size_t>(count));
            lg_corpus_render(&spec, x.data(), int(x.size()), truth.data(), count, &count, nullptr, 0);
            LGVoiceAnalyzer *a = lg_voice_create(48000, LG_VOICE_CHORDS, 13);
            CHECK(lg_voice_poly_engine(a) == LG_VOICE_POLY_BASIC_PITCH, "chords mode uses Basic Pitch");
            lg_voice_push(a, x.data(), int(x.size()));
            lg_voice_finish(a);
            std::vector<LGVoiceNote> poly(512);
            int n = lg_voice_poly_notes(a, poly.data(), 512);
            lg_voice_destroy(a);
            std::vector<LGCorpusEvent> e;
            for (int i = 0; i < n; ++i) { LGCorpusEvent ev{}; ev.onset = poly[size_t(i)].onset; ev.offset = ev.onset + poly[size_t(i)].duration; ev.pitch = poly[size_t(i)].pitch; ev.type = LG_CORPUS_EVENT_NOTE; e.push_back(ev); }
            LGCorpusScore s = lg_corpus_note_score(truth.data(), count, e.data(), int(e.size()), 0.05f, 50, 0);
            ref += s.reference; est += s.estimate; matched += s.matched;
        }
        double p = est ? double(matched) / est : 0, r = ref ? double(matched) / ref : 0, f1 = p + r > 0 ? 2 * p * r / (p + r) : 0;
        std::printf("basic_pitch: poly renders onset+pitch F1 %.4f (P %.3f R %.3f, %d notes)\n", f1, p, r, ref);
        CHECK(f1 >= 0.80, "Basic Pitch onset F1 %.4f on our renders", f1);
    }

    if (failures) {
        std::printf("basic_pitch: %d failure(s)\n", failures);
        return 1;
    }
    std::printf("basic_pitch: ok\n");
    return 0;
}
