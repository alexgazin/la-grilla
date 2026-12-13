// 60 · Voice 2.0 (group G, architect B1 `singing_synth_test`): the guide singer. Pitch of sustained vowels
// (median ≤ 5 cents), vowel F1/F2 by LPC against the preset table (±10 %), the vowel lands on the note's tick
// (±10 ms), onset consonants lead by 40–120 ms, peak ≤ −1 dBFS, melisma holds the voice, byte-identical renders.
// 66 · A singer, not a vowel machine: vibrato only on long notes and only 250–400 ms in, at a wandering 5–6.5 Hz;
// legato glides that prepare and overshoot; brighter when louder; a decay at phrase ends; a breath only after a long
// rest and never on the beat; no NaN or clipping anywhere.
#include "GrillaSing.h"

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstdio>
#include <cstring>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kRate = 16000;
int failures = 0;

void check(bool ok, const char *what) {
    std::printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) ++failures;
}

std::vector<float> render(const std::vector<LGSingNote> &notes, const std::vector<LGSingPhone> &phones, int preset, uint32_t seed = 7,
                          float vibrato = 0.01f, float vibratoHz = 5.0f, float breath = 0.0f) {
    LGSingVoice voice{preset, -3.0f, breath, vibrato, vibratoHz, seed};
    std::vector<float> out((size_t)(kRate * 6));
    int n = lg_sing_render(&voice, notes.data(), (int)notes.size(), phones.data(), (int)phones.size(), kRate, out.data(), (int)out.size());
    out.resize(n > 0 ? (size_t)n : 0);
    return out;
}

/// f0 by normalised autocorrelation on a 40 ms frame.
double pitch(const std::vector<float> &x, size_t start) {
    const int window = 640;
    auto corr = [&](int l) { double num = 0, a = 0, b = 0; for (int i = 0; i < window; ++i) { double u = x[start + i], v = x[start + i + l]; num += u * v; a += u * u; b += v * v; } return num / std::sqrt(a * b + 1e-12); };
    std::vector<double> r(401, 0.0);
    double best = 0;
    for (int l = 20; l <= 400; ++l) { r[(size_t)l] = corr(l); best = std::max(best, r[(size_t)l]); }
    // The first local peak near the best one is the period (later peaks are its multiples).
    int lag = 0;
    for (int l = 21; l < 400 && !lag; ++l) if (r[(size_t)l] >= 0.9 * best && r[(size_t)l] >= r[(size_t)l - 1] && r[(size_t)l] >= r[(size_t)l + 1]) lag = l;
    double y0 = corr(lag - 1), y1 = corr(lag), y2 = corr(lag + 1);
    double shift = 0.5 * (y0 - y2) / (y0 - 2 * y1 + y2);
    return kRate / (lag + shift);
}

