// 60 · Voice 2.0 (group G, architect B1 `speech_front_test`, `speech_wake_test`): the front end without a model.
// Resampler pitch, level and alias rejection; VAD recall on speech-like bursts; false segments on music; isolated
// commands with the pauses around them; the optional enrolled wake word (MFCC + DTW).
#include "GrillaSpeech.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;
int failures = 0;

void check(bool ok, const char *what) {
    std::printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) ++failures;
}

uint32_t state = 12345;
float noise() { state = state * 1664525u + 1013904223u; return (float)((double)state / 4294967296.0 * 2.0 - 1.0); }

/// A vowel-like burst: a glottal-ish harmonic series at f0 with a syllable envelope and formant-ish tilt.
void voiced(std::vector<float> &out, double rate, double seconds, double f0, double level, double formant = 700) {
    size_t n = (size_t)(seconds * rate);
    double phase = 0;
    for (size_t i = 0; i < n; ++i) {
        double t = i / rate;
        double env = std::min(1.0, t / 0.03) * std::min(1.0, (seconds - t) / 0.05) * (0.75 + 0.25 * std::sin(2 * kPi * 4.0 * t));
        double f = f0 * (1.0 + 0.04 * std::sin(2 * kPi * 1.5 * t));
        phase += f / rate;
        double s = 0;
        for (int h = 1; h <= 20; ++h) {
            double fh = f * h;
            if (fh > rate / 2.2) break;
            double weight = 1.0 / (1.0 + std::pow((fh - formant) / 300.0, 2)) + 0.3 / h;
            s += weight * std::sin(2 * kPi * phase * h);
        }
        out.push_back((float)(level * 0.15 * s * env) + 0.0005f * noise());
    }
}

void quiet(std::vector<float> &out, double rate, double seconds) {
    for (size_t i = 0, n = (size_t)(seconds * rate); i < n; ++i) out.push_back(0.0005f * noise());
}

/// A band: sustained chords, bass and drum hits, steady level.
void music(std::vector<float> &out, double rate, double seconds) {
    size_t n = (size_t)(seconds * rate);
    const double chords[4][3] = {{261.6, 329.6, 392.0}, {220.0, 261.6, 329.6}, {174.6, 220.0, 261.6}, {196.0, 246.9, 293.7}};
    for (size_t i = 0; i < n; ++i) {
        double t = i / rate;
        int bar = (int)(t / 2.0) % 4;
        double inBar = std::fmod(t, 2.0), beat = std::fmod(t, 0.5);
        double s = 0;
        for (double f : chords[bar]) s += 0.05 * std::sin(2 * kPi * f * t) * std::exp(-inBar * 0.5);
        s += 0.12 * std::sin(2 * kPi * chords[bar][0] / 2 * t);
        if (std::fmod(t, 1.0) < 0.15) s += 0.4 * std::sin(2 * kPi * (50 + 60 * std::exp(-beat * 30)) * beat) * std::exp(-beat * 12);
        if (std::fmod(t + 0.5, 1.0) < 0.12) s += 0.2 * noise() * std::exp(-std::fmod(t + 0.5, 1.0) * 20);
        s += 0.03 * noise() * std::exp(-std::fmod(t, 0.25) * 40);
        out.push_back((float)s);
    }
}

std::vector<LGSpeechSegment> run(const std::vector<float> &signal, double rate, LGSpeechFront **keep = nullptr) {
    LGSpeechFront *front = lg_front_create(rate, 120);
    for (size_t i = 0; i < signal.size(); i += 512) lg_front_push(front, signal.data() + i, nullptr, (int)std::min<size_t>(512, signal.size() - i));
    std::vector<LGSpeechSegment> segments(256);
    int n = lg_front_segments(front, segments.data(), 256);
    segments.resize((size_t)n);
    if (keep) *keep = front; else lg_front_destroy(front);
    return segments;
}

} // namespace

