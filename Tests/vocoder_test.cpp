// 60 · Vocoder and talkbox insert (architect A11.8, C1b; DSP and lg_audio_vocoder by group K).
// - Off (NULL or disabled) is byte for byte the lane without it; on changes it.
// - The carrier plays the source track's notes (within 5 cents, and it follows them), the chord tones of
//   lg_tune_chords, or a fixed note; the carrier alone is never heard (a silent voice gives silence).
// - The band envelopes follow the voice: the output's level tracks the modulator's (correlation >= 0.9).
// - Talkbox: the voice's formants land on the carrier (F1/F2 within 10 %), and move with the vowel.
// - Sibilance: the high-passed voice passes while it is unvoiced.
// - Rendering never allocates.
#include "GrillaKernel.h"
#include <algorithm>
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <vector>

static bool counting = false;
static std::atomic<unsigned> allocations{0};
[[gnu::noinline]] void *operator new(std::size_t size) { if (counting) allocations++; if (void *p = std::malloc(size ? size : 1)) return p; throw std::bad_alloc(); }
[[gnu::noinline]] void *operator new[](std::size_t size) { return ::operator new(size); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

namespace {
constexpr double Rate = 48000, Pi = 3.14159265358979323846;
uint32_t noiseState = 0x2545F491u;
double noise() { noiseState ^= noiseState << 13; noiseState ^= noiseState >> 17; noiseState ^= noiseState << 5; return double(noiseState) / 2147483648.0 - 1; }

LGVocoder vocoder(int mode, int carrier, int fixedPitch = 48) {
    LGVocoder v{}; v.enabled = 1; v.mode = mode; v.bands = 16; v.carrier = carrier; v.sourceTrack = 0; v.fixedPitch = fixedPitch; v.wave = 0;
    v.formantShift = 0; v.sibilance = 0; v.mix = 1; v.attackMs = 5; v.releaseMs = 30;
    return v;
}
// The left output of a voice (`modulator`, lane 0) through the lane's vocoder; `notes` on track 0 are
// played silently (the track at -61 dB still drives the carrier).
std::vector<float> run(const std::vector<float> &modulator, const LGVocoder *v, const std::vector<LGNote> &notes = {}, const std::vector<LGTuneChord> &chords = {}, int frames = 48000 * 2) {
    LGKernel *k = lg_create(Rate);
    assert(lg_submit(k, notes.data(), int(notes.size()), 120, 0, 15360, 0, 1));
    lg_mix(k, 0, -61, 0, 1);
    if (!chords.empty()) assert(lg_tune_chords(k, chords.data(), int(chords.size()), 1) == 1);
    LGAudioBuffer *buffer = lg_audio_create(modulator.data(), int32_t(modulator.size()), 48000);
    LGAudioClip2 clip{}; clip.startTick = 0; clip.endTick = 3840.0 * double(modulator.size()) / 96000;
    LGAudioLane lane{}; lane.audible = 1;
    assert(lg_audio_submit2(k, &clip, &buffer, nullptr, 1, &lane, 1) == 1);
    lg_audio_release(buffer);
    if (v) assert(lg_audio_vocoder(k, 0, v) == 1);
    lg_seek(k, 0); lg_play(k, 1);
    std::vector<float> l(size_t(frames) + 256), r(size_t(frames) + 256);
    for (int at = 0; at < frames; at += 256) { counting = true; lg_render(k, l.data() + at, r.data() + at, 256); counting = false; }
    lg_destroy(k);
    l.resize(size_t(frames));
    return l;
}
// The fundamental by autocorrelation (lags of 2.5...10 ms), refined by a parabola.
double pitch(const std::vector<float> &x, size_t from, size_t count) {
    int best = 0; double bestValue = -1e9;
    std::vector<double> values(481, 0);
    for (int lag = 120; lag <= 480; lag++) {
        double sum = 0, energy = 1e-12;
        for (size_t i = from; i < from + count; i++) { sum += double(x[i]) * x[i + size_t(lag)]; energy += double(x[i + size_t(lag)]) * x[i + size_t(lag)]; }
        values[size_t(lag)] = sum / std::sqrt(energy);
        if (values[size_t(lag)] > bestValue) { bestValue = values[size_t(lag)]; best = lag; }
    }
    // The shortest lag close to the best one (the fundamental, not a multiple).
    for (int lag = 120; lag < best; lag++) if (values[size_t(lag)] > 0.9 * bestValue && values[size_t(lag)] >= values[size_t(lag - 1)] && values[size_t(lag)] >= values[size_t(lag + 1)]) { best = lag; break; }
    const double a = values[size_t(best - 1)], b = values[size_t(best)], c = values[size_t(best + 1)];
    return Rate / (best + 0.5 * (a - c) / (a - 2 * b + c));
}
double cents(double hz, int midi) { return 1200 * std::log2(hz / (440 * std::pow(2.0, (midi - 69) / 12.0))); }
double band(const std::vector<float> &x, size_t from, size_t count, double hz) {
    double re = 0, im = 0; for (size_t i = from; i < from + count; i++) { re += x[i] * std::cos(2 * Pi * hz * double(i) / Rate); im += x[i] * std::sin(2 * Pi * hz * double(i) / Rate); }
    return std::hypot(re, im) / double(count);
}
// Formant peaks (Hz): input[from ..< from + count] averaged down to 8 kHz, pre-emphasised, LPC order 10.
std::vector<double> formants(const std::vector<float> &input, size_t from, size_t count) {
    constexpr int order = 10;
    constexpr double low = 8000;
    std::vector<double> x;
    double last = 0;
    for (size_t i = from; i + 6 <= from + count; i += 6) {
        double s = 0; for (size_t j = i; j < i + 6; j++) s += input[j];
        s /= 6; x.push_back(s - 0.9 * last); last = s;
    }
    const size_t n = x.size();
    std::vector<double> r(order + 1, 0), a(order + 1, 0), previous;
    for (size_t i = 0; i < n; i++) x[i] *= 0.54 - 0.46 * std::cos(2 * Pi * double(i) / double(n - 1));
    for (int lag = 0; lag <= order; lag++) for (size_t i = size_t(lag); i < n; i++) r[size_t(lag)] += x[i] * x[i - size_t(lag)];
    double error = r[0] * (1 + 1e-9); a[0] = 1;
    for (int m = 1; m <= order; m++) {
        double acc = r[size_t(m)]; for (int j = 1; j < m; j++) acc += a[size_t(j)] * r[size_t(m - j)];
        const double k = -acc / error; previous = a;
        for (int j = 1; j < m; j++) a[size_t(j)] = previous[size_t(j)] + k * previous[size_t(m - j)];
        a[size_t(m)] = k; error *= 1 - k * k;
    }
    std::vector<double> envelope, hz;
    for (double f = 150; f <= 3500; f += 10) {
        double re = 0, im = 0; for (int j = 0; j <= order; j++) { re += a[size_t(j)] * std::cos(2 * Pi * f * j / low); im -= a[size_t(j)] * std::sin(2 * Pi * f * j / low); }
        envelope.push_back(-10 * std::log10(re * re + im * im)); hz.push_back(f);
    }
    std::vector<double> peaks;
    for (size_t i = 1; i + 1 < envelope.size(); i++) if (envelope[i] > envelope[i - 1] && envelope[i] >= envelope[i + 1]) peaks.push_back(hz[i]);
    return peaks;
}
// A sung vowel: a 110 Hz pulse train through two resonators.
std::vector<float> vowel(double f1, double f2, int frames = 48000 * 2) {
    std::vector<float> out(static_cast<size_t>(frames));
    const auto resonator = [](double hz, double bandwidth, double &y1, double &y2, double x) {
        const double r = std::exp(-Pi * bandwidth / Rate), c = 2 * r * std::cos(2 * Pi * hz / Rate);
        const double y = (1 - r) * x + c * y1 - r * r * y2; y2 = y1; y1 = y; return y;
    };
    double a1 = 0, a2 = 0, b1 = 0, b2 = 0;
    for (int i = 0; i < frames; i++) {
        const double pulse = i % 436 == 0 ? 1.0 : 0.0;
        const double y = resonator(f1, 80, a1, a2, pulse) + 0.5 * resonator(f2, 100, b1, b2, pulse);
        out[size_t(i)] = float(y * 3);
    }
    return out;
}
}

int main() {
    // A voice that is broadband noise: the vocoder's output then carries the carrier's pitch.
    std::vector<float> voice(48000 * 2);
    for (auto &v : voice) v = float(0.3 * noise());
    const auto dry = run(voice, nullptr);
    LGVocoder off{}; off.enabled = 0;
    assert(std::memcmp(dry.data(), run(voice, &off).data(), dry.size() * sizeof(float)) == 0);
    assert(std::memcmp(dry.data(), run(voice, nullptr).data(), dry.size() * sizeof(float)) == 0);

    // The carrier: a fixed note, the source track's notes (and it follows them), the chord tones.
    const auto fixedNote = vocoder(0, 2, 45);   // A2, 110 Hz
    const auto robot = run(voice, &fixedNote);
    assert(std::memcmp(dry.data(), robot.data(), dry.size() * sizeof(float)) != 0);
    const double fixedCents = cents(pitch(robot, 24000, 4800), 45);
    const auto follow = vocoder(0, 0);
    const std::vector<LGNote> notes = {{0, 960, 57, 100, 0, -1, 0}, {960, 960, 62, 100, 0, -1, 0}};   // A3 then D4, 0.5 s each
    const auto played = run(voice, &follow, notes);
    const double firstCents = cents(pitch(played, 6000, 9600), 57), secondCents = cents(pitch(played, 30000, 9600), 62);
    assert(std::fabs(fixedCents) <= 5 && std::fabs(firstCents) <= 5 && std::fabs(secondCents) <= 5);
    // No note, no carrier: silence (the carrier is never heard on its own).
    float after = 0; for (size_t i = 60000; i < 90000; i++) after = std::max(after, std::fabs(played[i]));
    assert(after < 1e-3f);
    const auto chord = vocoder(0, 1);
    const std::vector<LGTuneChord> cMajor = {{0, 3840, (1 << 0) | (1 << 4) | (1 << 7)}};
    const auto chorded = run(voice, &chord, {}, cMajor);
    // The chord's tones (their second harmonics, clear of the lowest band's edge) against the notes between.
    const double c4 = band(chorded, 24000, 48000, 261.63), e4 = band(chorded, 24000, 48000, 329.63), g4 = band(chorded, 24000, 48000, 392.0);
    const double d4 = band(chorded, 24000, 48000, 293.66), f4 = band(chorded, 24000, 48000, 349.23), a4 = band(chorded, 24000, 48000, 440.0);
    const double between = std::max({d4, f4, a4});
    assert(c4 > 4 * between && e4 > 4 * between && g4 > 4 * between);

    // The band envelopes follow the voice: a 3 Hz tremolo on the voice comes out as the output's level.
    std::vector<float> tremolo(voice.size());
    for (size_t i = 0; i < voice.size(); i++) tremolo[i] = float(voice[i] * (0.55 + 0.45 * std::sin(2 * Pi * 3 * double(i) / Rate)));
    const auto shaped = run(tremolo, &fixedNote);
    std::vector<double> in, out;
    for (size_t at = 12000; at + 480 <= 90000; at += 480) {
        double a = 0, b = 0; for (size_t i = at; i < at + 480; i++) { a += double(tremolo[i]) * tremolo[i]; b += double(shaped[i]) * shaped[i]; }
        in.push_back(std::sqrt(a)); out.push_back(std::sqrt(b));
    }
    double ma = 0, mb = 0; for (size_t i = 0; i < in.size(); i++) { ma += in[i]; mb += out[i]; } ma /= double(in.size()); mb /= double(in.size());
    double sab = 0, saa = 0, sbb = 0; for (size_t i = 0; i < in.size(); i++) { sab += (in[i] - ma) * (out[i] - mb); saa += (in[i] - ma) * (in[i] - ma); sbb += (out[i] - mb) * (out[i] - mb); }
    const double correlation = sab / std::sqrt(saa * sbb);
    assert(correlation >= 0.9);

    // Talkbox: the vowel's formants on a 65 Hz saw; /a/ and /i/ land in different places.
    const auto talk = vocoder(1, 2, 36);
    const auto a = run(vowel(700, 1200), &talk), i = run(vowel(300, 2300), &talk);
    const auto near = [](const std::vector<double> &peaks, double hz) { for (double p : peaks) if (std::fabs(p - hz) <= 0.1 * hz) return true; return false; };
    const auto aPeaks = formants(a, 48000, 24000), iPeaks = formants(i, 48000, 24000);
    // Within 10 % of the voice's own F1 and F2 (measured the same way).
    const auto aVoice = formants(vowel(700, 1200), 48000, 24000), iVoice = formants(vowel(300, 2300), 48000, 24000);
    assert(aVoice.size() >= 2 && iVoice.size() >= 2);
    assert(near(aPeaks, aVoice[0]) && near(aPeaks, aVoice[1]) && near(iPeaks, iVoice[0]) && near(iPeaks, iVoice[1]) && !near(iPeaks, aVoice[1]));
    double aLevel = 0; for (size_t n = 48000; n < 72000; n++) aLevel = std::max(aLevel, double(std::fabs(a[n])));
    assert(aLevel > 0.01 && aLevel < 0.98);

    // Sibilance: an unvoiced hiss passes high-passed when sibilance is on.
    std::vector<float> hiss(voice.size()); double h1 = 0;
    for (size_t n = 0; n < hiss.size(); n++) { const double x = 0.3 * noise(); hiss[n] = float(x - h1); h1 = x; }
    auto sibilant = fixedNote; sibilant.sibilance = 1;
    const auto without = run(hiss, &fixedNote), with = run(hiss, &sibilant);
    assert(band(with, 24000, 24000, 9000) > 4 * band(without, 24000, 24000, 9000));

    // Group G's knobs: brightness tilts the carrier, glide slides a new note from the last one, the warm
    // pad is accepted; out-of-range values are refused.
    auto bright = fixedNote, dark = fixedNote; bright.brightness = 1; dark.brightness = -1;
    const auto brighter = run(voice, &bright), darker = run(voice, &dark);
    const double highBright = band(brighter, 24000, 24000, 3520), highPlain = band(robot, 24000, 24000, 3520), highDark = band(darker, 24000, 24000, 3520);
    assert(highBright > 1.3 * highPlain && highDark < 0.77 * highPlain);
    auto gliding = follow; gliding.glideMs = 200;
    const auto glided = run(voice, &gliding, notes);
    // 30 ms after the change to D4 the glide is still on its way up from A3; by 0.4 s it has arrived.
    const double early = pitch(glided, 24000 + 1440, 2400), late = pitch(glided, 24000 + 19200, 4800);
    assert(cents(early, 62) < -100 && std::fabs(cents(late, 62)) <= 10);
    auto pad = fixedNote; pad.wave = 3;
    LGKernel *check = lg_create(Rate);
    assert(lg_audio_vocoder(check, 0, &pad) == 1);
    auto wrong = fixedNote; wrong.wave = 4; assert(lg_audio_vocoder(check, 0, &wrong) == 0);
    wrong = fixedNote; wrong.brightness = 1.5f; assert(lg_audio_vocoder(check, 0, &wrong) == 0);
    wrong = fixedNote; wrong.glideMs = 2000; assert(lg_audio_vocoder(check, 0, &wrong) == 0);
    lg_destroy(check);
    assert(allocations == 0);
    std::printf("vocoder: off = byte for byte; carrier %.2f / %.2f / %.2f cents from the fixed note and the source notes, chord tones present, silent without notes; envelope correlation %.3f; talkbox formants /a/ and /i/ within 10 %%; sibilance passes; brightness, glide and warm pad; 0 render allocations\n",
                fixedCents, firstCents, secondCents, correlation);
}
