// 60 · Harmony renders (GrillaTune.h with the harmony truths of GrillaVoiceCorpus.h; group T;
// architect A3 and B1 harmony_render_test). A corpus lead is analysed (pYIN), each harmony line's
// target curve is the truth harmony pitch plus 0.7 x the lead's deviation from its note (vibrato and
// scoops kept, as HarmonyWriter's render does), the line is rendered from the lead's own voice
// (PSOLA; WORLD when it passed its gate) with a per-line formant shift and a seeded timing spread, and
// the render is measured with pYIN: every note's median pitch within ±10 cents of its target, and the
// interval class to the lead right for ≥ 95 % of the notes (the rest are diatonic fallbacks).
#include "GrillaTune.h"
#include "GrillaVoice.h"
#include "GrillaVoiceCorpus.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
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
static double midiOf(double hz) { return 69.0 + 12.0 * std::log2(hz / 440.0); }
static double hzOf(double midi) { return 440.0 * std::pow(2.0, (midi - 69.0) / 12.0); }

struct Frames { std::vector<float> hz, voiced; };
static Frames analyze(const std::vector<float> &x) {
    LGVoiceAnalyzer *a = lg_voice_create(kRate, LG_VOICE_MELODY, int(std::ceil(double(x.size()) / kRate)) + 1);
    lg_voice_push(a, x.data(), int(x.size()));
    lg_voice_finish(a);
    std::vector<LGVoiceFrame> f(size_t(lg_voice_frames(a, nullptr, 0)));
    lg_voice_frames(a, f.data(), int(f.size()));
    lg_voice_destroy(a);
    Frames r;
    for (const LGVoiceFrame &v : f) { r.hz.push_back(v.f0); r.voiced.push_back(v.voicedProb); }
    return r;
}
static double median(std::vector<double> v) {
    if (v.empty()) return NAN;
    std::sort(v.begin(), v.end());
    return v[v.size() / 2];
}
// Median MIDI pitch over a note's core (first 40 ms and last 30 ms left out).
static double coreMedian(const Frames &f, double onset, double offset) {
    std::vector<double> p;
    for (int k = int(std::ceil((onset + 0.04) / 0.01)); k <= int(std::floor((offset - 0.03) / 0.01)) && k < int(f.hz.size()); ++k)
        if (k >= 0 && f.hz[size_t(k)] > 0) p.push_back(midiOf(f.hz[size_t(k)]));
    return p.size() >= 5 ? median(p) : NAN;
}

