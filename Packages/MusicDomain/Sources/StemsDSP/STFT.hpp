#ifndef GRILLA_STEMS_STFT_HPP
#define GRILLA_STEMS_STFT_HPP
// 61 · Spectrogram for the stems engine (group S, architect A1.3): our real FFT (double precision) and
// demucs' `_spec` / `_ispec` (torch.stft / istft with a periodic Hann window, normalized, centred, and
// demucs' extra reflect padding so that a signal of L samples gives exactly ceil(L / hop) frames).
#include <cstdint>
#include <vector>

namespace lgstems {

class FFT {
public:
    explicit FFT(int n);  // n: a power of two ≥ 8
    int size() const { return n; }
    // spectrum: n / 2 + 1 bins as (re, im) pairs, unnormalised (Σ x[t] e^{−2πikt/n}). work: workFloats() doubles.
    void forward(const double *signal, double *spectrum, double *work) const;
    // signal[t] = Σ over the Hermitian spectrum of X[k] e^{2πikt/n}, without 1/n; the imaginary parts of
    // the DC and Nyquist bins are ignored, as a complex-to-real transform does.
    void inverse(const double *spectrum, double *signal, double *work) const;
    size_t workDoubles() const { return size_t(n) + 4; }

private:
    void complexTransform(double *data, bool inverse) const;
    int n, half;
    std::vector<double> twiddle;  // e^{−2πik/half}, k < half / 2, as (re, im)
    std::vector<double> rotation;  // e^{−2πik/n}, k ≤ half, as (re, im)
    std::vector<int> reversal;
};

// demucs `_spec` of one channel: x has `length` samples spaced `stride` floats apart; frames = ceil(length
// / hop) with hop = nfft / 4; bins = nfft / 2 (Nyquist dropped). Frame j of bin f: real part at
// re[f × ld + j], imaginary part at im[f × ld + j]. window: nfft periodic Hann values. Computes the
// frames [first, first + count).
void spectrogram(const FFT &fft, const double *window, const float *x, int64_t length, int64_t stride, int first, int count, float *re,
                 float *im, int64_t ld, double *work);

// demucs `_ispec` of one channel: the inverse of `spectrogram` for a signal of `length` samples (frames =
// ceil(length / hop)), written to y[0, length). work: fft.workDoubles() + 2 × nfft + (frames + 3) × hop
// doubles.
void inverseSpectrogram(const FFT &fft, const double *window, const float *re, const float *im, int64_t ld, int64_t length, float *y,
                        double *work);
size_t inverseSpectrogramWork(int nfft, int64_t length);

// Periodic Hann window of n points (torch.hann_window(n)).
std::vector<double> hannWindow(int n);

}  // namespace lgstems
#endif
