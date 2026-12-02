// 59 · Synthetic voice corpus and mir_eval-style metrics (GrillaVoiceCorpus.h), group E.
// Test-only: deterministic per spec (xorshift PRNG, no time, no threads). Allocation is fine here.
#include "GrillaVoiceCorpus.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;

struct Rng {
    uint32_t s;
    explicit Rng(uint32_t seed) : s(seed * 2654435761u ^ 0x9E3779B9u) {
        if (!s) s = 1;
        for (int i = 0; i < 8; ++i) next();
    }
    uint32_t next() { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s; }
    double uniform() { return double(next() >> 8) * (1.0 / 16777216.0); }
    double range(double a, double b) { return a + (b - a) * uniform(); }
    int below(int n) { return std::min(n - 1, int(uniform() * n)); }
    bool chance(double p) { return uniform() < p; }
    double gauss() {
        double u1 = uniform() + 1e-12, u2 = uniform();
        return std::sqrt(-2.0 * std::log(u1)) * std::cos(2.0 * kPi * u2);
    }
};

struct Biquad {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
    double run(double x) {
        double y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
    static Biquad make(int type, double f, double q, double sr) {  // 0 low, 1 high, 2 band
        Biquad b;
        double w = 2 * kPi * std::min(f, 0.45 * sr) / sr, c = std::cos(w), s = std::sin(w), alpha = s / (2 * q);
        double a0 = 1 + alpha;
        if (type == 0) { b.b0 = (1 - c) / 2; b.b1 = 1 - c; b.b2 = (1 - c) / 2; }
        else if (type == 1) { b.b0 = (1 + c) / 2; b.b1 = -(1 + c); b.b2 = (1 + c) / 2; }
        else { b.b0 = alpha; b.b1 = 0; b.b2 = -alpha; }
        b.a1 = -2 * c; b.a2 = 1 - alpha;
        b.b0 /= a0; b.b1 /= a0; b.b2 /= a0; b.a1 /= a0; b.a2 /= a0;
        return b;
    }
};


struct Note {
    double on = 0, off = 0;        // truth
    double vs = 0, ve = 0;         // voiced region
    double pitch = 60, amp = 1;
    int art = LG_CORPUS_ART_T;
    int vowel = 0;
    double vibRate = 0, vibCents = 0, vibDelay = 0;
    double scoop = 0, scoopTime = 0.06;
    double trans = 0.035;          // legato/slide transition length centred on `on`
    double murmur = 0;
};
struct Hit { double on, dur, amp; int cls; double p0, p1, p2; };
struct Chord { double on, off; int root, minor; std::vector<int> pitches; int strikes; bool guitar; };
struct Plan {
    double seconds = 0;
    std::vector<Note> notes;
    std::vector<Hit> hits;
    std::vector<Chord> chords;
    std::vector<LGCorpusEvent> events;
};

bool valid(const LGCorpusSpec *s) {
    return s && s->kind >= 0 && s->kind < LG_CORPUS_KIND_COUNT && s->sampleRate >= 8000 && s->sampleRate <= 96000 &&
           std::isfinite(s->seconds) && s->seconds >= 2 && s->seconds <= 300 && std::isfinite(s->snrDB) && std::isfinite(s->levelDB) &&
           s->levelDB >= -40 && s->levelDB <= 0;
}

const int kMajor[7] = {0, 2, 4, 5, 7, 9, 11}, kMinor[7] = {0, 2, 3, 5, 7, 8, 10};

void planMelody(const LGCorpusSpec &spec, Rng &rng, Plan &plan) {
    const int kind = spec.kind;
    double bpm = rng.range(76, 112), beat = 60.0 / bpm;
    int lo = spec.voice ? 57 : 45, hi = spec.voice ? 76 : 62;
    if (kind == LG_CORPUS_WHISTLE) { lo = 80; hi = 98; }
    if (kind == LG_CORPUS_HUM) { lo -= 2; hi -= 4; }
    int key = rng.below(12);
    const int *scale = rng.chance(0.5) ? kMajor : kMinor;
    auto inScale = [&](int p) { int d = ((p - key) % 12 + 12) % 12; for (int i = 0; i < 7; ++i) if (scale[i] == d) return true; return false; };
    auto step = [&](int from, int minStep) {
        for (int attempt = 0; attempt < 64; ++attempt) {
            int d = rng.below(9) - 4;
            if (std::abs(d) < minStep) continue;
            int p = from + d;
            if (p < lo || p > hi || !inScale(p)) continue;
            return p;
        }
        int p = from + (from + minStep <= hi ? std::max(1, minStep) : -std::max(1, minStep));
        return std::max(lo, std::min(hi, p));
    };
    int pitch = lo + rng.below(std::max(1, hi - lo - 2)) + 1;
    while (!inScale(pitch)) ++pitch;
    double t = 0.35 + rng.range(0, 0.2), end = spec.seconds - 0.45;
    double prevEnd = t;
    int groupLeft = 0;
    bool first = true;
    for (;;) {
        Note n;
        int art;
        double r = rng.uniform();
        if (first) {
            const int starts[4] = {LG_CORPUS_ART_T, LG_CORPUS_ART_S, LG_CORPUS_ART_M, LG_CORPUS_ART_BREATH};
            art = kind == LG_CORPUS_HUM ? LG_CORPUS_ART_M : (kind == LG_CORPUS_WHISTLE ? LG_CORPUS_ART_BREATH : starts[rng.below(4)]);
        } else if (kind == LG_CORPUS_REPEATED && groupLeft > 0) {
            art = r < 0.4 ? LG_CORPUS_ART_T : (r < 0.75 ? LG_CORPUS_ART_DIP : LG_CORPUS_ART_BREATH);
        } else if (kind == LG_CORPUS_SLIDES) {
            art = r < 0.6 ? LG_CORPUS_ART_SLIDE : (r < 0.75 ? LG_CORPUS_ART_LEGATO : (r < 0.85 ? LG_CORPUS_ART_T : (r < 0.93 ? LG_CORPUS_ART_M : LG_CORPUS_ART_BREATH)));
        } else if (kind == LG_CORPUS_HUM) {
            art = r < 0.4 ? LG_CORPUS_ART_LEGATO : (r < 0.7 ? LG_CORPUS_ART_DIP : (r < 0.9 ? LG_CORPUS_ART_M : LG_CORPUS_ART_BREATH));
        } else if (kind == LG_CORPUS_WHISTLE) {
            art = r < 0.4 ? LG_CORPUS_ART_BREATH : (r < 0.7 ? LG_CORPUS_ART_DIP : LG_CORPUS_ART_LEGATO);
        } else if (kind == LG_CORPUS_VIBRATO) {
            art = r < 0.2 ? LG_CORPUS_ART_LEGATO : (r < 0.4 ? LG_CORPUS_ART_T : (r < 0.6 ? LG_CORPUS_ART_M : (r < 0.75 ? LG_CORPUS_ART_S : (r < 0.9 ? LG_CORPUS_ART_BREATH : LG_CORPUS_ART_DIP))));
        } else {  // SUNG and the first note of REPEATED groups
            art = r < 0.3 ? LG_CORPUS_ART_LEGATO : (r < 0.45 ? LG_CORPUS_ART_T : (r < 0.6 ? LG_CORPUS_ART_M : (r < 0.7 ? LG_CORPUS_ART_S : (r < 0.85 ? LG_CORPUS_ART_BREATH : LG_CORPUS_ART_DIP))));
            if (kind == LG_CORPUS_REPEATED && (art == LG_CORPUS_ART_LEGATO || art == LG_CORPUS_ART_DIP)) art = LG_CORPUS_ART_T;
        }
        // Pitch.
        bool repeat = kind == LG_CORPUS_REPEATED && groupLeft > 0;
        int next = pitch;
        if (!first && !repeat) {
            int minStep = (art == LG_CORPUS_ART_LEGATO || art == LG_CORPUS_ART_SLIDE) ? (kind == LG_CORPUS_VIBRATO ? 2 : 1) : 0;
            if (kind == LG_CORPUS_SLIDES && art == LG_CORPUS_ART_SLIDE) minStep = 2;
            if (art == LG_CORPUS_ART_DIP && rng.chance(0.5)) next = pitch;
            else next = step(pitch, std::max(minStep, kind == LG_CORPUS_REPEATED ? 1 : 0));
        }
        // Gap before the note.
        double gap = 0;
        switch (art) {
            case LG_CORPUS_ART_T: gap = rng.range(0.07, 0.12); break;
            case LG_CORPUS_ART_S: gap = rng.range(0.11, 0.16); break;
            case LG_CORPUS_ART_M: gap = rng.range(0.06, 0.14); break;
            case LG_CORPUS_ART_BREATH: gap = repeat ? rng.range(0.12, 0.2) : rng.range(0.25, 0.5); break;
            default: gap = 0;
        }
        if (first) gap = 0;
        double on = prevEnd + gap;
        double beats;
        if (kind == LG_CORPUS_VIBRATO) { const double b[4] = {1, 1.5, 2, 3}; beats = b[rng.below(4)]; }
        else if (kind == LG_CORPUS_REPEATED) { const double b[3] = {0.5, 0.75, 1}; beats = b[rng.below(3)]; }
        else { const double b[6] = {0.5, 1, 1, 1.5, 2, 0.75}; beats = b[rng.below(6)]; }
        double dur = std::max(0.22, beats * beat - (art == LG_CORPUS_ART_LEGATO || art == LG_CORPUS_ART_SLIDE || art == LG_CORPUS_ART_DIP ? 0 : gap * 0.5));
        if (on + dur > end) break;
        n.on = on;
        n.off = on + dur;
        n.vs = on;
        n.ve = on + dur;
        n.pitch = next + (kind == LG_CORPUS_WHISTLE ? rng.range(-0.15, 0.15) : 0.0);  // whistlers drift off A440
        n.amp = rng.range(0.55, 1.0);
        n.art = art;
        n.vowel = rng.below(5);
        if (art == LG_CORPUS_ART_LEGATO) n.trans = kind == LG_CORPUS_WHISTLE ? rng.range(0.03, 0.05) : rng.range(0.03, 0.05);
        if (art == LG_CORPUS_ART_SLIDE) n.trans = rng.range(0.1, 0.3);
        if (art == LG_CORPUS_ART_M) n.murmur = rng.range(0.05, 0.08);
        bool articulated = art == LG_CORPUS_ART_T || art == LG_CORPUS_ART_S || art == LG_CORPUS_ART_M || art == LG_CORPUS_ART_BREATH;
        if (articulated && kind != LG_CORPUS_WHISTLE) {
            if (kind == LG_CORPUS_SLIDES && rng.chance(0.6)) { n.scoop = rng.range(50, 150); n.scoopTime = rng.range(0.06, 0.1); }
            else if (rng.chance(0.3)) { n.scoop = rng.range(20, 60); n.scoopTime = rng.range(0.04, 0.07); }
        }
        double vibChance = kind == LG_CORPUS_VIBRATO ? 1.0 : (kind == LG_CORPUS_WHISTLE ? 0.3 : 0.35);
        if (dur >= 0.4 && rng.chance(vibChance)) {
            n.vibRate = rng.range(5.0, 6.5);
            n.vibCents = kind == LG_CORPUS_VIBRATO ? rng.range(20, 100) : rng.range(10, 30);
            n.vibDelay = rng.range(0.15, 0.3);
        }
        // Legato kinds continue the previous voicing: the previous note ends where this one starts.
        if (!plan.notes.empty() && (art == LG_CORPUS_ART_LEGATO || art == LG_CORPUS_ART_SLIDE || art == LG_CORPUS_ART_DIP)) {
            Note &prev = plan.notes.back();
            prev.off = on;
            prev.ve = on;
            n.vs = on;
        }
        plan.notes.push_back(n);
        prevEnd = n.ve;
        pitch = next;
        first = false;
        if (kind == LG_CORPUS_REPEATED) {
            if (groupLeft > 0) --groupLeft;
            else groupLeft = 1 + rng.below(3);
        }
    }
    plan.seconds = spec.seconds;
    for (const Note &n : plan.notes) {
        LGCorpusEvent e{};
        e.onset = float(n.on);
        e.offset = float(n.off);
        e.pitch = float(n.pitch);
        e.velocity = float(n.amp);
        e.vibratoRate = float(n.vibRate);
        e.vibratoCents = float(n.vibCents);
        e.type = LG_CORPUS_EVENT_NOTE;
        e.label = n.art;
        plan.events.push_back(e);
    }
}

void planBeatbox(const LGCorpusSpec &spec, Rng &rng, Plan &plan) {
    double bpm = rng.range(80, 110), sixteenth = 15.0 / bpm;
    double t = 0.3, end = spec.seconds - 0.5;
    int slot = 0;
    double lastOn = -1;
    while (t < end) {
        int pos = slot % 16;
        double p = (pos % 4 == 0) ? 0.85 : (pos % 2 == 0 ? 0.6 : 0.35);
        if (rng.chance(p) && t - lastOn > 0.12) {
            int cls;
            if (pos == 0 || pos == 8) cls = rng.chance(0.8) ? 0 : 2;
            else if (pos == 4 || pos == 12) cls = rng.chance(0.8) ? 1 : 0;
            else {
                double r = rng.uniform();
                cls = r < 0.5 ? 2 : (r < 0.7 ? 3 : (r < 0.85 ? 0 : 1));
            }
            Hit h;
            h.on = t + rng.range(-0.008, 0.008);
            h.cls = cls;
            h.amp = rng.range(0.5, 1.0);
            h.p0 = rng.uniform(); h.p1 = rng.uniform(); h.p2 = rng.uniform();
            h.dur = cls == 0 ? 0.25 : (cls == 1 ? 0.2 : (cls == 2 ? 0.03 + 0.03 * h.p0 : 0.25));
            plan.hits.push_back(h);
            lastOn = h.on;
            // Open hats ring for 250 ms: keep the next slot free.
            if (cls == 3) { t += sixteenth; ++slot; }
        }
        t += sixteenth;
        ++slot;
    }
    plan.seconds = spec.seconds;
    for (const Hit &h : plan.hits) {
        LGCorpusEvent e{};
        e.onset = float(h.on);
        e.offset = float(h.on + h.dur);
        e.velocity = float(h.amp);
        e.type = LG_CORPUS_EVENT_HIT;
        e.label = h.cls;
        plan.events.push_back(e);
    }
}

void planPoly(const LGCorpusSpec &spec, Rng &rng, Plan &plan) {
    int key = rng.below(12);
    bool minorKey = rng.chance(0.4);
    // Diatonic triads: degree → (offset, minor).
    const int majDeg[6][2] = {{0, 0}, {2, 1}, {4, 1}, {5, 0}, {7, 0}, {9, 1}};
    const int minDeg[6][2] = {{0, 1}, {3, 0}, {5, 1}, {7, 1}, {8, 0}, {10, 0}};
    bool guitar = (spec.seed & 1) != 0;
    double t = 0.3, end = spec.seconds - 0.4;
    while (t < end) {
        double len = rng.range(1.2, 2.2);
        if (t + len > end) break;
        int d = rng.below(6);
        int root = (key + (minorKey ? minDeg[d][0] : majDeg[d][0])) % 12;
        int minor = minorKey ? minDeg[d][1] : majDeg[d][1];
        Chord c;
        c.on = t; c.off = t + len; c.root = root; c.minor = minor; c.guitar = guitar;
        c.strikes = rng.chance(0.3) ? 2 : 1;
        int bass = 40 + ((root - 4 + 12) % 12);  // E2 … D#3
        c.pitches.push_back(bass);
        int third = minor ? 3 : 4;
        int inversion = rng.below(3);
        int base = 55 + ((root - 7 + 12) % 12);  // G3 … F#4
        int tones[3] = {base, base + third, base + 7};
        for (int i = 0; i < inversion; ++i) { tones[i] += 12; }
        for (int i = 0; i < 3; ++i) c.pitches.push_back(tones[i]);
        std::sort(c.pitches.begin(), c.pitches.end());
        plan.chords.push_back(c);
        t += len;
    }
    plan.seconds = spec.seconds;
    for (const Chord &c : plan.chords) {
        for (int s = 0; s < c.strikes; ++s) {
            double on = c.on + s * (c.off - c.on) / c.strikes;
            double off = c.on + (s + 1) * (c.off - c.on) / c.strikes;
            for (size_t i = 0; i < c.pitches.size(); ++i) {
                LGCorpusEvent e{};
                e.onset = float(on + (c.guitar ? 0.015 * double(i) : 0.0));
                e.offset = float(off);
                e.pitch = float(c.pitches[i]);
                e.velocity = 0.8f;
                e.type = LG_CORPUS_EVENT_NOTE;
                plan.events.push_back(e);
            }
        }
        LGCorpusEvent e{};
        e.onset = float(c.on);
        e.offset = float(c.off);
        e.pitch = float(c.root);
        e.velocity = 0.8f;
        e.type = LG_CORPUS_EVENT_CHORD;
        e.label = c.minor;
        plan.events.push_back(e);
    }
    std::stable_sort(plan.events.begin(), plan.events.end(), [](const LGCorpusEvent &a, const LGCorpusEvent &b) { return a.onset < b.onset; });
}

void makePlan(const LGCorpusSpec &spec, Plan &plan) {
    Rng rng(spec.seed * 31u + uint32_t(spec.kind) * 7919u + uint32_t(spec.voice) * 104729u);
    if (spec.kind == LG_CORPUS_BEATBOX) planBeatbox(spec, rng, plan);
    else if (spec.kind == LG_CORPUS_POLY) planPoly(spec, rng, plan);
    else planMelody(spec, rng, plan);
}

// Vowel formants (Hz) and gains for a low voice; a high voice scales them by 1.15.
const double kFormants[6][4] = {{730, 1090, 2440, 3400}, {530, 1840, 2480, 3500}, {270, 2290, 3010, 3600},
                                {570, 840, 2410, 3300}, {300, 870, 2240, 3300}, {250, 1000, 2200, 3300}};  // a e i o u, nasal
const double kGains[6][4] = {{1, 0.7, 0.4, 0.2}, {1, 0.6, 0.45, 0.2}, {1, 0.5, 0.4, 0.2}, {1, 0.8, 0.3, 0.15}, {1, 0.5, 0.2, 0.1}, {1, 0.08, 0.04, 0.02}};
const double kBand[4] = {90, 110, 150, 200};

double smoothstep(double x) { x = std::max(0.0, std::min(1.0, x)); return x * x * (3 - 2 * x); }

// Control-rate (1 ms) description of a melody take.
struct Control { double midi = 0, amp = 0, nasal = 0, form[4] = {0, 0, 0, 0}, gain[4] = {0, 0, 0, 0}; bool voiced = false; };

void melodyControl(const LGCorpusSpec &spec, const Plan &plan, Rng &rng, std::vector<Control> &ctl, std::vector<float> &truthF0) {
    const size_t n = ctl.size();
    const double scale = spec.voice ? 1.15 : 1.0;
    double jitter = 0, shimmer = 0;
    size_t idx = 0;
    const auto &notes = plan.notes;
    for (size_t c = 0; c < n; ++c) {
        double t = double(c) / 1000.0;
        jitter = 0.97 * jitter + 0.6 * rng.gauss();
        shimmer = 0.98 * shimmer + 0.01 * rng.gauss();
        while (idx + 1 < notes.size() && t >= notes[idx].ve && t >= notes[idx + 1].vs - 1e-9) ++idx;
        Control &k = ctl[c];
        if (notes.empty()) continue;
        const Note &note = notes[idx];
        if (t < note.vs || t >= note.ve) { k.voiced = false; continue; }
        k.voiced = true;
        double midi = note.pitch;
        const Note *prev = idx > 0 ? &notes[idx - 1] : nullptr;
        bool joined = prev && (note.art == LG_CORPUS_ART_LEGATO || note.art == LG_CORPUS_ART_SLIDE);
        const Note *next = idx + 1 < notes.size() ? &notes[idx + 1] : nullptr;
        bool nextJoined = next && (next->art == LG_CORPUS_ART_LEGATO || next->art == LG_CORPUS_ART_SLIDE);
        // Transition into this note (centred on its onset) and out of it (centred on the next).
        if (joined && t < note.on + note.trans / 2) {
            double x = (t - (note.on - note.trans / 2)) / note.trans;
            double w = note.art == LG_CORPUS_ART_SLIDE ? std::max(0.0, std::min(1.0, x)) : smoothstep(x);
            midi = prev->pitch + (note.pitch - prev->pitch) * w;
        }
        if (nextJoined && t >= next->on - next->trans / 2) {
            double x = (t - (next->on - next->trans / 2)) / next->trans;
            double w = next->art == LG_CORPUS_ART_SLIDE ? std::max(0.0, std::min(1.0, x)) : smoothstep(x);
            midi = note.pitch + (next->pitch - note.pitch) * w;
        }
        if (note.scoop > 0) midi -= note.scoop / 100.0 * std::exp(-(t - note.on) / (note.scoopTime / 3.0));
        double vibrato = 0;
        if (note.vibCents > 0) {
            double tv = t - note.on - note.vibDelay;
            if (tv > 0) {
                double fade = std::min(1.0, tv / 0.15);
                double untilEnd = note.ve - t;
                fade *= std::min(1.0, untilEnd / 0.05);
                vibrato = note.vibCents / 100.0 * fade * std::sin(2 * kPi * note.vibRate * tv);
            }
        }
        double jit = spec.kind == LG_CORPUS_WHISTLE ? 0.3 * jitter : jitter;
        k.midi = midi + vibrato + jit * 0.012;  // ≈ 3 cents slow drift (std)
        // Amplitude: attack, release before silence, dips at a /d/ onset (of the next note).
        double amp = note.amp;
        double attack = (joined || note.art == LG_CORPUS_ART_DIP) ? 1.0 : smoothstep((t - note.vs) / 0.02);
        double release = (next && (next->art == LG_CORPUS_ART_LEGATO || next->art == LG_CORPUS_ART_SLIDE || next->art == LG_CORPUS_ART_DIP)) ? 1.0 : smoothstep((note.ve - t) / 0.04);
        if (joined && prev) amp = prev->amp + (note.amp - prev->amp) * smoothstep((t - (note.on - 0.03)) / 0.06);
        double dip = 1.0;
        if (next && next->art == LG_CORPUS_ART_DIP && t > next->on - 0.035) dip = 1.0 - 0.85 * smoothstep((t - (next->on - 0.035)) / 0.02);
        if (note.art == LG_CORPUS_ART_DIP && t < note.on + 0.025) dip = std::min(dip, 0.15 + 0.85 * smoothstep((t - note.on + 0.005) / 0.025));
        double murmurGain = 1.0, nasal = spec.kind == LG_CORPUS_HUM ? 1.0 : 0.0;
        if (note.murmur > 0 && spec.kind != LG_CORPUS_HUM) {
            double tm = t - note.on;
            if (tm < note.murmur) { murmurGain = 0.45; nasal = 1.0; }
            else if (tm < note.murmur + 0.03) { double x = (tm - note.murmur) / 0.03; murmurGain = 0.45 + 0.55 * x; nasal = 1.0 - x; }
        }
        k.amp = amp * attack * release * dip * murmurGain * (1.0 + shimmer);
        k.nasal = nasal;
        // Formants: crossfade from the previous vowel over 50 ms.
        int v = note.vowel, pv = prev ? prev->vowel : v;
        double w = smoothstep((t - note.on + 0.02) / 0.05);
        for (int i = 0; i < 4; ++i) {
            double f = kFormants[pv][i] + (kFormants[v][i] - kFormants[pv][i]) * w;
            double g = kGains[pv][i] + (kGains[v][i] - kGains[pv][i]) * w;
            f = f * (1 - nasal) + kFormants[5][i] * nasal;
            g = g * (1 - nasal) + kGains[5][i] * nasal;
            k.form[i] = f * scale;
            k.gain[i] = g;
        }
    }
    // Truth f0 at 10 ms frames: voiced and at ≥ 30 % of the note's level.
    for (size_t f = 0; f < truthF0.size(); ++f) {
        size_t c = f * 10;
        if (c >= n) { truthF0[f] = 0; continue; }
        const Control &k = ctl[c];
        double level = 0;
        for (const Note &note : notes) if (double(c) / 1000.0 >= note.vs && double(c) / 1000.0 < note.ve) level = note.amp;
        truthF0[f] = (k.voiced && k.amp >= 0.3 * level && level > 0) ? float(440.0 * std::pow(2.0, (k.midi - 69.0) / 12.0)) : 0.0f;
    }
}

void renderMelody(const LGCorpusSpec &spec, const Plan &plan, Rng &rng, std::vector<double> &out, std::vector<float> &truthF0) {
    const double sr = spec.sampleRate;
    const size_t len = out.size();
    std::vector<Control> ctl(len * 1000 / size_t(sr) + 2);
    melodyControl(spec, plan, rng, ctl, truthF0);
    const bool whistle = spec.kind == LG_CORPUS_WHISTLE;
    const double tilt = spec.kind == LG_CORPUS_HUM ? 1.6 : 1.0;
    double phase = 0, blockF0 = 0, blockMidi = 0;
    std::vector<double> ampK(96, 0.0), ampTarget(96, 0.0);
    int harmonics = 0;
    Biquad aspir = Biquad::make(2, 2500, 0.6, sr);
    Biquad breathBand = Biquad::make(2, 1800, 0.8, sr);
    Biquad hissHP = Biquad::make(1, 4500, 0.7, sr);
    Biquad burstHP = Biquad::make(1, 2000, 0.7, sr);
    Biquad whistleNoise = Biquad::make(2, 1500, 3.0, sr);
    Biquad aspir2 = Biquad::make(2, 2500, 0.6, sr);
    // Consonant and breath noise windows.
    struct Noise { double a, b, gain; int type; };  // 0 burst, 1 hiss, 2 breath, 3 aspiration after burst
    std::vector<Noise> noises;
    double prevEnd = 0;
    for (size_t i = 0; i < plan.notes.size(); ++i) {
        const Note &n = plan.notes[i];
        if (n.art == LG_CORPUS_ART_T && !whistle) {
            noises.push_back({n.on - 0.014, n.on - 0.006, 0.35 * n.amp, 0});
            noises.push_back({n.on - 0.008, n.on + 0.004, 0.08 * n.amp, 3});
        } else if (n.art == LG_CORPUS_ART_S && !whistle) {
            noises.push_back({n.on - 0.09, n.on - 0.006, 0.12 * n.amp, 1});
        }
        if ((n.art == LG_CORPUS_ART_BREATH || (whistle && n.art == LG_CORPUS_ART_T)) && n.on - prevEnd > 0.24) {
            double mid = 0.5 * (prevEnd + n.on);
            noises.push_back({mid - 0.09, mid + 0.06, 0.03 * n.amp, 2});
        }
        prevEnd = n.ve;
    }
    std::sort(noises.begin(), noises.end(), [](const Noise &l, const Noise &r) { return l.a < r.a; });
    size_t nz = 0;
    for (size_t s = 0; s < len; ++s) {
        double t = double(s) / sr;
        double cpos = t * 1000.0;
        size_t c = std::min(ctl.size() - 2, size_t(cpos));
        double fr = cpos - double(c);
        const Control &k0 = ctl[c], &k1 = ctl[c + 1];
        double v = 0;
        if (k0.voiced || k1.voiced) {
            double midi = k0.voiced && k1.voiced ? k0.midi + (k1.midi - k0.midi) * fr : (k0.voiced ? k0.midi : k1.midi);
            double amp = (k0.voiced ? k0.amp : 0) + ((k1.voiced ? k1.amp : 0) - (k0.voiced ? k0.amp : 0)) * fr;
            if ((s & 15) == 0 || blockF0 <= 0) {
                blockF0 = 440.0 * std::pow(2.0, (midi - 69.0) / 12.0);
                blockMidi = midi;
                double f0 = blockF0;
                harmonics = whistle ? 2 : std::min(90, int(std::min(0.45 * sr, 10000.0) / f0));
                double energy = 0;
                for (int h = 1; h <= harmonics; ++h) {
                    double a;
                    if (whistle) a = h == 1 ? 1.0 : 0.018;
                    else {
                        double fh = f0 * h, env = 0.03;
                        for (int i = 0; i < 4; ++i) {
                            double x = (fh - k0.form[i]) / (kBand[i] * 0.5);
                            env += k0.gain[i] / std::sqrt(1.0 + x * x);
                        }
                        a = env / std::pow(double(h), tilt);
                    }
                    ampTarget[size_t(h)] = a;
                    energy += a * a;
                }
                double norm = energy > 0 ? 1.0 / std::sqrt(energy) : 0;
                for (int h = 1; h < 96; ++h) {
                    double target = h <= harmonics ? ampTarget[size_t(h)] * norm : 0.0;
                    ampK[size_t(h)] += (target - ampK[size_t(h)]) * 0.6;
                }
            }
            // f0 between block updates follows the control contour without a pow per sample.
            double f0 = blockF0 * (1.0 + (midi - blockMidi) * 0.057762265);  // ln 2 / 12
            phase += f0 / sr;
            if (phase > 1e6) phase -= std::floor(phase);
            // Harmonics by the Chebyshev recurrence sin(hθ) = 2 cos θ · sin((h−1)θ) − sin((h−2)θ).
            double theta = 2 * kPi * (phase - std::floor(phase));
            double s1 = std::sin(theta), c2 = 2 * std::cos(theta), s0 = 0, sum = 0;
            for (int h = 1; h <= harmonics; ++h) {
                sum += ampK[size_t(h)] * s1;
                double next = c2 * s1 - s0;
                s0 = s1;
                s1 = next;
            }
            double noise = rng.gauss();
            double breath = whistle ? whistleNoise.run(noise) * 0.06 : aspir.run(noise) * 0.056;  // ≈ −25 dB
            v = amp * (sum * 0.9 + breath);
        } else {
            aspir.run(0);
            whistleNoise.run(0);
            blockF0 = 0;
        }
        // Consonants and breaths.
        while (nz < noises.size() && t > noises[nz].b) ++nz;
        for (size_t j = nz; j < noises.size() && noises[j].a <= t; ++j) {
            const Noise &z = noises[j];
            if (t < z.a || t >= z.b) continue;
            double x = (t - z.a) / (z.b - z.a);
            double win = std::sin(kPi * x);
            double g = rng.gauss();
            double y = z.type == 0 ? burstHP.run(g) : (z.type == 1 ? hissHP.run(g) : (z.type == 2 ? breathBand.run(g) : aspir2.run(g)));
            v += z.gain * win * y;
        }
        out[s] = v;
    }
}

void renderBeatbox(const LGCorpusSpec &spec, const Plan &plan, Rng &rng, std::vector<double> &out) {
    const double sr = spec.sampleRate;
    for (const Hit &h : plan.hits) {
        size_t start = size_t(std::max(0.0, h.on * sr));
        size_t count = size_t((h.cls == 3 ? 0.4 : 0.3) * sr);
        Biquad snareBand = Biquad::make(2, 2200 + 800 * h.p1, 0.7, sr);
        Biquad hatHP = Biquad::make(1, 6500 + 500 * h.p1, 0.7, sr);
        Biquad hatHP2 = Biquad::make(1, 6000, 0.7, sr);
        Biquad hatLP = Biquad::make(0, 10500, 0.7, sr);  // a sibilant "ts" rolls off above ≈ 10 kHz
        Biquad clickLP = Biquad::make(0, 1500, 0.7, sr);
        double phase = 0;
        for (size_t i = 0; i < count && start + i < out.size(); ++i) {
            double t = double(i) / sr, v = 0;
            double attack = std::min(1.0, t / 0.002);
            switch (h.cls) {
                case 0: {  // kick: lip click + sweep 150 → 50 Hz
                    double f = 50 + (100 + 30 * h.p0) * std::exp(-t / 0.025);
                    phase += f / sr;
                    double env = std::exp(-t / (0.07 + 0.04 * h.p1));
                    v = env * (std::sin(2 * kPi * phase) + 0.25 * std::sin(4 * kPi * phase));
                    if (t < 0.004) v += 0.5 * clickLP.run(rng.gauss()) * (1 - t / 0.004);
                    break;
                }
                case 1: {  // snare: band noise + 200 Hz tone
                    double env = std::exp(-t / (0.05 + 0.03 * h.p0));
                    phase += (180 + 40 * h.p2) / sr;
                    v = env * (0.9 * snareBand.run(rng.gauss()) * 1.6) + std::exp(-t / 0.03) * 0.45 * std::sin(2 * kPi * phase);
                    break;
                }
                case 2: {  // closed hat
                    double env = std::exp(-t / (0.012 + 0.01 * h.p0));
                    v = env * hatLP.run(hatHP2.run(hatHP.run(rng.gauss()))) * 1.2;
                    break;
                }
                default: {  // open hat ≈ 250 ms
                    double env = t < 0.17 ? 1.0 - 0.3 * t / 0.17 : 0.7 * std::exp(-(t - 0.17) / 0.04);
                    v = env * hatLP.run(hatHP2.run(hatHP.run(rng.gauss()))) * 1.0;
                }
            }
            out[start + i] += h.amp * attack * v;
        }
    }
}

void renderPoly(const LGCorpusSpec &spec, const Plan &plan, Rng &rng, std::vector<double> &out) {
    const double sr = spec.sampleRate;
    for (const Chord &c : plan.chords) {
        for (int s = 0; s < c.strikes; ++s) {
            double on = c.on + s * (c.off - c.on) / c.strikes;
            double off = c.on + (s + 1) * (c.off - c.on) / c.strikes;
            for (size_t i = 0; i < c.pitches.size(); ++i) {
                double start = on + (c.guitar ? 0.015 * double(i) : 0.0);
                double f0 = 440.0 * std::pow(2.0, (c.pitches[i] - 69.0) / 12.0);
                double gain = (i == 0 ? 0.9 : 0.6) * rng.range(0.8, 1.0);
                size_t a = size_t(start * sr), b = std::min(out.size(), size_t((off + 0.06) * sr));
                const double B = c.guitar ? 0.00015 : 0.0004;
                int partials = std::min(16, int(0.45 * std::min(sr, 16000.0) / f0));
                for (int h = 1; h <= partials; ++h) {
                    double fh = f0 * h * std::sqrt(1 + B * h * h);
                    double amp = gain / std::pow(double(h), c.guitar ? 0.9 : 1.2);
                    double tau = (c.guitar ? 1.2 : 2.0) / (1.0 + 0.35 * h);
                    double ph = rng.uniform();
                    // Phasor rotation and a recursive decay instead of sin/exp per sample.
                    double w = 2 * kPi * fh / sr, cw = std::cos(w), sw = std::sin(w);
                    double re = std::cos(2 * kPi * ph), im = std::sin(2 * kPi * ph);
                    double decay = std::exp(-1.0 / (tau * sr)), env = 1.0;
                    size_t offSample = size_t(off * sr), attack = size_t(0.004 * sr) + 1, release = size_t(0.06 * sr) + 1;
                    for (size_t n = a; n < b; ++n) {
                        size_t i = n - a;
                        double gainNow = env * (i < attack ? double(i) / double(attack) : 1.0);
                        if (n > offSample) gainNow *= std::max(0.0, 1.0 - double(n - offSample) / double(release));
                        out[n] += amp * gainNow * im;
                        double r2 = re * cw - im * sw;
                        im = re * sw + im * cw;
                        re = r2;
                        env *= decay;
                    }
                }
            }
        }
    }
}

void applyConditions(const LGCorpusSpec &spec, const Plan &plan, Rng &rng, std::vector<double> &x) {
    const double sr = spec.sampleRate;
    const size_t n = x.size();
    if (spec.reverb) {
        const double delays[4] = {0.0297, 0.0371, 0.0411, 0.0437};
        std::vector<double> wet(n, 0.0);
        for (double d : delays) {
            size_t D = size_t(d * sr);
            double g = std::pow(10.0, -3.0 * d / 0.4);
            std::vector<double> buf(D, 0.0);
            size_t p = 0;
            double lp = 0;
            for (size_t i = 0; i < n; ++i) {
                double y = buf[p];
                lp = 0.7 * y + 0.3 * lp;
                buf[p] = x[i] + g * lp;
                p = (p + 1) % D;
                wet[i] += 0.25 * y;
            }
        }
        const double ap[2] = {0.005, 0.0017};
        for (double d : ap) {
            size_t D = size_t(d * sr);
            std::vector<double> buf(D, 0.0);
            size_t p = 0;
            for (size_t i = 0; i < n; ++i) {
                double b = buf[p], in = wet[i];
                double y = -0.7 * in + b;
                buf[p] = in + 0.7 * y;
                p = (p + 1) % D;
                wet[i] = y;
            }
        }
        double g = std::pow(10.0, -10.0 / 20.0);
        for (size_t i = 0; i < n; ++i) x[i] += g * wet[i];
    }
    // Active power (inside the truth events) for bleed and noise levels.
    double power = 0;
    size_t active = 0;
    for (const LGCorpusEvent &e : plan.events) {
        if (e.type == LG_CORPUS_EVENT_CHORD) continue;
        size_t a = size_t(std::max(0.0f, e.onset) * sr), b = std::min(n, size_t(e.offset * sr));
        for (size_t i = a; i < b; ++i) { power += x[i] * x[i]; ++active; }
    }
    power = active ? power / double(active) : 1e-6;
    if (spec.bleed) {
        std::vector<double> beat(n, 0.0);
        double eighth = 60.0 / 110.0 / 2.0;
        int k = 0;
        for (double t = 0.1; t < double(n) / sr - 0.2; t += eighth, ++k) {
            size_t s0 = size_t(t * sr);
            double phase = 0;
            Biquad hp = Biquad::make(1, 7000, 0.7, sr);
            for (size_t i = 0; i < size_t(0.25 * sr) && s0 + i < n; ++i) {
                double tt = double(i) / sr;
                if (k % 4 == 0) {
                    phase += (50 + 90 * std::exp(-tt / 0.03)) / sr;
                    beat[s0 + i] += std::exp(-tt / 0.1) * std::sin(2 * kPi * phase);
                }
                beat[s0 + i] += 0.4 * std::exp(-tt / 0.02) * hp.run(rng.gauss());
            }
        }
        double bp = 0;
        for (double v : beat) bp += v * v;
        bp /= double(n);
        double g = bp > 0 ? std::sqrt(power / bp) * std::pow(10.0, -20.0 / 20.0) : 0;
        for (size_t i = 0; i < n; ++i) x[i] += g * beat[i];
    }
    if (spec.highPass) {
        Biquad hp = Biquad::make(1, 100, 0.7071, sr);
        for (size_t i = 0; i < n; ++i) x[i] = hp.run(x[i]);
    }
    if (spec.snrDB != 0) {
        double b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0;
        std::vector<double> pink(n);
        double pp = 0;
        for (size_t i = 0; i < n; ++i) {
            double w = rng.gauss();
            b0 = 0.99886 * b0 + w * 0.0555179; b1 = 0.99332 * b1 + w * 0.0750759; b2 = 0.96900 * b2 + w * 0.1538520;
            b3 = 0.86650 * b3 + w * 0.3104856; b4 = 0.55000 * b4 + w * 0.5329522; b5 = -0.7616 * b5 - w * 0.0168980;
            pink[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362;
            b6 = w * 0.115926;
            pp += pink[i] * pink[i];
        }
        pp /= double(n);
        double g = std::sqrt(power / std::pow(10.0, spec.snrDB / 10.0) / std::max(1e-12, pp));
        for (size_t i = 0; i < n; ++i) x[i] += g * pink[i];
    }
    double peak = 0;
    for (double v : x) peak = std::max(peak, std::fabs(v));
    double level = spec.levelDB == 0 ? -6.0 : spec.levelDB;
    double g = peak > 0 ? std::pow(10.0, level / 20.0) / peak : 0;
    for (double &v : x) v *= g;
}

}  // namespace

int lg_corpus_version(void) { return 1; }

int lg_corpus_length(const LGCorpusSpec *spec) {
    if (!valid(spec)) return 0;
    return int(std::ceil(double(spec->seconds) * spec->sampleRate));
}

int lg_corpus_f0_frames(const LGCorpusSpec *spec) {
    if (!valid(spec)) return 0;
    return int(std::ceil(double(spec->seconds) / 0.01 - 1e-9));
}

int lg_corpus_render(const LGCorpusSpec *spec, float *audio, int capacity, LGCorpusEvent *events, int eventCapacity,
                     int *eventCount, float *f0, int f0Capacity) {
    if (!valid(spec)) {
        if (eventCount) *eventCount = 0;
        return 0;
    }
    Plan plan;
    makePlan(*spec, plan);
    if (eventCount) *eventCount = int(plan.events.size());
    if (events) for (int i = 0; i < std::min<int>(eventCapacity, int(plan.events.size())); ++i) events[i] = plan.events[size_t(i)];
    int length = lg_corpus_length(spec);
    std::vector<double> x(size_t(length), 0.0);
    std::vector<float> truth(size_t(lg_corpus_f0_frames(spec)), 0.0f);
    Rng rng(spec->seed ^ 0xA5A5A5A5u);
    if (spec->kind == LG_CORPUS_BEATBOX) renderBeatbox(*spec, plan, rng, x);
    else if (spec->kind == LG_CORPUS_POLY) renderPoly(*spec, plan, rng, x);
    else renderMelody(*spec, plan, rng, x, truth);
    applyConditions(*spec, plan, rng, x);
    if (f0) for (int i = 0; i < std::min<int>(f0Capacity, int(truth.size())); ++i) f0[i] = truth[size_t(i)];
    if (!audio) return 0;
    int n = std::min(capacity, length);
    for (int i = 0; i < n; ++i) audio[i] = float(x[size_t(i)]);
    return n;
}

// --- Metrics -----------------------------------------------------------------------------------
namespace {

// Maximum bipartite matching (Kuhn). adjacency[i] lists reference indices for estimate i.
int maxMatching(const std::vector<std::vector<int>> &adjacency, int referenceCount, std::vector<int> &matchOfReference) {
    matchOfReference.assign(size_t(referenceCount), -1);
    std::vector<char> seen;
    int matched = 0;
    std::vector<int> stack;
    for (size_t i = 0; i < adjacency.size(); ++i) {
        seen.assign(size_t(referenceCount), 0);
        // Recursive augmenting path, written iteratively through a lambda with explicit recursion depth.
        struct Finder {
            const std::vector<std::vector<int>> &adj;
            std::vector<int> &match;
            std::vector<char> &seen;
            bool find(int u) {
                for (int v : adj[size_t(u)]) {
                    if (seen[size_t(v)]) continue;
                    seen[size_t(v)] = 1;
                    if (match[size_t(v)] < 0 || find(match[size_t(v)])) { match[size_t(v)] = u; return true; }
                }
                return false;
            }
        } finder{adjacency, matchOfReference, seen};
        if (finder.find(int(i))) ++matched;
    }
    return matched;
}

LGCorpusScore score(int references, int estimates, int matched, double errorSum) {
    LGCorpusScore s{};
    s.reference = references;
    s.estimate = estimates;
    s.matched = matched;
    s.precision = estimates ? float(matched) / float(estimates) : (references ? 0.0f : 1.0f);
    s.recall = references ? float(matched) / float(references) : (estimates ? 0.0f : 1.0f);
    s.f1 = (s.precision + s.recall) > 0 ? 2 * s.precision * s.recall / (s.precision + s.recall) : 0.0f;
    s.meanOnsetError = matched ? float(errorSum / matched) : 0.0f;
    return s;
}

}  // namespace

LGCorpusScore lg_corpus_note_score(const LGCorpusEvent *reference, int referenceCount, const LGCorpusEvent *estimate,
                                   int estimateCount, float onsetTolerance, float pitchCents, int withOffsets) {
    std::vector<const LGCorpusEvent *> ref, est;
    for (int i = 0; reference && i < referenceCount; ++i) if (reference[i].type == LG_CORPUS_EVENT_NOTE) ref.push_back(&reference[i]);
    for (int i = 0; estimate && i < estimateCount; ++i) if (estimate[i].type == LG_CORPUS_EVENT_NOTE) est.push_back(&estimate[i]);
    std::vector<std::vector<int>> adj(est.size());
    for (size_t i = 0; i < est.size(); ++i) {
        for (size_t j = 0; j < ref.size(); ++j) {
            if (std::fabs(est[i]->onset - ref[j]->onset) > onsetTolerance + 1e-6f) continue;
            if (std::fabs(est[i]->pitch - ref[j]->pitch) * 100.0f > pitchCents + 1e-4f) continue;
            if (withOffsets) {
                float tol = std::max(0.05f, 0.2f * (ref[j]->offset - ref[j]->onset));
                if (std::fabs(est[i]->offset - ref[j]->offset) > tol + 1e-6f) continue;
            }
            adj[i].push_back(int(j));
        }
    }
    std::vector<int> match;
    int matched = maxMatching(adj, int(ref.size()), match);
    double err = 0;
    for (size_t j = 0; j < ref.size(); ++j) if (match[j] >= 0) err += std::fabs(est[size_t(match[j])]->onset - ref[j]->onset);
    return score(int(ref.size()), int(est.size()), matched, err);
}

LGCorpusScore lg_corpus_onset_score(const float *reference, int referenceCount, const float *estimate, int estimateCount, float tolerance) {
    std::vector<std::vector<int>> adj(size_t(std::max(0, estimateCount)));
    for (int i = 0; estimate && i < estimateCount; ++i)
        for (int j = 0; reference && j < referenceCount; ++j)
            if (std::fabs(estimate[i] - reference[j]) <= tolerance + 1e-6f) adj[size_t(i)].push_back(j);
    std::vector<int> match;
    int matched = maxMatching(adj, std::max(0, referenceCount), match);
    double err = 0;
    for (int j = 0; j < referenceCount; ++j) if (match[size_t(j)] >= 0) err += std::fabs(estimate[match[size_t(j)]] - reference[j]);
    return score(std::max(0, referenceCount), std::max(0, estimateCount), matched, err);
}

LGCorpusPitchScore lg_corpus_pitch_score(const float *referenceF0, const float *estimateF0, int frames, float toleranceCents) {
    LGCorpusPitchScore s{};
    int voiced = 0, unvoiced = 0, correct = 0, chroma = 0, recall = 0, alarm = 0, octave = 0;
    double cents = 0;
    for (int i = 0; referenceF0 && estimateF0 && i < frames; ++i) {
        bool rv = referenceF0[i] > 0, ev = estimateF0[i] > 0;
        if (!rv) { ++unvoiced; alarm += ev; continue; }
        ++voiced;
        if (!ev) continue;
        ++recall;
        double c = 1200.0 * std::log2(double(estimateF0[i]) / referenceF0[i]);
        double wrapped = c - 1200.0 * std::round(c / 1200.0);
        if (std::fabs(c) <= toleranceCents) { ++correct; cents += std::fabs(c); }
        if (std::fabs(wrapped) <= toleranceCents) { ++chroma; if (std::fabs(c) > toleranceCents) ++octave; }
    }
    s.voicedFrames = voiced;
    s.rawPitchAccuracy = voiced ? float(correct) / voiced : 0.0f;
    s.rawChromaAccuracy = voiced ? float(chroma) / voiced : 0.0f;
    s.voicingRecall = voiced ? float(recall) / voiced : 0.0f;
    s.voicingFalseAlarm = unvoiced ? float(alarm) / unvoiced : 0.0f;
    s.octaveErrors = voiced ? float(octave) / voiced : 0.0f;
    s.meanAbsCents = correct ? float(cents / correct) : 0.0f;
    return s;
}

float lg_corpus_class_accuracy(const LGCorpusEvent *reference, int referenceCount, const LGCorpusEvent *estimate,
                               int estimateCount, float tolerance, int32_t *confusion) {
    std::vector<const LGCorpusEvent *> ref, est;
    for (int i = 0; reference && i < referenceCount; ++i) if (reference[i].type == LG_CORPUS_EVENT_HIT) ref.push_back(&reference[i]);
    for (int i = 0; estimate && i < estimateCount; ++i) if (estimate[i].type == LG_CORPUS_EVENT_HIT) est.push_back(&estimate[i]);
    std::vector<std::vector<int>> adj(est.size());
    for (size_t i = 0; i < est.size(); ++i)
        for (size_t j = 0; j < ref.size(); ++j)
            if (std::fabs(est[i]->onset - ref[j]->onset) <= tolerance + 1e-6f) adj[i].push_back(int(j));
    std::vector<int> match;
    maxMatching(adj, int(ref.size()), match);
    if (confusion) std::memset(confusion, 0, sizeof(int32_t) * 30);
    int correct = 0;
    for (size_t j = 0; j < ref.size(); ++j) {
        int r = std::max(0, std::min(4, int(ref[j]->label)));
        if (match[j] < 0) { if (confusion) ++confusion[r * 6 + 5]; continue; }
        int e = std::max(0, std::min(4, int(est[size_t(match[j])]->label)));
        if (confusion) ++confusion[r * 6 + e];
        correct += r == e;
    }
    return ref.empty() ? 1.0f : float(correct) / float(ref.size());
}

float lg_corpus_chord_overlap(const LGCorpusEvent *reference, int referenceCount, const LGCorpusEvent *estimate, int estimateCount) {
    double total = 0, agree = 0;
    for (int i = 0; reference && i < referenceCount; ++i) {
        const LGCorpusEvent &r = reference[i];
        if (r.type != LG_CORPUS_EVENT_CHORD) continue;
        total += r.offset - r.onset;
        for (int j = 0; estimate && j < estimateCount; ++j) {
            const LGCorpusEvent &e = estimate[j];
            if (e.type != LG_CORPUS_EVENT_CHORD || int(std::lround(e.pitch)) % 12 != int(std::lround(r.pitch)) % 12 || e.label != r.label) continue;
            double a = std::max(r.onset, e.onset), b = std::min(r.offset, e.offset);
            if (b > a) agree += b - a;
        }
    }
    return total > 0 ? float(agree / total) : 1.0f;
}