int main() {
    const int engine = lg_tune_available(LG_TUNE_WORLD) ? LG_TUNE_WORLD : LG_TUNE_PSOLA;
    struct Line { int interval; const char *name; int classes[3]; int voice; float formant; float spreadMs; };
    // Interval classes allowed in semitones (diatonic: a third is 3 or 4, a fifth 7 (6 or 8 over
    // diminished or augmented degrees), a sixth 8 or 9, an octave 12).
    const Line lines[] = {{LG_CORPUS_THIRD_ABOVE, "third above", {3, 4, -1}, 0, 1.0f, 15},  {LG_CORPUS_THIRD_BELOW, "third below", {3, 4, -1}, 1, -1.0f, 15},
                          {LG_CORPUS_FIFTH_BELOW, "fifth below", {7, 6, 8}, 1, -1.5f, 20},  {LG_CORPUS_FIFTH_ABOVE, "fifth above", {7, 6, 8}, 0, 1.5f, 20},
                          {LG_CORPUS_SIXTH_ABOVE, "sixth above", {8, 9, -1}, 0, 2.0f, 10},  {LG_CORPUS_OCTAVE_BELOW, "octave below", {12, -1, -1}, 1, -2.0f, 0},
                          {LG_CORPUS_OCTAVE_ABOVE, "octave above", {12, -1, -1}, 0, 2.0f, 0}};
    int notes = 0, within = 0, classRight = 0;
    double worstCents = 0;
    std::vector<double> allErrors;
    for (const Line &line : lines) {
        int lineNotes = 0, lineWithin = 0, lineClass = 0;
        std::vector<double> lineErrors;
        for (uint32_t seed = 1; seed <= 3; ++seed) {
            LGCorpusSpec spec{};
            spec.kind = LG_CORPUS_SUNG; spec.seed = 500 + seed * 7 + uint32_t(line.interval); spec.sampleRate = int(kRate); spec.seconds = 14; spec.voice = line.voice;
            std::vector<float> lead(size_t(lg_corpus_length(&spec)));
            std::vector<LGCorpusEvent> leadNotes(256), harmony(256);
            int leadCount = 0;
            lg_corpus_render(&spec, lead.data(), int(lead.size()), leadNotes.data(), int(leadNotes.size()), &leadCount, nullptr, 0);
            leadNotes.resize(size_t(std::min(leadCount, 256)));
            int harmonyCount = lg_corpus_harmony(&spec, line.interval, harmony.data(), int(harmony.size()));
            harmony.resize(size_t(harmonyCount));
            CHECK(harmonyCount == int(leadNotes.size()), "%s: one harmony note per lead note (%d, %zu)", line.name, harmonyCount, leadNotes.size());
            const Frames f = analyze(lead);
            // The target curve: harmony pitch + 0.7 x (sung - note centre), per f0 frame of the lead.
            std::vector<float> target(f.hz.size(), 0.0f), formant(f.hz.size(), line.formant);
            for (size_t i = 0; i < harmony.size(); ++i) {
                const LGCorpusEvent &h = harmony[i], &l = leadNotes[i];
                for (int k = int(std::ceil(h.onset / 0.01)); k <= int(std::floor(h.offset / 0.01)) && k < int(f.hz.size()); ++k) {
                    if (f.hz[size_t(k)] <= 0) continue;
                    double deviation = midiOf(f.hz[size_t(k)]) - l.pitch;
                    target[size_t(k)] = float(hzOf(h.pitch + 0.7 * deviation));
                }
            }
            // Timing spread: each note's onset moves by a seeded delta within ±spreadMs through the
            // time map (anchored halfway between notes).
            std::vector<LGTimePoint> map;
            std::vector<double> shift(harmony.size(), 0.0);
            uint32_t rng = seed * 2654435761u + uint32_t(line.interval);
            for (size_t i = 1; line.spreadMs > 0 && i + 1 < harmony.size(); ++i) {
                rng = rng * 1664525u + 1013904223u;
                double delta = (double(rng >> 8) / 16777216.0 * 2 - 1) * line.spreadMs * 1e-3;
                double gapStart = harmony[i - 1].offset, onset = harmony[i].onset;
                if (onset - gapStart < 0.0 && harmony[i].offset - onset < 0.3) continue;
                double before = 0.5 * (harmony[i - 1].onset + harmony[i - 1].offset), after = 0.5 * (harmony[i].onset + harmony[i].offset);
                if (!map.empty() && before <= map.back().sourceSeconds + 0.05) continue;
                map.push_back({float(before), float(before)});
                map.push_back({float(onset), float(onset + delta)});
                map.push_back({float(after), float(after)});
                shift[i] = delta;
            }
            LGTuneRender *r = lg_tune_create(kRate, 1, engine, 20);
            std::vector<float> out(lead.size() + size_t(kRate));
            int n = lg_tune_render(r, lead.data(), int(lead.size()), f.hz.data(), f.voiced.data(), int(f.hz.size()), target.data(), formant.data(),
                                   map.empty() ? nullptr : map.data(), int(map.size()), out.data(), int(out.size()));
            lg_tune_destroy(r);
            CHECK(n == int(lead.size()), "%s: the render keeps the length (%d)", line.name, n);
            out.resize(size_t(std::max(0, n)));
            const Frames g = analyze(out);
            for (size_t i = 0; i < harmony.size(); ++i) {
                const LGCorpusEvent &h = harmony[i], &l = leadNotes[i];
                if (h.offset - h.onset < 0.2) continue;
                // The note's core in the render: the onset moved by its spread; the end is anchored.
                double got = coreMedian(g, h.onset + std::max(0.0, shift[i]), h.offset);
                double leadSung = coreMedian(f, l.onset, l.offset);
                if (std::isnan(got) || std::isnan(leadSung)) continue;
                double expected = h.pitch + 0.7 * (leadSung - l.pitch);
                double cents = (got - expected) * 100.0;
                int interval = int(std::lround(std::fabs(got - leadSung)));
                bool rightClass = interval == line.classes[0] || interval == line.classes[1] || interval == line.classes[2];
                ++lineNotes;
                lineWithin += std::fabs(cents) <= 10.0;
                lineClass += rightClass;
                lineErrors.push_back(std::fabs(cents));
                worstCents = std::max(worstCents, std::fabs(cents));
            }
        }
        notes += lineNotes; within += lineWithin; classRight += lineClass;
        allErrors.insert(allErrors.end(), lineErrors.begin(), lineErrors.end());
        std::printf("harmony_render: %-12s %3d notes: %5.1f%% within 10 cents (median %.2f, worst %.2f), interval class %5.1f%% (formant %+.1f st, spread ±%.0f ms)\n",
                    line.name, lineNotes, lineNotes ? 100.0 * lineWithin / lineNotes : 0.0, median(lineErrors), lineErrors.empty() ? 0.0 : *std::max_element(lineErrors.begin(), lineErrors.end()),
                    lineNotes ? 100.0 * lineClass / lineNotes : 0.0, line.formant, line.spreadMs);
        CHECK(lineNotes >= 10, "%s: %d notes measured", line.name, lineNotes);
    }
    const double withinShare = notes ? double(within) / notes : 0, classShare = notes ? double(classRight) / notes : 0;
    CHECK(within == notes, "every harmony note within ±10 cents of its target: %d of %d (worst %.2f cents)", within, notes, worstCents);
    CHECK(classShare >= 0.95, "interval class right for %.1f%% of the notes (≥ 95 %%)", 100 * classShare);
    std::printf("harmony_render: GATE %d notes, %.1f%% within ±10 cents (median %.2f, worst %.2f), interval class %.1f%%; engine %s\n", notes, 100 * withinShare,
                median(allErrors), worstCents, 100 * classShare, engine == LG_TUNE_WORLD ? "WORLD" : "PSOLA");
    if (failures) {
        std::printf("harmony_render: %d failure(s)\n", failures);
        return 1;
    }
    std::printf("harmony_render: ok\n");
    return 0;
}
