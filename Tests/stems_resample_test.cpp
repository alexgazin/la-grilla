// 61 · Stems resampler (group S, architect B2 `stems_resample_test`): 44.1 ↔ 48 kHz. Sines across the band:
// passband ±0.05 dB to 20 kHz, zero delay (the fitted phase of a sine at output time n / outRate is 0), residual
// after the fitted sine ≤ −100 dB (images and aliases); 48 → 44.1 kHz sines above 22.05 kHz come out ≤ −100 dB;
// DC passes at unity; a stream of F frames gives ceil(F × out / in) frames; any chunking, and a save/restore
// mid-stream, give the same samples; a too-small output buffer consumes nothing.
#include "GrillaStems.h"
#include "stems_test_support.hpp"
#include <cstring>

using namespace stemstest;

namespace {

const double kPi = 3.14159265358979323846;

std::vector<float> run(int inRate, int outRate, const std::vector<float> &in, int channels, const std::vector<int> &chunks) {
    LGResampler *r = lg_resampler_create(inRate, outRate, channels);
    std::vector<float> out;
    if (!r) { CHECK(false, "create %d → %d", inRate, outRate); return out; }
    const int64_t frames = int64_t(in.size()) / channels;
    std::vector<float> buffer(size_t(65536) * size_t(channels));
    int64_t at = 0;
    size_t which = 0;
    while (at < frames) {
        const int64_t step = std::min<int64_t>(chunks.empty() ? frames : chunks[which++ % chunks.size()], frames - at);
        const int got = lg_resampler_process(r, in.data() + size_t(at) * size_t(channels), int32_t(step), buffer.data(), 65536);
        CHECK(got >= 0, "process returned %d", got);
        if (got < 0) break;
        out.insert(out.end(), buffer.begin(), buffer.begin() + std::ptrdiff_t(got * channels));
        at += step;
    }
    const int rest = lg_resampler_process(r, nullptr, 0, buffer.data(), 65536);
    CHECK(rest >= 0, "end returned %d", rest);
    if (rest > 0) out.insert(out.end(), buffer.begin(), buffer.begin() + std::ptrdiff_t(rest * channels));
    lg_resampler_destroy(r);
    return out;
}

struct Fit { double gainDB, phase, residualDB; };

Fit fit(const std::vector<float> &y, int channels, int channel, double frequency, int rate, double amplitude, int64_t margin) {
    const int64_t frames = int64_t(y.size()) / channels;
    const double w = 2 * kPi * frequency / rate;
    double ss = 0, sc = 0, cc = 0, ys = 0, yc = 0;
    for (int64_t n = margin; n < frames - margin; n++) {
        const double s = std::sin(w * double(n)), c = std::cos(w * double(n)), v = y[size_t(n * channels + channel)];
        ss += s * s; sc += s * c; cc += c * c; ys += v * s; yc += v * c;
    }
    const double det = ss * cc - sc * sc;
    const double a = (ys * cc - yc * sc) / det, b = (yc * ss - ys * sc) / det;
    double residual = 0, count = 0;
    for (int64_t n = margin; n < frames - margin; n++) {
        const double e = y[size_t(n * channels + channel)] - (a * std::sin(w * double(n)) + b * std::cos(w * double(n)));
        residual += e * e;
        count++;
    }
    const double rms = std::sqrt(residual / count);
    return {20 * std::log10(std::hypot(a, b) / amplitude), std::atan2(b, a), 20 * std::log10(rms / (amplitude / std::sqrt(2.0)) + 1e-300)};
}

std::vector<float> sine(double frequency, int rate, int64_t frames, int channels, double amplitude) {
    std::vector<float> x(size_t(frames * channels));
    for (int64_t n = 0; n < frames; n++)
        for (int c = 0; c < channels; c++) x[size_t(n * channels + c)] = float(amplitude * std::sin(2 * kPi * frequency * double(n) / rate + c * 0.0));
    return x;
}

}  // namespace

