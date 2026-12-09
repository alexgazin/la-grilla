// 60 · The lane strip's stages (architect A1.3, B1): the high-pass -3 dB point within 2 %; the EQ equals
// lg_eq_response within 0.1 dB; the compressor's static curve within 0.5 dB above the knee (and its meter);
// the de-esser takes >= 6 dB off a 7 kHz burst and <= 0.5 dB off 1 kHz; saturation keeps the aliases
// of a 10 kHz sine under -60 dB (where a plain tanh does not) and stays aligned with a dry lane.
#include "Convolution.hpp"
#include "GrillaKernel.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

namespace {
constexpr double Rate = 48000, Pi = 3.14159265358979323846;

std::vector<float> sine(double hz, double amplitude, int frames = 48000 * 2) {
    std::vector<float> x(static_cast<size_t>(frames));
    for (int i = 0; i < frames; i++) x[size_t(i)] = float(amplitude * std::sin(2 * Pi * hz * i / Rate));
    return x;
}
// The left output of one mono lane playing `take` from 0 (120 BPM: the clip covers 2 s), and the lane meter.
std::vector<float> run(const std::vector<float> &take, const LGAudioLane &strip, LGLaneMeter *meter = nullptr, int frames = 48000 * 2) {
    LGKernel *k = lg_create(Rate);
    const LGNote none[1] = {};
    assert(lg_submit(k, none, 0, 120, 0, 15360, 0, 1));
    LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
    LGAudioClip2 c{}; c.lane = 0; c.startTick = 0; c.endTick = 3840.0 * double(take.size()) / 96000;
    assert(lg_audio_submit2(k, &c, &buffer, nullptr, 1, &strip, 1) == 1);
    lg_audio_release(buffer);
    lg_seek(k, 0); lg_play(k, 1);
    std::vector<float> l(static_cast<size_t>(frames)), r(static_cast<size_t>(frames));
    for (int at = 0; at < frames; at += 256) lg_render(k, l.data() + at, r.data() + at, std::min(256, frames - at));
    if (meter) assert(lg_audio_lane_meter(k, 0, meter) == 1);
    lg_destroy(k);
    return l;
}
LGAudioLane dry() { LGAudioLane l{}; l.audible = 1; return l; }
double rms(const std::vector<float> &x, int from = 24000, int to = 72000) { double s = 0; for (int i = from; i < to; i++) s += double(x[size_t(i)]) * x[size_t(i)]; return std::sqrt(s / (to - from)); }
// Gain of the strip on a steady sine, in dB, against the dry lane.
double gainDB(double hz, double amplitude, const LGAudioLane &strip, LGLaneMeter *meter = nullptr) {
    const auto take = sine(hz, amplitude);
    return 20 * std::log10(rms(run(take, strip, meter)) / rms(run(take, dry())));
}
double curve(double level, double threshold, double ratio, double knee) {
    const double over = level - threshold, slope = 1 / ratio - 1;
    if (std::abs(over) <= knee / 2) { const double x = over + knee / 2; return slope * x * x / (2 * knee); }
    return over > 0 ? slope * over : 0;
}
// Power outside the fundamental's main lobe against the fundamental (Blackman-Harris, 32768 points).
double aliasDB(const std::vector<float> &x, int start, double hz) {
    constexpr int N = 32768;
    grilla::FFT fft(N);
    std::vector<grilla::cfloat> data(N);
    for (int i = 0; i < N; i++) {
        const double w = 0.35875 - 0.48829 * std::cos(2 * Pi * i / (N - 1)) + 0.14128 * std::cos(4 * Pi * i / (N - 1)) - 0.01168 * std::cos(6 * Pi * i / (N - 1));
        data[size_t(i)] = grilla::cfloat(float(x[size_t(start + i)] * w), 0);
    }
    fft.forward(data.data());
    const int bin = int(std::lround(hz * N / Rate));
    double fundamental = 0, rest = 0;
    for (int i = 8; i < N / 2; i++) { const double p = std::norm(data[size_t(i)]); if (std::abs(i - bin) <= 8) fundamental += p; else rest += p; }
    return 10 * std::log10(rest / fundamental);
}
}

