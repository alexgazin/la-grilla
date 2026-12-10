// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 60 · Voice 2.0 (group G, architect A11.7): the guide singer, a source–filter formant synth. No samples, no AI,
// nobody's voice: a glottal pulse (KLGLOTT88 shape, the classic LF-style flow model) with jitter, shimmer and breath,
// five cascaded formant resonators with Klatt coefficients, a nasal anti-formant, and noise for consonants
// (frication bands, plosive bursts, aspiration). Offline on a worker thread; deterministic for a seed.
//
// 66 · A singer, not a vowel machine (the F0 and source models of Saitou et al. 2005 and Fant's Rd, measured in
// singing_synth_test): legato notes glide with a small overshoot and a preparation dip, tempo-aware; vibrato only on
// longer notes, 250–400 ms in, its rate and depth wandering; slow pitch drift and amplitude flutter; louder notes
// brighter and softer ones darker and breathier; a gentle decay at phrase ends; a quiet breath before a phrase that
// follows a rest. Everything random comes from the seed.
#include "GrillaSing.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr int kVersion = 2;

struct Formants { float f[5]; float b[5]; };

enum Kind { kSilence, kVowel, kApproximant, kNasal, kFricative, kVoicedFricative, kPlosive, kVoicedPlosive, kAffricate, kVoicedAffricate, kAspirate };

struct PhoneInfo { Kind kind; float noiseHz, noiseBW, noiseLevel, duration; };

// Vowels F1–F3 (Hz), low voice and high voice (Peterson–Barney style averages; Russian ы and schwa added).
const float kLow[LG_PH_COUNT][3] = {
    {500, 1500, 2500},                                                          // SIL (neutral)
    {730, 1090, 2440}, {530, 1840, 2480}, {270, 2290, 3010}, {535, 840, 2410},  // A E I O
    {300, 870, 2240}, {330, 1450, 2400}, {660, 1720, 2410}, {640, 1190, 2390},  // U Y AE AH
    {500, 1500, 2500}, {490, 1350, 1690}, {390, 1990, 2550}, {440, 1020, 2240}, // AX ER IH UH
    {570, 840, 2410},                                                           // AO
};
const float kHigh[LG_PH_COUNT][3] = {
    {550, 1750, 2900},
    {850, 1220, 2810}, {610, 2330, 2990}, {310, 2790, 3310}, {590, 1000, 2700},
    {370, 950, 2670}, {380, 1700, 2800}, {860, 2050, 2850}, {760, 1400, 2780},
    {550, 1750, 2900}, {500, 1640, 1960}, {430, 2480, 3070}, {470, 1160, 2680},
    {590, 920, 2710},
};

PhoneInfo info(int phone) {
    switch (phone) {
    case LG_PH_SIL: return {kSilence, 0, 0, 0, 0.05f};
    case LG_PH_P: return {kPlosive, 900, 1600, 0.5f, 0.07f};
    case LG_PH_B: return {kVoicedPlosive, 900, 1600, 0.35f, 0.06f};
    case LG_PH_T: return {kPlosive, 4200, 3000, 0.6f, 0.07f};
    case LG_PH_D: return {kVoicedPlosive, 4000, 3000, 0.4f, 0.06f};
    case LG_PH_K: return {kPlosive, 2300, 1400, 0.6f, 0.08f};
    case LG_PH_G: return {kVoicedPlosive, 2300, 1400, 0.4f, 0.06f};
    case LG_PH_F: return {kFricative, 5500, 5000, 0.18f, 0.09f};
    case LG_PH_V: return {kVoicedFricative, 5000, 5000, 0.10f, 0.07f};
    case LG_PH_S: return {kFricative, 6800, 3500, 0.45f, 0.10f};
    case LG_PH_Z: return {kVoicedFricative, 6500, 3500, 0.25f, 0.08f};
    case LG_PH_SH: return {kFricative, 3200, 2200, 0.45f, 0.10f};
    case LG_PH_ZH: return {kVoicedFricative, 3000, 2200, 0.25f, 0.08f};
    case LG_PH_H: return {kAspirate, 0, 0, 0.30f, 0.07f};
    case LG_PH_CH: return {kAffricate, 3600, 2400, 0.45f, 0.10f};
    case LG_PH_TS: return {kAffricate, 6600, 3500, 0.45f, 0.10f};
    case LG_PH_SCH: return {kFricative, 4200, 2600, 0.45f, 0.12f};
    case LG_PH_TH: return {kFricative, 6000, 6000, 0.12f, 0.08f};
    case LG_PH_DH: return {kVoicedFricative, 5000, 5000, 0.06f, 0.06f};
    case LG_PH_JH: return {kVoicedAffricate, 3200, 2400, 0.30f, 0.09f};
    case LG_PH_M: case LG_PH_N: case LG_PH_NG: return {kNasal, 0, 0, 0, 0.07f};
    case LG_PH_L: case LG_PH_R: case LG_PH_J: case LG_PH_W: return {kApproximant, 0, 0, 0, 0.06f};
    default: return {kVowel, 0, 0, 0, 0.1f};
    }
}

