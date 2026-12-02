// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 60 · Voice 2.0 (group G, architect A11.7): the guide singer, a source–filter formant synth. No samples, no AI,
// nobody's voice: a glottal pulse (KLGLOTT88 shape, the classic LF-style flow model) with jitter, shimmer and breath,
// five cascaded formant resonators with Klatt coefficients, a nasal anti-formant, and noise for consonants
// (frication bands, plosive bursts, aspiration). Offline on a worker thread; deterministic for a seed.
#include "GrillaSing.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr int kVersion = 1;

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

/// A stretch of time sung with one phone.
struct Span {
    double start, end;
    int phone, soft, note, vowel; // vowel: the nucleus around (formant context of consonants)
    Kind kind;
};

} // namespace

extern "C" {

int lg_sing_version(void) { return kVersion; }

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
    std::fill(out, out + capacity, 0.0f);
    const int preset = std::clamp(voice->preset, 0, 3);
    const bool bright = preset == 1 || preset == 3;

    // 1. Lay the phones on the timeline: onsets before the tick, the vowel on it, codas at the note's end.
    std::vector<Span> spans;
    double lastEnd = 0;
    int lastVowel = LG_PH_A;
    for (int n = 0; n < noteCount; ++n) {
        const LGSingNote &note = notes[n];
        if (!(note.duration > 0) || !(note.start >= 0) || note.firstPhone < 0 || note.phoneCount < 0 ||
            note.firstPhone + note.phoneCount > phoneCount) return -1;
        double tick = note.start, end = note.start + note.duration;
        if (note.phoneCount == 0) { // melisma: the previous vowel goes on
            spans.push_back({tick, end, lastVowel, 0, n, lastVowel, kVowel});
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
        double lead = onsetTotal > 0 ? std::clamp(onsetTotal, 0.04, 0.12) : 0.0;
        lead = std::min(lead, std::max(0.0, tick - lastEnd));
        double scale = onsetTotal > 0 ? lead / onsetTotal : 0.0, t = tick - lead;
        for (int i = 0; i < note.phoneCount; ++i) if (p[i].role == LG_SING_ONSET) {
            double d = info(p[i].phone).duration * scale;
            spans.push_back({t, t + d, p[i].phone, p[i].soft, n, vowel, info(p[i].phone).kind});
            t += d;
        }
        // Codas: up to 40 % of the note.
        double codaTotal = 0;
        for (int i = 0; i < note.phoneCount; ++i) if (p[i].role == LG_SING_CODA) codaTotal += info(p[i].phone).duration;
        double codaLength = std::min(codaTotal, note.duration * 0.4), codaScale = codaTotal > 0 ? codaLength / codaTotal : 0.0;
        spans.push_back({tick, end - codaLength, vowel, 0, n, vowel, kVowel});
        t = end - codaLength;
        for (int i = 0; i < note.phoneCount; ++i) if (p[i].role == LG_SING_CODA) {
            double d = info(p[i].phone).duration * codaScale;
            spans.push_back({t, t + d, p[i].phone, p[i].soft, n, vowel, info(p[i].phone).kind});
            t += d;
        }
        lastVowel = vowel;
        lastEnd = end;
    }
    std::stable_sort(spans.begin(), spans.end(), [](const Span &a, const Span &b) { return a.start < b.start; });
    double total = 0;
    for (const auto &s : spans) total = std::max(total, s.end);
    int frames = std::min(capacity, (int)std::ceil((total + 0.12) * rate));

    // 2. Synthesis, coefficients updated every millisecond.
    Random random(voice->seed);
    Resonator formant[5], nasalPole;
    Bandpass noiseBand, noiseBand2;
    AntiResonator nasalZero;
    nasalPole.set(270, 100, rate);
    nasalZero.set(750, 180, rate);
    const int block = std::max(1, (int)(rate / 1000));
    double phase = 1.0, period = 0.01, openQuotient = bright ? 0.5 : 0.65, periodGain = 1.0, periodJitter = 1.0;
    double tilt = 0, voicedLevel = 0, noiseLevel = 0, aspiration = 0;
    double vibratoCents = voice->vibratoCents > 0 ? voice->vibratoCents : 25.0, vibratoHz = voice->vibratoHz > 0 ? voice->vibratoHz : 5.2;
    double breath = std::clamp((double)voice->breath, 0.0, 1.0) + (bright ? 0.02 : 0.06);
    size_t cursor = 0;
    Formants current = targets(LG_PH_A, 0, preset, LG_PH_A);
    double targetVoiced = 0, targetNoise = 0, targetAspiration = 0;
    double noiseHz = 3000, noiseBW = 2000;
    bool nasal = false;
    float currentPitch = notes[0].pitch, pitchTarget = notes[0].pitch;
    double noteStart = notes[0].start, noteBend = 0, velocity = 1;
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
            if (span) {
                const LGSingNote &note = notes[span->note];
                pitchTarget = note.pitch;
                noteStart = note.start;
                noteBend = note.bendCents;
                velocity = std::clamp((double)note.velocity, 0.1, 1.0);
                PhoneInfo pi = info(span->phone);
                noiseHz = pi.noiseHz; noiseBW = pi.noiseBW;
                double inSpan = time - span->start, length = span->end - span->start;
                switch (span->kind) {
                case kVowel: targetVoiced = 1.0; break;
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
            }
            for (int f = 0; f < 5; ++f) formant[f].set(current.f[f], current.b[f], rate);
            if (noiseHz > 0) {
                noiseBand.set(noiseHz, noiseBW, rate);
                noiseBand2.set(noiseHz * 1.25, noiseBW, rate);
            }
        }
        // Envelopes: 6 ms attack and release so nothing clicks.
        double env = 1.0 - std::exp(-1.0 / (0.006 * rate));
        voicedLevel += (targetVoiced * velocity - voicedLevel) * env;
        noiseLevel += (targetNoise * velocity - noiseLevel) * env;
        aspiration += (targetAspiration * velocity - aspiration) * env;
        // Pitch: legato glide between notes, the note's bend over its first 80 ms, vibrato after 250 ms.
        currentPitch += (float)((pitchTarget - currentPitch) * (1.0 - std::exp(-1.0 / (0.025 * rate))));
        double sinceNote = time - noteStart, cents = 0;
        if (noteBend != 0 && sinceNote >= 0 && sinceNote < 0.08) cents += noteBend * (1.0 - sinceNote / 0.08);
        double vibratoDepth = std::clamp((sinceNote - 0.25) / 0.3, 0.0, 1.0);
        cents += vibratoCents * vibratoDepth * std::sin(2.0 * kPi * vibratoHz * time);
        double hz = 440.0 * std::pow(2.0, ((double)currentPitch + cents / 100.0 - 69.0) / 12.0);
        // Glottal source: one KLGLOTT88 flow-derivative pulse per period, with jitter and shimmer.
        phase += hz * periodJitter / rate;
        if (phase >= 1.0) {
            phase -= std::floor(phase);
            period = 1.0 / hz;
            periodJitter = 1.0 + 0.004 * random.bipolar();
            periodGain = 1.0 + 0.04 * random.bipolar();
        }
        double source = 0;
        if (phase < openQuotient) {
            double x = phase / openQuotient;
            source = (2.0 * x - 3.0 * x * x) * periodGain; // d/dt of x² − x³
        }
        tilt += ((bright ? 0.45 : 0.25) * (source - tilt));
        double glottal = (bright ? source * 0.6 + tilt * 0.4 : tilt) * voicedLevel;
        double white = random.bipolar();
        double aspirate = white * (breath * voicedLevel * (phase < openQuotient ? 1.0 : 0.4) + aspiration);
        double tract = glottal + aspirate * 0.5;
        if (nasal) tract = nasalZero.run(nasalPole.run(tract));
        double y = tract;
        for (int f = 0; f < 5; ++f) y = formant[f].run(y);
        double fric = noiseLevel > 1e-5 && noiseHz > 0 ? noiseBand2.run(noiseBand.run(white)) * noiseLevel * 3.0 : 0.0;
        rendered[(size_t)i] = y + fric;
        (void)period;
    }
    // 3. Level: the peak at voice->level (≤ −1 dBFS).
    double peak = 0;
    for (double v : rendered) peak = std::max(peak, std::fabs(v));
    double level = std::min(-1.0, voice->level < 0 ? (double)voice->level : -3.0);
    double gain = peak > 0 ? std::pow(10.0, level / 20.0) / peak : 0.0;
    for (int i = 0; i < frames; ++i) out[i] = (float)(rendered[(size_t)i] * gain);
    return frames;
}

} // extern "C"
