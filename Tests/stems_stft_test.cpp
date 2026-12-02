// 61 · Stems spectrogram (group S, architect B2 `stems_stft_test`): our real FFT against a naive DFT, the
// round trip iSTFT(STFT(x)) ≤ 1e-6 on noise and sines (several lengths, including a full 7.8 s segment), and
// demucs `_spec` / `_ispec` equal to the PyTorch goldens (Tests/Fixtures/stems/stft-golden.lgdm) ≤ 1e-5
// relative. demucs' conventions drop the Nyquist bin and the two outer frames on each side, so the round
// trip is exact only where no frame touches the reflect padding (pad + nfft / 2 = 3,584 samples from each
// end) and for signals without a Nyquist component: the noise goes through a [1, 2, 1] / 4 low-pass. PyTorch behaves the same at the ends, and the
// `_ispec` golden covers them.
#include "STFT.hpp"
#include "stems_test_support.hpp"
#include <cmath>
#include <vector>

using namespace lgstems;
using namespace stemstest;

static void checkFFT(int n) {
    FFT fft(n);
    std::vector<double> x(static_cast<size_t>(n)), spectrum(static_cast<size_t>(n) + 2), back(static_cast<size_t>(n)), work(fft.workDoubles());
    for (int i = 0; i < n; i++) x[static_cast<size_t>(i)] = noise(i, 3) + 0.5 * std::sin(0.3 * i);
    fft.forward(x.data(), spectrum.data(), work.data());
    double worst = 0, largest = 0;
    for (int k = 0; k <= n / 2; k++) {
        double re = 0, im = 0;
        for (int t = 0; t < n; t++) {
            const double angle = -2 * 3.14159265358979323846 * double(k) * t / n;
            re += x[static_cast<size_t>(t)] * std::cos(angle);
            im += x[static_cast<size_t>(t)] * std::sin(angle);
        }
        worst = std::fmax(worst, std::fmax(std::fabs(re - spectrum[static_cast<size_t>(2 * k)]), std::fabs(im - spectrum[static_cast<size_t>(2 * k + 1)])));
        largest = std::fmax(largest, std::hypot(re, im));
    }
    CHECK(worst / largest < 1e-12, "FFT %d vs DFT: %g", n, worst / largest);
    fft.inverse(spectrum.data(), back.data(), work.data());
    double round = 0;
    for (int t = 0; t < n; t++) round = std::fmax(round, std::fabs(back[static_cast<size_t>(t)] / n - x[static_cast<size_t>(t)]));
    CHECK(round < 1e-12, "FFT %d round trip: %g", n, round);
    // The imaginary parts of DC and Nyquist are ignored by the inverse (complex-to-real).
    spectrum[1] = 123.0;
    spectrum[static_cast<size_t>(n) + 1] = -45.0;
    std::vector<double> again(static_cast<size_t>(n));
    fft.inverse(spectrum.data(), again.data(), work.data());
    double same = 0;
    for (int t = 0; t < n; t++) same = std::fmax(same, std::fabs(again[static_cast<size_t>(t)] - back[static_cast<size_t>(t)]));
    CHECK(same == 0, "DC/Nyquist imaginary parts changed the inverse by %g", same);
}

static void checkRoundTrip(int64_t length, bool sines) {
    const int nfft = 4096, bins = 2048;
    FFT fft(nfft);
    const std::vector<double> window = hannWindow(nfft);
    const int frames = int((length + 1023) / 1024);
    std::vector<float> x(static_cast<size_t>(length)), re(static_cast<size_t>(bins) * frames), im(static_cast<size_t>(bins) * frames), y(static_cast<size_t>(length));
    for (int64_t i = 0; i < length; i++)
        x[static_cast<size_t>(i)] = sines ? float(0.6 * std::sin(0.0123 * double(i)) + 0.3 * std::sin(1.234 * double(i)))
                                          : 0.25f * noise(i, 8) + 0.5f * noise(i + 1, 8) + 0.25f * noise(i + 2, 8);
    std::vector<double> work(static_cast<size_t>(3 * nfft + 8)), inverseWork(inverseSpectrogramWork(nfft, length));
    spectrogram(fft, window.data(), x.data(), length, 1, 0, frames, re.data(), im.data(), frames, work.data());
    inverseSpectrogram(fft, window.data(), re.data(), im.data(), frames, length, y.data(), inverseWork.data());
    const int64_t edge = 4096;
    const Difference d = compare(y.data() + edge, x.data() + edge, static_cast<size_t>(length - 2 * edge));
    CHECK(d.maxAbs <= 1e-6, "round trip length %lld (%s): max error %g", (long long)length, sines ? "sines" : "noise", d.maxAbs);
}

int main() {
    checkFFT(64);
    checkFFT(4096);
    checkRoundTrip(8192, false);
    checkRoundTrip(30001, true);
    checkRoundTrip(343980, false);
    checkRoundTrip(343980, true);
    std::string error;
    auto file = LGDMFile::open((std::string(fixtures()) + "stft-golden.lgdm").c_str(), true, &error);
    CHECK(file != nullptr, "stft-golden.lgdm: %s", error.c_str());
    if (file) {
        const int64_t length = 8192;
        const int nfft = 4096, bins = 2048, frames = 8;
        FFT fft(nfft);
        const std::vector<double> window = hannWindow(nfft);
        const std::vector<float> mix = testMix(length, 3);
        const std::vector<float> spec = golden(*file, "spec", static_cast<size_t>(2 * 2 * bins * frames));
        std::vector<float> ours(spec.size());
        std::vector<double> work(static_cast<size_t>(3 * nfft + 8));
        for (int c = 0; c < 2; c++)
            spectrogram(fft, window.data(), mix.data() + static_cast<size_t>(c) * length, length, 1, 0, frames, ours.data() + static_cast<size_t>(2 * c) * bins * frames,
                        ours.data() + static_cast<size_t>(2 * c + 1) * bins * frames, frames, work.data());
        if (!spec.empty()) {
            const Difference d = compare(ours.data(), spec.data(), spec.size());
            CHECK(d.relative() <= 1e-5, "_spec vs PyTorch: relative %g", d.relative());
            std::printf("stems_stft: _spec vs PyTorch relative %.2g\n", d.relative());
        }
        const std::vector<float> zr = testTensor(static_cast<size_t>(2 * bins * frames), 21), zi = testTensor(static_cast<size_t>(2 * bins * frames), 22);
        const std::vector<float> ispec = golden(*file, "ispec", static_cast<size_t>(2 * length));
        std::vector<float> y(static_cast<size_t>(2 * length));
        std::vector<double> inverseWork(inverseSpectrogramWork(nfft, length));
        for (int c = 0; c < 2; c++)
            inverseSpectrogram(fft, window.data(), zr.data() + static_cast<size_t>(c) * bins * frames, zi.data() + static_cast<size_t>(c) * bins * frames, frames, length,
                               y.data() + static_cast<size_t>(c) * length, inverseWork.data());
        if (!ispec.empty()) {
            const Difference d = compare(y.data(), ispec.data(), ispec.size());
            CHECK(d.relative() <= 1e-5, "_ispec vs PyTorch: relative %g", d.relative());
            std::printf("stems_stft: _ispec vs PyTorch relative %.2g\n", d.relative());
        }
    }
    if (failures) { std::printf("stems_stft_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_stft_test: OK\n");
    return 0;
}