int main() {
    // Resampler: a 1 kHz tone keeps its level; a 10 kHz tone (above the 8 kHz Nyquist) is gone.
    {
        const double rate = 48000;
        std::vector<float> tone(48000), alias(48000), out(17000);
        for (int i = 0; i < 48000; ++i) { tone[i] = 0.5f * (float)std::sin(2 * kPi * 1000 * i / rate); alias[i] = 0.5f * (float)std::sin(2 * kPi * 10000 * i / rate); }
        int n = lg_speech_resample(tone.data(), 48000, rate, out.data(), 17000);
        double sum = 0; for (int i = 2000; i < 14000; ++i) sum += (double)out[i] * out[i];
        double level = std::sqrt(sum / 12000) / (0.5 / std::sqrt(2.0));
        check(std::abs(n - 16000) <= 2 && std::fabs(20 * std::log10(level)) < 0.1, "resampler 48 kHz → 16 kHz keeps a 1 kHz tone within 0.1 dB");
        n = lg_speech_resample(alias.data(), 48000, rate, out.data(), 17000);
        sum = 0; for (int i = 2000; i < 14000; ++i) sum += (double)out[i] * out[i];
        double rejection = 20 * std::log10(std::sqrt(sum / 12000) / (0.5 / std::sqrt(2.0)) + 1e-12);
        std::printf("     alias rejection %.1f dB\n", rejection);
        check(rejection < -60, "a 10 kHz tone is rejected by more than 60 dB");
        n = lg_speech_resample(tone.data(), 44100, 44100, out.data(), 17000);
        check(std::abs(n - 16000) <= 2, "44.1 kHz input resamples to 16 kHz");
    }
    // VAD recall: 40 isolated speech-like bursts at different pitches, levels and lengths.
    {
        const double rate = 48000;
        std::vector<float> signal;
        quiet(signal, rate, 1.0);
        int bursts = 40;
        for (int i = 0; i < bursts; ++i) {
            voiced(signal, rate, 0.35 + 0.05 * (i % 8), 90 + 7 * i, 0.3 + 0.6 * ((i * 37) % 10) / 10.0, 500 + 40 * (i % 10));
            quiet(signal, rate, 0.6 + 0.05 * (i % 5));
        }
        auto segments = run(signal, rate);
        double recall = std::min<double>(segments.size(), bursts) / bursts;
        std::printf("     %zu segments for %d bursts\n", segments.size(), bursts);
        check(recall >= 0.98 && (int)segments.size() <= bursts + 1, "VAD recall ≥ 98 % on isolated speech-like bursts");
        bool isolated = true;
        for (size_t i = 1; i < segments.size(); ++i) isolated = isolated && segments[i].quietBefore >= 0.35 && segments[i - 1].quietAfter >= 0.35;
        check(isolated, "every burst is isolated (≥ 0.35 s quiet before and after)");
    }
    // False segments on music: a band for 60 s.
    {
        const double rate = 48000;
        std::vector<float> signal;
        music(signal, rate, 60.0);
        auto segments = run(signal, rate);
        std::printf("     %zu segments in 60 s of music\n", segments.size());
        check(segments.size() <= 5, "≤ 5 false segments a minute on music");
    }
    // Isolation: two words 0.15 s apart are one segment; a word after 0.6 s of quiet is its own.
    {
        const double rate = 16000;
        std::vector<float> signal;
        quiet(signal, rate, 1.0);
        voiced(signal, rate, 0.3, 140, 0.5);
        quiet(signal, rate, 0.15);
        voiced(signal, rate, 0.3, 150, 0.5);
        quiet(signal, rate, 0.6);
        voiced(signal, rate, 0.4, 130, 0.5);
        quiet(signal, rate, 1.0);
        LGSpeechFront *front = nullptr;
        auto segments = run(signal, rate, &front);
        check(segments.size() == 2, "a short pause joins words; a long pause separates phrases");
        if (segments.size() == 2) {
            check(std::fabs(segments[1].quietBefore - 0.6f) < 0.25f && segments[1].closed == 1, "the pause before the second phrase is measured");
            std::vector<float> audio(16000);
            int copied = lg_front_audio(front, segments[1].start, segments[1].end, audio.data(), 16000);
            check(std::abs(copied - (int)std::lround((segments[1].end - segments[1].start) * 16000)) <= 1, "the phrase's 16 kHz audio comes back from the ring");
        }
        check(lg_front_time(front) > 3.0 && lg_front_level(front) < -50, "time and level read back");
        LGEchoStats echo{};
        check(lg_front_echo(front, &echo) == 0 && lg_front_set_echo_delay(front, 20) == 0, "no echo canceller in 60 (headphones only)");
        lg_front_destroy(front);
    }
    // Wake word (optional setting): three takes enrolled, the same word matches, another word does not.
    {
        const double rate = 16000;
        LGSpeechFront *front = lg_front_create(rate, 30);
        for (int take = 0; take < 3; ++take) {
            std::vector<float> word;
            voiced(word, rate, 0.25, 120 + take * 3, 0.5, 700);
            voiced(word, rate, 0.25, 160 + take * 3, 0.5, 1800);
            check(lg_front_enroll(front, word.data(), (int)word.size()) == take + 1, "enrolls a take");
        }
        std::vector<float> signal;
        quiet(signal, rate, 1.0);
        voiced(signal, rate, 0.25, 122, 0.45, 700);
        voiced(signal, rate, 0.25, 161, 0.45, 1800);
        quiet(signal, rate, 1.0);
        voiced(signal, rate, 0.25, 200, 0.5, 2400);
        voiced(signal, rate, 0.25, 110, 0.5, 400);
        quiet(signal, rate, 1.0);
        for (size_t i = 0; i < signal.size(); i += 256) lg_front_push(front, signal.data() + i, nullptr, (int)std::min<size_t>(256, signal.size() - i));
        LGSpeechSegment segments[8];
        int n = lg_front_segments(front, segments, 8);
        for (int k = 0; k < n; ++k) std::printf("     segment %.2f–%.2f wake %d\n", segments[k].start, segments[k].end, segments[k].wake);
        check(n == 2 && segments[0].wake == 1 && segments[1].wake == 0, "the enrolled word wakes; another word does not");
        lg_front_destroy(front);
    }
    if (failures) { std::printf("speech_front_test: %d failures\n", failures); return 1; }
    std::printf("speech_front_test passed\n");
    return 0;
}