/// F1, F2 by LPC (order 18 at 16 kHz, autocorrelation method) and polynomial roots.
void formants(const std::vector<float> &x, size_t start, size_t length, double &f1, double &f2) {
    std::vector<double> w(length);
    for (size_t i = 0; i < length; ++i) {
        double pre = x[start + i] - 0.97 * x[start + i - 1];
        w[i] = pre * (0.54 - 0.46 * std::cos(2 * kPi * i / (length - 1)));
    }
    const int order = 18;
    std::vector<double> r(order + 1, 0.0);
    for (int k = 0; k <= order; ++k) for (size_t i = (size_t)k; i < length; ++i) r[k] += w[i] * w[i - k];
    std::vector<double> a(order + 1, 0.0), tmp(order + 1);
    a[0] = 1; double e = r[0];
    for (int i = 1; i <= order; ++i) {
        double acc = r[i];
        for (int j = 1; j < i; ++j) acc += a[j] * r[i - j];
        double k = -acc / e;
        tmp = a;
        for (int j = 1; j < i; ++j) a[j] = tmp[j] + k * tmp[i - j];
        a[i] = k;
        e *= (1 - k * k);
    }
    // Durand–Kerner roots of z^18 + a1 z^17 + … + a18.
    std::vector<std::complex<double>> roots(order);
    for (int i = 0; i < order; ++i) roots[i] = std::polar(0.9, 2 * kPi * (i + 0.25) / order);
    for (int iter = 0; iter < 500; ++iter) {
        for (int i = 0; i < order; ++i) {
            std::complex<double> num = 1.0;
            for (int j = 1; j <= order; ++j) num = num * roots[i] + a[j];
            std::complex<double> den = 1.0;
            for (int j = 0; j < order; ++j) if (j != i) den *= roots[i] - roots[j];
            roots[i] -= num / den;
        }
    }
    std::vector<double> found;
    for (auto z : roots) {
        if (z.imag() <= 0) continue;
        double f = std::arg(z) * kRate / (2 * kPi), bw = -std::log(std::abs(z)) * kRate / kPi;
        if (f > 180 && bw < 400) found.push_back(f);
    }
    std::sort(found.begin(), found.end());
    f1 = found.size() > 0 ? found[0] : 0;
    f2 = found.size() > 1 ? found[1] : 0;
}

/// RMS of a one-pole low-passed copy over 5 ms hops (the voicing envelope).
std::vector<double> envelope(const std::vector<float> &x, double cutoff, bool high) {
    double a = std::exp(-2 * kPi * cutoff / kRate), y = 0;
    std::vector<double> filtered(x.size());
    for (size_t i = 0; i < x.size(); ++i) { y = (1 - a) * x[i] + a * y; filtered[i] = high ? x[i] - y : y; }
    std::vector<double> env;
    for (size_t i = 0; i + 80 <= x.size(); i += 80) {
        double s = 0; for (size_t k = 0; k < 80; ++k) s += filtered[i + k] * filtered[i + k];
        env.push_back(std::sqrt(s / 80));
    }
    return env;
}

/// Cents of `hz` against MIDI `note`.
double cents(double hz, double note) { return 1200 * std::log2(hz / (440.0 * std::pow(2.0, (note - 69) / 12.0))); }

/// The pitch line (cents against `note`) every 5 ms over [from, to).
std::vector<double> pitchLine(const std::vector<float> &x, double from, double to, double note) {
    std::vector<double> line;
    for (double t = from; t < to && (size_t)(t * kRate) + 1100 < x.size(); t += 0.005) line.push_back(cents(pitch(x, (size_t)(t * kRate)), note));
    return line;
}

/// RMS of the line around its mean (cents).
double wobble(const std::vector<double> &line) {
    if (line.empty()) return 0;
    double mean = 0; for (double v : line) mean += v; mean /= line.size();
    double s = 0; for (double v : line) s += (v - mean) * (v - mean);
    return std::sqrt(s / line.size());
}

double rms(const std::vector<float> &x, double from, double to) {
    size_t a = (size_t)std::max(0.0, from * kRate), b = std::min(x.size(), (size_t)(to * kRate));
    double s = 0; for (size_t i = a; i < b; ++i) s += (double)x[i] * x[i];
    return b > a ? std::sqrt(s / (b - a)) : 0;
}

double db(double ratio) { return 20 * std::log10(std::max(ratio, 1e-12)); }

/// Energy in [lo, hi) Hz over [from, from + 0.4 s) (a Hann-windowed DFT, 2.5 Hz bins).
double band(const std::vector<float> &x, double from, double lo, double hi) {
    size_t a = (size_t)(from * kRate), n = (size_t)(0.4 * kRate);
    double e = 0;
    for (double f = lo; f < hi; f += 2.5) {
        double re = 0, im = 0;
        for (size_t i = 0; i < n; ++i) {
            double v = x[a + i] * (0.5 - 0.5 * std::cos(2 * kPi * i / n));
            re += v * std::cos(2 * kPi * f * i / kRate); im += v * std::sin(2 * kPi * f * i / kRate);
        }
        e += re * re + im * im;
    }
    return e;
}