bool isVowel(int phone) { return phone >= LG_PH_A && phone <= LG_PH_AO; }

/// The seconds a syllable's onset consonants lead its tick: their natural lengths, squeezed into 40–120 ms.
double onsetLead(const LGSingPhone *p, int count) {
    double total = 0;
    for (int i = 0; i < count; ++i) if (p[i].role == LG_SING_ONSET) total += info(p[i].phone).duration;
    return total > 0 ? std::clamp(total, 0.04, 0.12) : 0.0;
}

/// Formant targets of any phone (consonants take a locus near their place, softened ones a higher F2).
Formants targets(int phone, int soft, int preset, int vowelContext) {
    const bool high = preset >= 2;
    const float (*table)[3] = high ? kHigh : kLow;
    Formants t{};
    float scale = high ? 1.12f : 1.0f;
    t.f[3] = high ? 3900.f : 3300.f;
    t.f[4] = high ? 4700.f : 3850.f;
    const bool bright = preset == 1 || preset == 3;
    float bw[5] = {80, 90, 120, 180, 220};
    for (int i = 0; i < 5; ++i) t.b[i] = bw[i] * (bright ? 0.85f : 1.1f);
    int v = isVowel(phone) ? phone : (isVowel(vowelContext) ? vowelContext : LG_PH_AX);
    for (int i = 0; i < 3; ++i) t.f[i] = table[v][i];
    switch (phone) {
    case LG_PH_M: t.f[0] = 250; t.f[1] = 1100 * scale; t.f[2] = 2300 * scale; break;
    case LG_PH_N: t.f[0] = 250; t.f[1] = 1650 * scale; t.f[2] = 2600 * scale; break;
    case LG_PH_NG: t.f[0] = 250; t.f[1] = 2200 * scale; t.f[2] = 2700 * scale; break;
    case LG_PH_L: t.f[0] = 360; t.f[1] = (soft ? 1700 : 1150) * scale; t.f[2] = 2700 * scale; break;
    case LG_PH_R: t.f[0] = 420; t.f[1] = 1300 * scale; t.f[2] = (soft ? 2300 : 1650) * scale; break;
    case LG_PH_J: t.f[0] = 260; t.f[1] = 2250 * scale; t.f[2] = 3000 * scale; break;
    case LG_PH_W: t.f[0] = 300; t.f[1] = 700 * scale; t.f[2] = 2200 * scale; break;
    default: break;
    }
    if (!isVowel(phone) && soft && phone != LG_PH_L && phone != LG_PH_R) t.f[1] = std::max(t.f[1], 2000.f * scale);
    return t;
}

struct Resonator {
    double a = 1, b = 0, c = 0, y1 = 0, y2 = 0;
    void set(double f, double bw, double rate) {
        double r = std::exp(-kPi * bw / rate);
        c = -r * r;
        b = 2.0 * r * std::cos(2.0 * kPi * f / rate);
        a = 1.0 - b - c;
    }
    double run(double x) { double y = a * x + b * y1 + c * y2; y2 = y1; y1 = y; return y; }
};

/// A band-pass biquad with 0 dB at its centre (frication and bursts must not leak low frequencies).
struct Bandpass {
    double b0 = 0, b2 = 0, a1 = 0, a2 = 0, x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    void set(double f, double bw, double rate) {
        f = std::min(f, rate * 0.45);
        double w = 2.0 * kPi * f / rate, q = std::max(0.5, f / std::max(bw, 1.0)), alpha = std::sin(w) / (2.0 * q), a0 = 1.0 + alpha;
        b0 = alpha / a0; b2 = -alpha / a0; a1 = -2.0 * std::cos(w) / a0; a2 = (1.0 - alpha) / a0;
    }
    double run(double x) { double y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = x; y2 = y1; y1 = y; return y; }
};

struct AntiResonator {
    double a = 1, b = 0, c = 0, x1 = 0, x2 = 0;
    void set(double f, double bw, double rate) {
        double r = std::exp(-kPi * bw / rate);
        double cc = -r * r, bb = 2.0 * r * std::cos(2.0 * kPi * f / rate), aa = 1.0 - bb - cc;
        a = 1.0 / aa; b = -bb / aa; c = -cc / aa;
    }
    double run(double x) { double y = a * x + b * x1 + c * x2; x2 = x1; x1 = x; return y; }
};