int main() {
    // High-pass at 200 Hz: -3 dB within 2 % (196 Hz under, 204 Hz over), 12 dB per octave below, flat above.
    LGAudioLane hp = dry(); hp.highPassHz = 200;
    const double at = gainDB(200, 0.3, hp), under = gainDB(196, 0.3, hp), over = gainDB(204, 0.3, hp);
    assert(std::fabs(at + 3.0103) < 0.1 && under < -3.0103 && over > -3.0103);
    assert(std::fabs(gainDB(50, 0.3, hp) + 24.1) < 0.6 && std::fabs(gainDB(1600, 0.3, hp)) < 0.05);

    // The EQ is the 58 four-band model: the strip's response equals lg_eq_response.
    LGAudioLane eq = dry();
    eq.eq[0] = {1, 1000, 6, 1.0f}; eq.eq[1] = {2, 150, -4, 0.7f}; eq.eq[2] = {3, 8000, 3, 0.7f}; eq.eq[3] = {5, 14000, 0, 0.707f};
    double worstEQ = 0;
    for (double hz : {100.0, 400.0, 1000.0, 2500.0, 6000.0, 10000.0, 12000.0}) worstEQ = std::max(worstEQ, std::fabs(gainDB(hz, 0.2, eq) - lg_eq_response(eq.eq, Rate, hz)));
    assert(worstEQ < 0.1);

    // Compressor: -24 dB, 4:1, 6 dB knee (RMS detector): the static curve above the knee within 0.5 dB,
    // nothing below it, makeup on top, and the meter shows the reduction.
    LGAudioLane comp = dry(); comp.compRatio = 4; comp.compThresholdDB = -24; comp.compKneeDB = 6; comp.compAttackMs = 2; comp.compReleaseMs = 40;
    double worstComp = 0;
    for (double level : {-18.0, -12.0, -6.0}) {
        const double amplitude = std::pow(10, level / 20) * std::sqrt(2.0);
        LGLaneMeter meter{};
        const double measured = gainDB(1000, amplitude, comp, &meter), expected = curve(level, -24, 4, 6);
        worstComp = std::max(worstComp, std::fabs(measured - expected));
        assert(std::fabs(meter.compGainDB - expected) < 0.5);
    }
    assert(worstComp < 0.5);
    assert(std::fabs(gainDB(1000, std::pow(10, -36.0 / 20) * std::sqrt(2.0), comp)) < 0.05);
    LGAudioLane makeup = comp; makeup.compMakeupDB = 6;
    assert(std::fabs(gainDB(1000, std::pow(10, -12.0 / 20) * std::sqrt(2.0), makeup) - (curve(-12, -24, 4, 6) + 6)) < 0.5);

    // De-esser at 5 kHz, -30 dB, at most 12 dB: a 7 kHz burst loses >= 6 dB; 1 kHz keeps its level.
    LGAudioLane deess = dry(); deess.deessHz = 5000; deess.deessThresholdDB = -30; deess.deessMaxDB = 12;
    std::vector<float> burst(48000 * 2, 0.f);
    for (int i = 24000; i < 72000; i++) burst[size_t(i)] = float(0.3 * std::sin(2 * Pi * 7000 * i / Rate));
    const double sibilant = 20 * std::log10(rms(run(burst, deess), 26400, 72000) / rms(run(burst, dry()), 26400, 72000));
    const double voiced = gainDB(1000, 0.3, deess);
    LGLaneMeter deessMeter{};
    run(burst, deess, &deessMeter, 60032);   // the meter while the burst sounds
    assert(sibilant <= -6 && voiced >= -0.5 && deessMeter.deessGainDB <= -6);

    // Saturation: the aliases of a 10 kHz sine at -6 dBFS stay under -60 dB (2x oversampling and
    // first-order antiderivative anti-aliasing); the plain tanh at the same drive aliases far above.
    LGAudioLane sat = dry(); sat.saturation = 0.5f;
    const auto tone = sine(10000, 0.5, 48000 * 2);
    const auto saturated = run(tone, sat);
    const double alias = aliasDB(saturated, 24000, 10000);
    std::vector<float> naive(tone.size());
    const double drive = 1 + 4 * 0.5;
    for (size_t i = 0; i < tone.size(); i++) naive[i] = float(std::tanh(drive * tone[i]) / drive);
    const double naiveAlias = aliasDB(naive, 24000, 10000);
    assert(alias < -60 && naiveAlias > -45);
    // It does saturate: a loud 500 Hz sine grows a third harmonic.
    const auto low = run(sine(500, 0.8), sat);
    const auto bin = [&](const std::vector<float> &x, double hz) { double re = 0, im = 0; for (int i = 24000; i < 72000; i++) { re += x[size_t(i)] * std::cos(2 * Pi * hz * i / Rate); im += x[size_t(i)] * std::sin(2 * Pi * hz * i / Rate); } return std::hypot(re, im); };
    assert(20 * std::log10(bin(low, 1500) / bin(low, 500)) > -40);
    // A click through the saturated lane lands on the dry lane's frame (the lane reads 23 frames ahead).
    std::vector<float> click(48000 * 2, 0.f); click[30000] = 0.1f;
    const auto loudest = [](const std::vector<float> &x) { size_t best = 0; for (size_t i = 0; i < x.size(); i++) if (std::fabs(x[i]) > std::fabs(x[best])) best = i; return best; };
    const size_t dryAt = loudest(run(click, dry())), satAt = loudest(run(click, sat));
    assert(dryAt == 30000 && satAt == dryAt);
    std::printf("audio_strip: high-pass %.2f dB at 200 Hz (%.2f at 196, %.2f at 204); EQ within %.3f dB of lg_eq_response; compressor within %.2f dB; de-esser %.1f dB at 7 kHz, %.2f dB at 1 kHz; saturation aliases %.1f dB (plain tanh %.1f dB), aligned with the dry lane\n",
                at, under, over, worstEQ, worstComp, sibilant, voiced, alias, naiveAlias);
}