/// How periodic the sound over 2 kHz is (normalised autocorrelation at the period): breath noise lowers it.
double periodicity(const std::vector<float> &x, double from, double hz) {
    double a = std::exp(-2 * kPi * 2000 / kRate), y = 0;
    std::vector<double> high(x.size());
    for (size_t i = 0; i < x.size(); ++i) { y = (1 - a) * x[i] + a * y; high[i] = x[i] - y; }
    size_t start = (size_t)(from * kRate), n = (size_t)(0.3 * kRate);
    double best = 0;
    for (int lag = (int)(kRate / hz) - 3; lag <= (int)(kRate / hz) + 3; ++lag) {
        double num = 0, p = 0, q = 0;
        for (size_t i = start; i < start + n; ++i) { num += high[i] * high[i + lag]; p += high[i] * high[i]; q += high[i + lag] * high[i + lag]; }
        best = std::max(best, num / std::sqrt(p * q + 1e-18));
    }
    return best;
}

} // namespace

int main() {
    check(lg_sing_version() >= 1, "the synth has a version for the cache key");
    // Pitch: sustained "а" on five notes, low and high voices.
    {
        std::vector<double> errors;
        int midi[] = {45, 52, 57, 64, 69, 74};
        for (int note : midi) {
            int preset = note >= 60 ? 2 : 0;
            std::vector<LGSingPhone> phones = {{LG_PH_A, 0, LG_SING_NUCLEUS}};
            std::vector<LGSingNote> notes = {{0.2, 1.2, (float)note, 0.9f, 0, 0, 1}};
            auto x = render(notes, phones, preset);
            for (double t = 0.45; t < 1.25; t += 0.05) {
                double hz = pitch(x, (size_t)(t * kRate));
                double target = 440.0 * std::pow(2.0, (note - 69) / 12.0);
                errors.push_back(std::fabs(1200 * std::log2(hz / target)));
            }
        }
        std::sort(errors.begin(), errors.end());
        double median = errors[errors.size() / 2];
        std::printf("     pitch error median %.2f cents, max %.2f\n", median, errors.back());
        check(median <= 5.0, "sustained vowels: pitch error median ≤ 5 cents");
    }
    // Vowels: F1 and F2 within 10 % of the table (low voice at 110 Hz).
    {
        int vowels[] = {LG_PH_A, LG_PH_E, LG_PH_I, LG_PH_O, LG_PH_U};
        const char *names[] = {"a", "e", "i", "o", "u"};
        bool all = true;
        for (int v = 0; v < 5; ++v) {
            std::vector<LGSingPhone> phones = {{vowels[v], 0, LG_SING_NUCLEUS}};
            std::vector<LGSingNote> notes = {{0.2, 1.0, 45.0f, 0.9f, 0, 0, 1}};
            auto x = render(notes, phones, 0);
            double f1 = 0, f2 = 0;
            formants(x, (size_t)(0.6 * kRate), 800, f1, f2);
            float table[3] = {};
            lg_sing_vowel_formants(0, vowels[v], table);
            double e1 = std::fabs(f1 - table[0]) / table[0], e2 = std::fabs(f2 - table[1]) / table[1];
            std::printf("     /%s/ F1 %.0f (table %.0f) F2 %.0f (table %.0f)\n", names[v], f1, table[0], f2, table[1]);
            all = all && e1 <= 0.10 && e2 <= 0.10;
        }
        check(all, "vowel F1/F2 within 10 % of the preset table");
    }
    // Timing: the vowel lands on the tick; "с" frication leads it by 40–120 ms.
    {
        std::vector<LGSingPhone> phones = {{LG_PH_S, 0, LG_SING_ONSET}, {LG_PH_A, 0, LG_SING_NUCLEUS},
                                           {LG_PH_S, 0, LG_SING_ONSET}, {LG_PH_A, 0, LG_SING_NUCLEUS}};
        std::vector<LGSingNote> notes = {{0.5, 0.5, 50.0f, 0.9f, 0, 0, 2}, {1.5, 0.5, 52.0f, 0.9f, 0, 2, 2}};
        auto x = render(notes, phones, 0);
        auto voicing = envelope(x, 600, false);
        double plateau = 0; for (size_t i = 160; i < 190; ++i) plateau = std::max(plateau, voicing[i]);
        double onset = 0;
        for (size_t i = 60; i < voicing.size(); ++i) if (voicing[i] >= 0.5 * plateau) { onset = i * 0.005; break; }
        std::printf("     vowel onset %.1f ms after the tick\n", (onset - 0.5) * 1000);
        check(std::fabs(onset - 0.5) <= 0.010 + 0.005, "the vowel lands on the note's tick (±10 ms, 5 ms frames)");
        auto hiss = envelope(x, 3000, true);
        double peak = 0; for (size_t i = 250; i < 300; ++i) peak = std::max(peak, hiss[i]);
        double start = 0;
        for (size_t i = 240; i < hiss.size(); ++i) if (hiss[i] >= 0.3 * peak) { start = i * 0.005; break; }
        double lead = 1.5 - start;
        std::printf("     \"с\" starts %.0f ms before its tick\n", lead * 1000);
        check(lead >= 0.035 && lead <= 0.125, "an onset consonant leads its note by 40–120 ms");
        float top = 0; for (float v : x) top = std::max(top, std::fabs(v));
        check(top <= std::pow(10.0f, -1.0f / 20.0f) + 1e-6f, "peak ≤ −1 dBFS");
        auto again = render(notes, phones, 0);
        check(again.size() == x.size() && std::memcmp(again.data(), x.data(), x.size() * sizeof(float)) == 0, "byte-identical renders");
        auto other = render(notes, phones, 0, 8);
        check(other.size() == x.size() && std::memcmp(other.data(), x.data(), x.size() * sizeof(float)) != 0, "another seed changes jitter and breath");
    }
    // Melisma: the vowel holds through the next note with no gap.
    {
        std::vector<LGSingPhone> phones = {{LG_PH_L, 0, LG_SING_ONSET}, {LG_PH_A, 0, LG_SING_NUCLEUS}};
        std::vector<LGSingNote> notes = {{0.3, 0.4, 55.0f, 0.9f, 0, 0, 2}, {0.7, 0.4, 57.0f, 0.9f, 0, 2, 0}};
        auto x = render(notes, phones, 2);
        auto voicing = envelope(x, 900, false);
        double plateau = 0; for (size_t i = 100; i < 130; ++i) plateau = std::max(plateau, voicing[i]);
        double boundary = 1e9; for (size_t i = 135; i < 146; ++i) boundary = std::min(boundary, voicing[i]);
        check(boundary >= 0.5 * plateau, "a melisma holds the voice across the note change");
        double hz = pitch(x, (size_t)(0.95 * kRate));
        check(std::fabs(1200 * std::log2(hz / (440.0 * std::pow(2.0, (57 - 69) / 12.0)))) < 15, "the held vowel moves to the new pitch");
    }
    // 66 · Vibrato: none on short notes, none in a long note's first 250 ms, then 5–6.5 Hz with a rate that wanders.
    {
        std::vector<LGSingPhone> phones = {{LG_PH_A, 0, LG_SING_NUCLEUS}};
        std::vector<LGSingNote> notes = {{0.2, 2.4, 57.0f, 0.8f, 0, 0, 1}};
        auto x = render(notes, phones, 0, 7, 25.0f, 5.8f);
        double early = wobble(pitchLine(x, 0.2 + 0.03, 0.2 + 0.22, 57));
        auto late = pitchLine(x, 0.2 + 0.8, 0.2 + 2.2, 57);
        double depth = wobble(late);
        // Rate from the upward zero crossings of the line around its running mean (125 ms).
        std::vector<double> crossings;
        auto centred = [&](size_t i) { double mean = 0; for (size_t k = i - 12; k <= i + 12; ++k) mean += late[k]; return late[i] - mean / 25; };
        for (size_t i = 12; i + 13 < late.size(); ++i) {
            double a = centred(i), b = centred(i + 1);
            if (a < 0 && b >= 0) crossings.push_back((i + a / (a - b)) * 0.005);
        }
        double rate = crossings.size() >= 2 ? (crossings.size() - 1) / (crossings.back() - crossings.front()) : 0;
        double shortest = 1e9, longest = 0;
        for (size_t i = 1; i < crossings.size(); ++i) { shortest = std::min(shortest, crossings[i] - crossings[i - 1]); longest = std::max(longest, crossings[i] - crossings[i - 1]); }
        std::printf("     long note: wobble %.1f cents in its first 250 ms, %.1f cents later at %.2f Hz (cycles %.0f–%.0f ms)\n", early, depth, rate, shortest * 1000, longest * 1000);
        check(early <= 4.0, "no vibrato in a long note's first 250 ms");
        check(depth >= 10.0, "a long note has vibrato");
        check(rate >= 4.9 && rate <= 6.6, "vibrato at 5–6.5 Hz");
        check(longest - shortest >= 0.006, "the vibrato rate wanders");
        // Short notes ("la" on one pitch, 300 ms apart, legato): no vibrato.
        std::vector<LGSingPhone> la;
        std::vector<LGSingNote> run;
        for (int i = 0; i < 6; ++i) {
            la.push_back({LG_PH_L, 0, LG_SING_ONSET}); la.push_back({LG_PH_A, 0, LG_SING_NUCLEUS});
            run.push_back({0.3 + 0.3 * i, 0.24, 57.0f, 0.8f, 0, 2 * i, 2});
        }
        auto y = render(run, la, 0, 7, 25.0f, 5.8f);
        double most = 0;
        for (int i = 0; i < 6; ++i) most = std::max(most, wobble(pitchLine(y, 0.3 + 0.3 * i + 0.03, 0.3 + 0.3 * i + 0.2, 57)));
        std::printf("     short notes: wobble at most %.1f cents\n", most);
        check(most <= 4.0, "no vibrato on short notes");
        check(depth >= 3 * most, "the long note's vibrato stands out over the short notes' steadiness");
        auto other = render(notes, phones, 0, 8, 25.0f, 5.8f);
        check(other.size() == x.size() && std::memcmp(other.data(), x.data(), x.size() * sizeof(float)) != 0, "another seed sings another vibrato");
    }
    // 66 · Legato: the pitch prepares (dips away) before the change, overshoots after it, then settles.
    {
        std::vector<LGSingPhone> phones = {{LG_PH_A, 0, LG_SING_NUCLEUS}};
        std::vector<LGSingNote> notes = {{0.2, 0.6, 57.0f, 0.8f, 0, 0, 1}, {0.8, 0.7, 62.0f, 0.8f, 0, 1, 0}};
        auto x = render(notes, phones, 0);
        auto before = pitchLine(x, 0.8 - 0.25, 0.8 - 0.04, 57), after = pitchLine(x, 0.8 + 0.02, 0.8 + 0.25, 62);
        double dip = *std::min_element(before.begin(), before.end()), over = *std::max_element(after.begin(), after.end());
        double settled = 0; for (double v : pitchLine(x, 1.2, 1.3, 62)) settled = std::max(settled, std::fabs(v));
        std::printf("     legato up a fourth: preparation %.1f cents, overshoot %+.1f cents, settled within %.1f\n", dip, over, settled);
        check(dip <= -2.0 && dip >= -15.0, "a legato change prepares with a small dip");
        check(over >= 6.0 && over <= 30.0, "a legato change overshoots a little");
        check(settled <= 6.0, "then the note settles");
    }
    // 66 · Brighter when louder (the source's tilt: presence and air over 2.5 kHz against the body of the voice),
    // breathier when softer (with the guide's own breath setting); and the vowels reach past 5 kHz (the five-formant
    // cascade alone stopped them at 4 kHz).
    {
        std::vector<LGSingPhone> phones = {{LG_PH_A, 0, LG_SING_NUCLEUS}};
        struct Tone { double presence, air, periodic; };
        auto tone = [&](float velocity) {
            auto x = render({{0.2, 1.4, 50.0f, velocity, 0, 0, 1}}, phones, 0);
            auto breathy = render({{0.2, 1.4, 50.0f, velocity, 0, 0, 1}}, phones, 0, 7, 0.01f, 5.0f, 0.05f);
            double body = band(x, 0.6, 50, 1000);
            return Tone{10 * std::log10(band(x, 0.6, 2500, 5000) / body), 10 * std::log10(band(x, 0.6, 5000, 7900) / body), periodicity(breathy, 0.6, 146.83)};
        };
        Tone soft = tone(0.3f), loud = tone(1.0f);
        std::printf("     2.5–5 kHz / 5–8 kHz against under 1 kHz: soft %.1f / %.1f dB, loud %.1f / %.1f dB; periodicity over 2 kHz soft %.2f, loud %.2f\n",
                    soft.presence, soft.air, loud.presence, loud.air, soft.periodic, loud.periodic);
        check(loud.presence >= soft.presence + 4.0 && loud.air >= soft.air + 4.0, "a loud note is brighter than a soft one");
        check(soft.air >= -55.0, "the vowel has air over 5 kHz");
        check(soft.periodic < loud.periodic - 0.03, "a soft note is breathier");
    }
    // 66 · A phrase's last note decays gently instead of stopping.
    {
        std::vector<LGSingPhone> phones = {{LG_PH_A, 0, LG_SING_NUCLEUS}};
        auto x = render({{0.2, 1.0, 50.0f, 0.8f, 0, 0, 1}}, phones, 0);
        double middle = rms(x, 0.6, 0.8), last = rms(x, 1.2 - 0.05, 1.2), after = rms(x, 1.2 + 0.01, 1.2 + 0.03);
        std::printf("     phrase end: last 50 ms %.1f dB, 10–30 ms after %.1f dB against the middle\n", db(last / middle), db(after / middle));
        check(db(last / middle) <= -4.0, "the last note fades at the phrase end");
        check(db(after / middle) >= -40.0 && db(after / middle) <= db(last / middle), "and rings out briefly");
    }
    // 66 · A breath before a phrase after a long rest, quiet and before the consonant; none in a short rest.
    {
        std::vector<LGSingPhone> phones;
        for (int i = 0; i < 3; ++i) { phones.push_back({LG_PH_L, 0, LG_SING_ONSET}); phones.push_back({LG_PH_A, 0, LG_SING_NUCLEUS}); }
        // A short rest (200 ms before the "l") ahead of the second note, a long one (640 ms) ahead of the third.
        std::vector<LGSingNote> notes = {{0.2, 0.5, 55.0f, 0.8f, 0, 0, 2}, {0.96, 0.5, 57.0f, 0.8f, 0, 2, 2}, {2.1, 0.5, 55.0f, 0.8f, 0, 4, 2}};
        auto x = render(notes, phones, 0);
        double onset2 = 0.96 - 0.06, onset3 = 2.1 - 0.06, voice = rms(x, 2.2, 2.45);
        double breath = rms(x, onset3 - 0.3, onset3 - 0.05), gap = rms(x, onset3 - 0.035, onset3 - 0.005), shortRest = rms(x, onset2 - 0.08, onset2 - 0.01);
        std::printf("     breath %.1f dB under the voice; the 30 ms before the consonant %.1f dB; a short rest %.1f dB\n", db(breath / voice), db(gap / voice), db(shortRest / voice));
        check(db(breath / voice) >= -42.0 && db(breath / voice) <= -22.0, "a quiet breath after a long rest");
        check(gap <= 0.3 * breath, "the breath ends before the consonant (never on the beat)");
        check(shortRest <= 0.1 * breath, "no breath in a short rest");
        auto again = render(notes, phones, 0);
        check(again.size() == x.size() && std::memcmp(again.data(), x.data(), x.size() * sizeof(float)) == 0, "breaths render byte-identically");
    }
    // 66 · No NaN, no clipping: extreme pitches, bends, velocities and every phone, at every rate and preset.
    {
        std::vector<LGSingPhone> phones;
        std::vector<LGSingNote> notes;
        double t = 0.2;
        for (int i = 0; i < 40; ++i) {
            int first = (int)phones.size();
            phones.push_back({LG_PH_P + (i % (LG_PH_COUNT - LG_PH_P)), i % 2, LG_SING_ONSET});
            phones.push_back({LG_PH_A + (i % 13), 0, LG_SING_NUCLEUS});
            if (i % 3 == 0) phones.push_back({LG_PH_P + ((i * 7) % (LG_PH_COUNT - LG_PH_P)), 0, LG_SING_CODA});
            double length = 0.05 + 0.6 * ((i * 37) % 11) / 10.0;
            notes.push_back({t, length, (float)(36 + (i * 13) % 49), (float)(((i * 5) % 11) / 10.0), (float)((i % 5) * 60 - 120), first, (int)phones.size() - first});
            t += length + ((i % 4 == 0) ? 0.5 : 0.0);
        }
        bool clean = true;
        for (double rate : {8000.0, 16000.0, 44100.0, 48000.0, 96000.0}) {
            for (int preset = 0; preset < 4; ++preset) {
                LGSingVoice voice{preset, -1.0f, 1.0f, 60.0f, 7.0f, 99};
                std::vector<float> out((size_t)(rate * (t + 1)));
                int n = lg_sing_render(&voice, notes.data(), (int)notes.size(), phones.data(), (int)phones.size(), rate, out.data(), (int)out.size());
                if (n <= 0) { clean = false; continue; }
                for (int i = 0; i < n; ++i) if (!std::isfinite(out[(size_t)i]) || std::fabs(out[(size_t)i]) > std::pow(10.0f, -1.0f / 20.0f) + 1e-6f) clean = false;
            }
        }
        check(clean, "no NaN and no clipping at any rate or preset");
    }
    // Bad input is refused.
    {
        LGSingVoice voice{0, -3, 0, 0, 0, 1};
        LGSingNote note{0.1, 0.5, 60, 1, 0, 0, 2};
        LGSingPhone phone{LG_PH_A, 0, LG_SING_NUCLEUS};
        float out[100];
        check(lg_sing_render(&voice, &note, 1, &phone, 1, kRate, out, 100) == -1, "a note past the phones is refused");
        LGSingNote bad{0.1, NAN, 60, 1, 0, 0, 1};
        check(lg_sing_render(&voice, &bad, 1, &phone, 1, kRate, out, 100) == -1, "a note of no length is refused");
        LGSingPhone syllable[] = {{LG_PH_S, 0, LG_SING_ONSET}, {LG_PH_T, 0, LG_SING_ONSET}, {LG_PH_A, 0, LG_SING_NUCLEUS}};
        check(std::fabs(lg_sing_onset_lead(syllable, 3) - 0.12) < 1e-9 && std::fabs(lg_sing_onset_lead(syllable + 1, 2) - 0.07) < 1e-9 &&
              lg_sing_onset_lead(syllable + 2, 1) == 0, "the onset lead callers leave room for");
    }
    if (failures) { std::printf("singing_synth_test: %d failures\n", failures); return 1; }
    std::printf("singing_synth_test passed\n");
    return 0;
}