struct Random {
    uint32_t state;
    explicit Random(uint32_t seed) : state(seed ? seed : 0x9E3779B9u) {}
    double next() { state ^= state << 13; state ^= state >> 17; state ^= state << 5; return (double)state / 4294967296.0; }
    double bipolar() { return next() * 2.0 - 1.0; }
};

/// Slow random motion in −1…1: random targets held for about `hold` seconds, smoothed by two one-poles.
struct Wander {
    double hold, coef, target = 0, smooth = 0, value = 0, left = 0;
    Wander(double holdSeconds, double tauSeconds, double dt) : hold(holdSeconds), coef(1.0 - std::exp(-dt / tauSeconds)) {}
    double step(Random &random, double dt) {
        left -= dt;
        if (left <= 0) { target = random.bipolar(); left = hold * (0.6 + 0.8 * random.next()); }
        smooth += (target - smooth) * coef;
        value += (smooth - value) * coef;
        return value;
    }
};

double smoothstep(double x) { x = std::clamp(x, 0.0, 1.0); return x * x * (3.0 - 2.0 * x); }
/// A smooth bump: 0 at x ≤ 0, rising to 1 at x = 1, then decaying (x² e^(2−2x)).
double hump(double x) { return x <= 0 ? 0.0 : x * x * std::exp(2.0 - 2.0 * x); }

/// A stretch of time sung with one phone.
struct Span {
    double start, end;
    int phone, soft, note, vowel; // vowel: the nucleus around (formant context of consonants)
    Kind kind;
};

/// How one note is sung, worked out before synthesis (seconds from the buffer start; pitch in cents).
struct NotePlan {
    double tick = 0, end = 0, onset = 0, vowelEnd = 0, soundEnd = 0;
    double cents = 0, velocity = 1, bend = 0;
    double glideFrom = 0, glideWidth = 0; // the pitch's move from the previous note
    bool legato = false, phraseEnd = false, vowelStart = false, coda = false;
};

struct Breath { double start, end, level; };

constexpr double kLegatoGap = 0.10;     // a note starting this soon after the previous one glides from it
constexpr double kPhraseRest = 0.25;    // a rest this long ends a phrase (its last note decays)
constexpr double kBreathRest = 0.30;    // a rest this long takes a breath before the next note
constexpr double kBreathLevel = 0.088;  // breath noise against the voice (about −32 dB under a sung vowel)

} // namespace