int main() {
    const double amplitude = 0.5;
    double worstRipple = 0, worstResidual = -400, worstStop = -400, worstPhase = 0;
    for (int direction = 0; direction < 2; direction++) {
        const int inRate = direction == 0 ? 44100 : 48000, outRate = direction == 0 ? 48000 : 44100;
        for (double f : {100.0, 1000.0, 5000.0, 10000.0, 15000.0, 18000.0, 19500.0, 20000.0, 21000.0}) {
            if (direction == 1 && f > 20000) continue;  // above the passband the output may not hold it (no alias check needed)
            const std::vector<float> y = run(inRate, outRate, sine(f, inRate, inRate, 2, amplitude), 2, {});
            CHECK(int64_t(y.size()) / 2 == outRate, "%d → %d length %zu", inRate, outRate, y.size() / 2);
            const Fit r = fit(y, 2, 1, f, outRate, amplitude, 400);
            if (f <= 20000) {
                CHECK(std::fabs(r.gainDB) <= 0.05, "%d → %d at %.0f Hz: gain %.4f dB", inRate, outRate, f, r.gainDB);
                CHECK(std::fabs(r.phase) <= 1e-4, "%d → %d at %.0f Hz: phase %.2e rad (delay not compensated)", inRate, outRate, f, r.phase);
                worstRipple = std::fmax(worstRipple, std::fabs(r.gainDB));
                worstPhase = std::fmax(worstPhase, std::fabs(r.phase));
            }
            CHECK(r.residualDB <= -100, "%d → %d at %.0f Hz: residual %.1f dB", inRate, outRate, f, r.residualDB);
            worstResidual = std::fmax(worstResidual, r.residualDB);
        }
    }
    // 48 → 44.1 kHz: what lies above the output's Nyquist frequency must not alias.
    for (double f : {22100.0, 22500.0, 23000.0, 23999.0}) {
        const std::vector<float> y = run(48000, 44100, sine(f, 48000, 48000, 1, amplitude), 1, {});
        double energy = 0;
        int64_t count = 0;
        for (size_t n = 400; n + 400 < y.size(); n++) { energy += double(y[n]) * y[n]; count++; }
        const double level = 20 * std::log10(std::sqrt(energy / double(count)) / (amplitude / std::sqrt(2.0)) + 1e-300);
        CHECK(level <= -100, "48 → 44.1 kHz at %.0f Hz: %.1f dB", f, level);
        worstStop = std::fmax(worstStop, level);
    }
    // DC.
    {
        const std::vector<float> y = run(44100, 48000, std::vector<float>(44100, 0.5f), 1, {});
        double worst = 0;
        for (size_t n = 400; n + 400 < y.size(); n++) worst = std::fmax(worst, std::fabs(y[n] - 0.5));
        CHECK(worst <= 1e-5, "DC error %g", worst);
    }
    // Lengths, chunking, save/restore, capacity.
    {
        const std::vector<float> x = testMix(10001, 2);
        std::vector<float> interleaved(x.size());
        for (size_t n = 0; n < 10001; n++) { interleaved[2 * n] = x[n]; interleaved[2 * n + 1] = x[10001 + n]; }
        const std::vector<float> whole = run(44100, 48000, interleaved, 2, {});
        CHECK(whole.size() / 2 == size_t((10001LL * 160 + 146) / 147), "length %zu", whole.size() / 2);
        const std::vector<float> chunked = run(44100, 48000, interleaved, 2, {1, 7, 333, 2, 4096, 1000});
        CHECK(chunked == whole, "chunked stream differs");
        const std::vector<float> down = run(48000, 44100, interleaved, 2, {17});
        CHECK(down.size() / 2 == size_t((10001LL * 147 + 159) / 160), "48 → 44.1 length %zu", down.size() / 2);
        // Save after 5000 frames, restore, continue.
        LGResampler *r = lg_resampler_create(44100, 48000, 2);
        std::vector<float> out(size_t(2) * 20000), resumed;
        int got = lg_resampler_process(r, interleaved.data(), 5000, out.data(), 20000);
        resumed.insert(resumed.end(), out.begin(), out.begin() + 2 * got);
        const int32_t size = lg_resampler_save(r, nullptr, 0);
        std::vector<uint8_t> state(size_t(size > 0 ? size : 1));
        CHECK(size > 0 && size < 4096 && lg_resampler_save(r, state.data(), size) == size, "save (%d bytes)", size);
        CHECK(lg_resampler_save(r, state.data(), size - 1) == LG_STEMS_ERROR_CAPACITY, "save capacity");
        lg_resampler_destroy(r);
        r = lg_resampler_restore(state.data(), size);
        CHECK(r != nullptr && lg_resampler_restore(state.data(), size - 1) == nullptr, "restore");
        if (r) {
            // Too small a buffer: refused, nothing consumed.
            CHECK(lg_resampler_process(r, interleaved.data() + 10000, 5001, out.data(), 10) == LG_STEMS_ERROR_CAPACITY, "capacity");
            got = lg_resampler_process(r, interleaved.data() + 10000, 5001, out.data(), 20000);
            resumed.insert(resumed.end(), out.begin(), out.begin() + 2 * got);
            got = lg_resampler_process(r, nullptr, 0, out.data(), 20000);
            resumed.insert(resumed.end(), out.begin(), out.begin() + 2 * got);
            CHECK(resumed == whole, "restored stream differs (%zu vs %zu samples)", resumed.size(), whole.size());
            CHECK(lg_resampler_process(r, interleaved.data(), 10, out.data(), 20000) == LG_STEMS_ERROR_ARGUMENT, "input after the end");
            lg_resampler_destroy(r);
        }
        CHECK(lg_resampler_create(44100, 48000, 3) == nullptr && lg_resampler_create(1000, 48000, 1) == nullptr, "bad arguments");
    }
    std::printf("stems_resample: passband ripple %.4f dB, phase %.1e rad, residual %.1f dB, aliases %.1f dB\n", worstRipple, worstPhase, worstResidual,
                worstStop);
    if (failures) { std::printf("stems_resample_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_resample_test: OK\n");
    return 0;
}
