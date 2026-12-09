// 60 · Voice 2.0 (group G, architect B1 `singing_synth_test`): the guide singer. Pitch of sustained vowels
// (median ≤ 5 cents), vowel F1/F2 by LPC against the preset table (±10 %), the vowel lands on the note's tick
// (±10 ms), onset consonants lead by 40–120 ms, peak ≤ −1 dBFS, melisma holds the voice, byte-identical renders.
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
                          float vibrato = 0.01f) {
    LGSingVoice voice{preset, -3.0f, 0.0f, vibrato, 5.0f, seed};
    std::vector<float> out((size_t)(kRate * 4));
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
    // Bad input is refused.
    {
        LGSingVoice voice{0, -3, 0, 0, 0, 1};
        LGSingNote note{0.1, 0.5, 60, 1, 0, 0, 2};
        LGSingPhone phone{LG_PH_A, 0, LG_SING_NUCLEUS};
        float out[100];
        check(lg_sing_render(&voice, &note, 1, &phone, 1, kRate, out, 100) == -1, "a note past the phones is refused");
    }
    if (failures) { std::printf("singing_synth_test: %d failures\n", failures); return 1; }
    std::printf("singing_synth_test passed\n");
    return 0;
}