extern "C" {

int lg_sing_version(void) { return kVersion; }

double lg_sing_onset_lead(const LGSingPhone *phones, int count) {
    if (!phones || count <= 0) return 0;
    return onsetLead(phones, count);
}

int lg_sing_vowel_formants(int preset, int phone, float *f1f2f3) {
    if (!f1f2f3 || !isVowel(phone)) return 0;
    Formants t = targets(phone, 0, preset, phone);
    f1f2f3[0] = t.f[0]; f1f2f3[1] = t.f[1]; f1f2f3[2] = t.f[2];
    return 1;
}

int lg_sing_render(const LGSingVoice *voice, const LGSingNote *notes, int noteCount, const LGSingPhone *phones, int phoneCount,
                   double rate, float *out, int capacity) {
    if (!voice || !notes || noteCount <= 0 || !out || capacity <= 0 || !(rate >= 8000 && rate <= 192000)) return -1;
    if (phoneCount < 0 || (phoneCount > 0 && !phones)) return -1;
    for (int n = 0; n < noteCount; ++n) {
        const LGSingNote &note = notes[n];
        if (!(note.duration > 0) || !(note.start >= 0) || !std::isfinite(note.start) || !std::isfinite(note.duration) ||
            !std::isfinite(note.pitch) || note.firstPhone < 0 || note.phoneCount < 0 || note.firstPhone + note.phoneCount > phoneCount) return -1;
    }
    std::fill(out, out + capacity, 0.0f);
    const int preset = std::clamp(voice->preset, 0, 3);
    const bool bright = preset == 1 || preset == 3;

    // 1. Lay the phones on the timeline: onsets before the tick, the vowel on it, codas at the note's end.
    std::vector<Span> spans;
    std::vector<NotePlan> plan((size_t)noteCount);
    double lastEnd = 0;
    int lastVowel = LG_PH_A, lastSpan = -1;
    for (int n = 0; n < noteCount; ++n) {
        const LGSingNote &note = notes[n];
        NotePlan &np = plan[(size_t)n];
        double tick = note.start, end = note.start + note.duration;
        np.tick = tick; np.end = end; np.cents = (double)note.pitch * 100.0; np.bend = note.bendCents;
        np.velocity = std::clamp(std::isfinite(note.velocity) ? (double)note.velocity : 1.0, 0.1, 1.0);
        // 66: a short gap between two voiced sounds is bridged (an onset that needs less room than it was given
        // left a 10 ms hole in every legato "la la").
        auto bridge = [&](double from) {
            if (n > 0 && lastSpan >= 0 && from > lastEnd && from - lastEnd < 0.03) {
                Kind k = spans[(size_t)lastSpan].kind;
                if (k == kVowel || k == kApproximant || k == kNasal) { spans[(size_t)lastSpan].end = from; lastEnd = from; }
            }
        };
        if (note.phoneCount == 0) { // melisma: the previous vowel goes on
            bridge(tick);
            np.onset = tick; np.vowelEnd = end; np.soundEnd = end;
            spans.push_back({tick, end, lastVowel, 0, n, lastVowel, kVowel});
            lastSpan = (int)spans.size() - 1;
            lastEnd = end;
            continue;
        }
        const LGSingPhone *p = phones + note.firstPhone;
        int vowel = -1;
        for (int i = 0; i < note.phoneCount; ++i) if (p[i].role == LG_SING_NUCLEUS) { vowel = p[i].phone; break; }
        if (vowel < 0 || !isVowel(vowel)) vowel = lastVowel;
        // Onsets: natural lengths, squeezed into 40–120 ms and never back past the previous note's end.
        double onsetTotal = 0;
        for (int i = 0; i < note.phoneCount; ++i) if (p[i].role == LG_SING_ONSET) onsetTotal += info(p[i].phone).duration;
        double lead = onsetLead(p, note.phoneCount);
        lead = std::min(lead, std::max(0.0, tick - lastEnd));
        double scale = onsetTotal > 0 ? lead / onsetTotal : 0.0, t = tick - lead;
        // A vowel after silence starts a little early and swells in, so its middle lands on the tick.
        double early = 0;
        if (onsetTotal <= 0 && tick - lastEnd >= 0.05) { early = std::min(0.012, tick - lastEnd); np.vowelStart = true; }
        bridge(t - early);
        np.onset = t - early;
        for (int i = 0; i < note.phoneCount; ++i) if (p[i].role == LG_SING_ONSET) {
            double d = info(p[i].phone).duration * scale;
            spans.push_back({t, t + d, p[i].phone, p[i].soft, n, vowel, info(p[i].phone).kind});
            t += d;
        }
        // Codas: up to 40 % of the note.
        double codaTotal = 0;
        for (int i = 0; i < note.phoneCount; ++i) if (p[i].role == LG_SING_CODA) codaTotal += info(p[i].phone).duration;
        double codaLength = std::min(codaTotal, note.duration * 0.4), codaScale = codaTotal > 0 ? codaLength / codaTotal : 0.0;
        spans.push_back({tick - early, end - codaLength, vowel, 0, n, vowel, kVowel});
        lastSpan = (int)spans.size() - 1;
        np.vowelEnd = end - codaLength;
        np.coda = codaLength > 0;
        t = end - codaLength;
        for (int i = 0; i < note.phoneCount; ++i) if (p[i].role == LG_SING_CODA) {
            double d = info(p[i].phone).duration * codaScale;
            spans.push_back({t, t + d, p[i].phone, p[i].soft, n, vowel, info(p[i].phone).kind});
            lastSpan = (int)spans.size() - 1;
            t += d;
        }
        np.soundEnd = end;
        lastVowel = vowel;
        lastEnd = end;
    }
    std::stable_sort(spans.begin(), spans.end(), [](const Span &a, const Span &b) { return a.start < b.start; });
    double total = 0;
    for (const auto &s : spans) total = std::max(total, s.end);
    int frames = std::min(capacity, (int)std::ceil((total + 0.12) * rate));

    // 2. Phrasing: legato notes, phrase starts and ends, breaths in the rests.
    std::vector<Breath> breaths;
    for (int n = 0; n < noteCount; ++n) {
        NotePlan &np = plan[(size_t)n];
        double rest = n == 0 ? np.onset : np.onset - plan[(size_t)n - 1].soundEnd;
        np.legato = n > 0 && rest < kLegatoGap;
        if (n > 0 && rest >= kPhraseRest) plan[(size_t)n - 1].phraseEnd = true;
        if (rest >= kBreathRest) {
            // The breath ends 40 ms before the first consonant (never on the beat), after the last note's release.
            double end = np.onset - 0.04, room = rest - 0.04 - (n == 0 ? 0.02 : 0.10);
            double length = std::min({0.30, room, 0.6 * rest});
            if (length >= 0.12) breaths.push_back({end - length, end, kBreathLevel * (0.55 + 0.45 * np.velocity)});
        }
    }
    plan[(size_t)noteCount - 1].phraseEnd = true;

    // 3. The pitch line at the control rate (1 ms), in cents: legato glides with preparation and overshoot,
    // scoops, vibrato on long notes, drift. A second random stream keeps it apart from the per-period noise.
    const int block = std::max(1, (int)(rate / 1000));
    const double dt = (double)block / rate;
    const int controls = frames / block + 2;
    std::vector<double> line((size_t)controls + 1, plan[0].cents), settle((size_t)controls + 2, 0.0);
    std::vector<double> vibrato((size_t)controls + 1, 0.0), flutter((size_t)controls + 1, 1.0);
    auto firstFrame = [&](double time) { return std::max(0, (int)std::ceil(time / dt)); };
    auto addOver = [&](double from, double to, auto &&f) {
        for (int c = firstFrame(from); c <= controls && c * dt <= to; ++c) line[(size_t)c] += f(c * dt);
    };
    Random motion(voice->seed * 2654435761u + 0x51ED27u);
    for (int n = 1; n < noteCount; ++n) {
        NotePlan &np = plan[(size_t)n];
        const NotePlan &prev = plan[(size_t)n - 1];
        double delta = np.cents - prev.cents;
        double from, width;
        if (np.legato) {
            // A glide of 40–120 ms (shorter in quick passages and small steps), through the onset consonant into
            // the vowel; a preparation dip before it and an overshoot after it, at most 9 and 20 cents.
            width = std::clamp(0.18 * (np.tick - prev.tick) + 0.005 * std::fabs(delta) / 100.0, 0.04, 0.12);
            double centre = np.onset < np.tick ? 0.5 * (np.onset + np.tick) : np.tick;
            from = centre - 0.5 * width;
            double sign = delta > 0 ? 1.0 : -1.0, tail = 0.45 * width + 0.01;
            double overshoot = std::min(0.07 * std::fabs(delta), 20.0), preparation = std::min(0.035 * std::fabs(delta), 9.0);
            if (overshoot > 0) {
                double at = centre + 0.1 * width;
                addOver(at, at + 6 * tail, [&](double t) { return sign * overshoot * hump((t - at) / tail); });
                double before = centre - 0.1 * width;
                addOver(before - 6 * tail, before, [&](double t) { return -sign * preparation * hump((before - t) / tail); });
            }
        } else {
            // After a rest the pitch moves in the silence before the next note.
            width = 0.02;
            from = std::max(prev.soundEnd, np.onset - 0.025);
        }
        np.glideFrom = from; np.glideWidth = width;
        addOver(from, from + width, [&](double t) { return delta * (0.5 - 0.5 * std::cos(kPi * std::clamp((t - from) / width, 0.0, 1.0))); });
        // From the first frame after the glide on, the note's pitch is settled.
        settle[(size_t)std::clamp((int)std::floor((from + width) / dt) + 1, 0, controls + 1)] += delta;
    }
    double settled = 0;
    for (int c = 0; c <= controls; ++c) { settled += settle[(size_t)c]; line[(size_t)c] += settled; }
    for (int n = 0; n < noteCount; ++n) {
        const NotePlan &np = plan[(size_t)n];
        // Scoop: the note's bend held through its onset (from the glide when legato), released into the note over
        // 60–120 ms of an S-curve.
        if (np.bend != 0) {
            double release = std::clamp(0.2 * (np.vowelEnd - np.tick), 0.06, 0.12);
            double begin = np.legato ? np.glideFrom : np.onset;
            addOver(begin, np.tick + release, [&](double t) {
                double approach = np.legato ? smoothstep((t - begin) / np.glideWidth) : 1.0;
                double ease = t <= np.tick ? 1.0 : 0.5 + 0.5 * std::cos(kPi * std::min(1.0, (t - np.tick) / release));
                return np.bend * approach * ease;
            });
        }
        // A phrase's last note sags a little as it fades (until the next phrase's pitch takes over in the rest).
        if (np.phraseEnd) {
            double until = n + 1 < noteCount ? plan[(size_t)n + 1].onset - 0.03 : 1e9;
            addOver(np.vowelEnd - 0.08, until, [&](double t) { return -10.0 * smoothstep((t - (np.vowelEnd - 0.08)) / 0.13); });
        }
        // Vibrato: a note long enough gets it 250–400 ms in, growing over 150–500 ms and leaving before the next note.
        double length = np.vowelEnd - np.tick;
        double delay = std::clamp(0.22 + 0.1 * length + 0.03 * motion.bipolar(), 0.25, 0.40);
        double scale = 0.85 + 0.25 * motion.next();
        if (length >= delay + 0.15) {
            double grow = std::clamp(0.3 * (length - delay), 0.15, 0.5);
            for (int c = firstFrame(np.tick + delay); c <= controls && c * dt <= np.vowelEnd + 0.05; ++c) {
                double t = c * dt, depth = scale * smoothstep((t - np.tick - delay) / grow) * smoothstep((np.vowelEnd + 0.02 - t) / 0.07);
                vibrato[(size_t)c] = std::max(vibrato[(size_t)c], depth);
            }
        }
    }
    {
        const double vibratoCents = voice->vibratoCents > 0 ? voice->vibratoCents : 25.0;
        const double vibratoHz = voice->vibratoHz > 0 ? voice->vibratoHz : 5.6;
        Wander rate(0.6, 0.25, dt), depth(0.5, 0.2, dt), drift(0.8, 0.3, dt), fine(0.06, 0.02, dt), level(0.25, 0.06, dt);
        double phase = 2.0 * kPi * motion.next();
        for (int c = 0; c <= controls; ++c) {
            double hz = std::clamp(vibratoHz + 0.4 * rate.step(motion, dt), 4.6, 7.0);
            phase += 2.0 * kPi * hz * dt;
            if (phase > 2.0 * kPi) phase -= 2.0 * kPi;
            double v = vibrato[(size_t)c] * (1.0 + 0.2 * depth.step(motion, dt));
            line[(size_t)c] += vibratoCents * v * std::sin(phase) + 3.0 * drift.step(motion, dt) + 1.2 * fine.step(motion, dt);
            // Amplitude flutter: slow and small, plus the swell and ebb that comes with the vibrato.
            flutter[(size_t)c] = 1.0 + 0.035 * level.step(motion, dt) + 0.03 * std::min(1.5, vibratoCents / 25.0) * v * std::sin(phase - 0.6);
        }
    }

    // 4. Synthesis, coefficients updated every millisecond.
    Random random(voice->seed);
    Resonator formant[5], nasalPole;
    Bandpass noiseBand, noiseBand2, breathBand, breathBand2, presence, air;
    AntiResonator nasalZero;
    nasalPole.set(270, 100, rate);
    nasalZero.set(750, 180, rate);
    breathBand.set(1500, 2400, rate);
    breathBand2.set(4200, 3000, rate);
    // The formants over F5 that a five-formant cascade leaves out (Klatt's higher-pole correction, as a parallel
    // branch): presence and air above 4 kHz. Without them the vowels stopped at 4 kHz while "s" went on to 8.
    presence.set(preset >= 2 ? 5000 : 4500, 1800, rate);
    air.set(preset >= 2 ? 7000 : 6300, 3000, rate);
    double phase = 1.0, openQuotient = bright ? 0.5 : 0.65, periodOpen = openQuotient, periodGain = 1.0, periodJitter = 1.0;
    double tilt = 0, tiltCoef = 0.3, rawMix = bright ? 0.55 : 0.08, voicedLevel = 0, noiseLevel = 0, aspiration = 0, effort = 0.7;
    double breath = std::clamp((double)voice->breath, 0.0, 1.0) + (bright ? 0.02 : 0.06), breathiness = breath, aspHigh = 0, aspPrev = 0;
    double edgePrev = 0, airGain = 0;
    const double effortCoef = 1.0 - std::exp(-dt / 0.03), rumble = std::exp(-2.0 * kPi * 300.0 / rate);
    size_t cursor = 0, breathCursor = 0;
    Formants current = targets(LG_PH_A, 0, preset, LG_PH_A);
    double targetVoiced = 0, targetNoise = 0, targetAspiration = 0, voicedCoef = 0, attack = 1.0 - std::exp(-1.0 / (0.006 * rate));
    double noiseHz = 3000, noiseBW = 2000;
    bool nasal = false;
    int lastNote = -1;
    std::vector<double> rendered((size_t)frames, 0.0);
    for (int i = 0; i < frames; ++i) {
        double time = (double)i / rate;
        if (i % block == 0) {
            while (cursor + 1 < spans.size() && spans[cursor].end <= time) ++cursor;
            const Span *span = nullptr;
            for (size_t k = cursor; k < spans.size() && spans[k].start <= time; ++k) if (time < spans[k].end) { span = &spans[k]; break; }
            Formants want = span ? targets(span->phone, span->soft, preset, span->vowel) : current;
            // 30–60 ms transitions: a one-pole glide of the formant frequencies.
            double glide = 1.0 - std::exp(-1.0 / (0.012 * 1000.0));
            for (int f = 0; f < 5; ++f) {
                current.f[f] += (float)((want.f[f] - current.f[f]) * glide);
                current.b[f] += (float)((want.b[f] - current.b[f]) * glide);
            }
            targetVoiced = targetNoise = targetAspiration = 0;
            nasal = false;
            // Release: quick inside a phrase, a soft fade after its last note.
            double voicedTau = lastNote >= 0 && plan[(size_t)lastNote].phraseEnd ? 0.035 : 0.012;
            if (span) {
                const NotePlan &np = plan[(size_t)span->note];
                lastNote = span->note;
                voicedTau = 0.006;
                PhoneInfo pi = info(span->phone);
                noiseHz = pi.noiseHz; noiseBW = pi.noiseBW;
                double inSpan = time - span->start, length = span->end - span->start;
                switch (span->kind) {
                case kVowel: targetVoiced = 1.0; if (np.vowelStart && time - span->start < 0.06) voicedTau = 0.015; break;
                case kApproximant: targetVoiced = 0.75; break;
                case kNasal: targetVoiced = 0.6; nasal = true; break;
                case kFricative: targetNoise = pi.noiseLevel; break;
                case kVoicedFricative: targetVoiced = 0.45; targetNoise = pi.noiseLevel; break;
                case kAspirate: targetAspiration = pi.noiseLevel; break;
                case kPlosive: case kVoicedPlosive: {
                    // closure, then a 12 ms burst, then (voiceless) aspiration
                    double burstAt = length * 0.55;
                    bool voiced = span->kind == kVoicedPlosive;
                    if (inSpan < burstAt) targetVoiced = voiced ? 0.15 : 0.0;
                    else if (inSpan < burstAt + 0.012) targetNoise = pi.noiseLevel;
                    else { targetAspiration = voiced ? 0.0 : 0.25; targetVoiced = voiced ? 0.5 : 0.0; }
                    break;
                }
                case kAffricate: case kVoicedAffricate: {
                    bool voiced = span->kind == kVoicedAffricate;
                    if (inSpan < length * 0.35) targetVoiced = voiced ? 0.15 : 0.0;
                    else { targetNoise = pi.noiseLevel; targetVoiced = voiced ? 0.35 : 0.0; }
                    break;
                }
                case kSilence: break;
                }
                // Loudness and effort: the velocity, a long note's swell, and the fade of a phrase's last note.
                double gain = 1.0, e = std::pow(np.velocity, 0.75);
                double length2 = np.vowelEnd - np.tick;
                if (length2 >= 0.6) { double swell = smoothstep((time - np.tick) / (0.35 * length2)); gain *= 0.88 + 0.12 * swell; e *= 0.92 + 0.08 * swell; }
                double fade = 1.0;
                if (np.phraseEnd) {
                    double fadeLength = std::clamp(0.3 * length2, 0.06, 0.25), floor = np.coda ? 0.5 : 0.3;
                    fade = 1.0 - (1.0 - floor) * smoothstep((time - (np.vowelEnd - fadeLength)) / fadeLength);
                    if (span->kind != kVowel && time >= np.vowelEnd) fade = std::max(fade, 0.8);
                }
                gain *= fade;
                e *= 0.6 + 0.4 * fade;
                effort += (std::clamp(e, 0.05, 1.0) - effort) * effortCoef;
                double flutterNow = flutter[(size_t)std::min(controls, i / block)];
                targetVoiced *= np.velocity * gain * flutterNow;
                targetNoise *= np.velocity * (span->kind == kVowel ? gain : std::max(gain, 0.8));
                targetAspiration *= np.velocity * std::max(gain, 0.8);
                // Brighter when louder: a flatter source (higher tilt corner, more of the raw pulse, a shorter open
                // phase); softer notes, phrase ends and vowel onsets after silence darker and breathier.
                double corner = (bright ? 2600.0 : 1500.0) * std::pow(2.0, 2.6 * (effort - 0.65));
                tiltCoef = 1.0 - std::exp(-2.0 * kPi * std::min(corner, 0.4 * rate) / rate);
                rawMix = std::clamp((bright ? 0.5 : 0.1) + 0.6 * (effort - 0.65), 0.0, 0.85);
                // Over F5 the vowel follows its low formants as a cascade would (an "u" is darker than an "a").
                double open = std::clamp((double)current.f[0] * current.f[1] / (500.0 * 1500.0), 0.25, 1.6);
                airGain = open * (0.4 + 1.2 * effort) * (nasal ? 0.3 : 1.0);
                openQuotient = std::clamp((bright ? 0.5 : 0.65) + 0.14 * (0.65 - effort), 0.42, 0.78);
                breathiness = breath * (0.4 + 2.4 * (1.0 - effort)) + 0.08 * (1.0 - fade);
                if (np.vowelStart) breathiness += 0.06 * (1.0 - smoothstep((time - np.onset) / 0.06));
            }
            voicedCoef = 1.0 - std::exp(-1.0 / (voicedTau * rate));
            for (int f = 0; f < 5; ++f) formant[f].set(current.f[f], current.b[f], rate);
            if (noiseHz > 0) {
                noiseBand.set(noiseHz, noiseBW, rate);
                noiseBand2.set(noiseHz * 1.25, noiseBW, rate);
            }
        }
        // Envelopes: 6 ms attack and release for consonants so nothing clicks; the voice fades by its own time.
        voicedLevel += (targetVoiced - voicedLevel) * voicedCoef;
        noiseLevel += (targetNoise - noiseLevel) * attack;
        aspiration += (targetAspiration - aspiration) * attack;
        // Pitch: the control line, interpolated.
        int c = std::min(controls - 1, i / block);
        double frac = (double)(i - c * block) / block;
        double cents = line[(size_t)c] + (line[(size_t)c + 1] - line[(size_t)c]) * frac;
        double hz = 440.0 * std::pow(2.0, (cents / 100.0 - 69.0) / 12.0);
        // Glottal source: one KLGLOTT88 flow-derivative pulse per period, with jitter and shimmer (a little more
        // on soft notes).
        phase += hz * periodJitter / rate;
        if (phase >= 1.0) {
            phase -= std::floor(phase);
            double unsteady = 1.0 + 0.6 * (1.0 - effort);
            periodJitter = 1.0 + 0.0035 * unsteady * random.bipolar();
            periodGain = 1.0 + 0.035 * unsteady * random.bipolar();
            periodOpen = openQuotient;
        }
        double source = 0;
        if (phase < periodOpen) {
            double x = phase / periodOpen;
            source = (2.0 * x - 3.0 * x * x) * periodGain; // d/dt of x² − x³
        }
        tilt += tiltCoef * (source - tilt);
        double glottal = (source * rawMix + tilt * (1.0 - rawMix)) * voicedLevel;
        double white = random.bipolar();
        // Aspiration: noise with the low rumble taken out, pulsing with the glottis while voiced.
        aspHigh = rumble * (aspHigh + white - aspPrev);
        aspPrev = white;
        double aspirate = aspHigh * (breathiness * voicedLevel * (phase < periodOpen ? 1.0 : 0.4) + aspiration);
        double tract = glottal + aspirate * 0.5;
        double edge = tract - edgePrev;
        edgePrev = tract;
        if (nasal) tract = nasalZero.run(nasalPole.run(tract));
        double y = tract;
        for (int f = 0; f < 5; ++f) y = formant[f].run(y);
        y += (1.6 * presence.run(edge) + 0.3 * air.run(edge)) * airGain;
        double fric = noiseLevel > 1e-5 && noiseHz > 0 ? noiseBand2.run(noiseBand.run(white)) * noiseLevel * 3.0 : 0.0;
        // A breath in the rest before a phrase: an airy inhale that swells and stops short.
        double inhale = 0;
        while (breathCursor < breaths.size() && breaths[breathCursor].end <= time) ++breathCursor;
        if (breathCursor < breaths.size() && time >= breaths[breathCursor].start) {
            const Breath &b = breaths[breathCursor];
            double u = (time - b.start) / (b.end - b.start);
            double env = u < 0.65 ? 0.5 - 0.5 * std::cos(kPi * u / 0.65) : 0.5 + 0.5 * std::cos(kPi * (u - 0.65) / 0.35);
            double puff = random.bipolar();
            inhale = (breathBand.run(puff) + 0.35 * breathBand2.run(puff)) * env * b.level;
        }
        rendered[(size_t)i] = y + fric + inhale;
    }
    // 5. Level: the peak at voice->level (≤ −1 dBFS).
    double peak = 0;
    for (double v : rendered) peak = std::max(peak, std::fabs(v));
    double level = std::min(-1.0, voice->level < 0 ? (double)voice->level : -3.0);
    double gain = peak > 0 && std::isfinite(peak) ? std::pow(10.0, level / 20.0) / peak : 0.0;
    for (int i = 0; i < frames; ++i) out[i] = (float)(rendered[(size_t)i] * gain);
    return frames;
}

} // extern "C"
