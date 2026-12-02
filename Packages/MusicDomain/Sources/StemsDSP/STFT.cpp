// 61 · Spectrogram for the stems engine (group S): a radix-2 real FFT in double precision and demucs'
// `_spec` / `_ispec` conventions (torch.stft / torch.istft, normalized = True, centre = True).
#include "STFT.hpp"
#include <algorithm>
#include <cmath>

namespace lgstems {

namespace {
const double kPi = 3.14159265358979323846;
}

FFT::FFT(int size) : n(size), half(size / 2) {
    twiddle.resize(size_t(half));
    for (int k = 0; k < half / 2; k++) {
        twiddle[size_t(2 * k)] = std::cos(2 * kPi * k / half);
        twiddle[size_t(2 * k + 1)] = -std::sin(2 * kPi * k / half);
    }
    rotation.resize(size_t(2 * (half + 1)));
    for (int k = 0; k <= half; k++) {
        rotation[size_t(2 * k)] = std::cos(2 * kPi * k / n);
        rotation[size_t(2 * k + 1)] = -std::sin(2 * kPi * k / n);
    }
    int bits = 0;
    while ((1 << bits) < half) bits++;
    reversal.resize(size_t(half));
    for (int i = 0; i < half; i++) {
        int r = 0;
        for (int b = 0; b < bits; b++)
            if (i & (1 << b)) r |= 1 << (bits - 1 - b);
        reversal[size_t(i)] = r;
    }
}

// In-place complex FFT of `half` points (interleaved re, im); the inverse uses conjugate twiddles, no scaling.
void FFT::complexTransform(double *data, bool inverse) const {
    for (int i = 0; i < half; i++) {
        const int j = reversal[size_t(i)];
        if (j > i) {
            std::swap(data[2 * i], data[2 * j]);
            std::swap(data[2 * i + 1], data[2 * j + 1]);
        }
    }
    const double sign = inverse ? -1.0 : 1.0;
    for (int length = 2; length <= half; length <<= 1) {
        const int step = half / length;
        for (int start = 0; start < half; start += length) {
            for (int k = 0; k < length / 2; k++) {
                const double wr = twiddle[size_t(2 * k * step)], wi = sign * twiddle[size_t(2 * k * step + 1)];
                double *a = data + 2 * (start + k);
                double *b = data + 2 * (start + k + length / 2);
                const double tr = b[0] * wr - b[1] * wi, ti = b[0] * wi + b[1] * wr;
                b[0] = a[0] - tr;
                b[1] = a[1] - ti;
                a[0] += tr;
                a[1] += ti;
            }
        }
    }
}

void FFT::forward(const double *signal, double *spectrum, double *work) const {
    // Pack even samples as real parts and odd ones as imaginary parts, transform, then split.
    for (int t = 0; t < half; t++) {
        work[2 * t] = signal[2 * t];
        work[2 * t + 1] = signal[2 * t + 1];
    }
    complexTransform(work, false);
    for (int k = 0; k <= half; k++) {
        const int a = k % half, b = (half - k) % half;
        const double zr = work[2 * a], zi = work[2 * a + 1];
        const double cr = work[2 * b], ci = -work[2 * b + 1];  // conj(Z[half − k])
        const double er = 0.5 * (zr + cr), ei = 0.5 * (zi + ci);  // even part
        const double dr = 0.5 * (zr - cr), di = 0.5 * (zi - ci);  // (Z − conj) / 2
        const double orr = di, oi = -dr;                         // odd part: divide by i
        const double wr = rotation[size_t(2 * k)], wi = rotation[size_t(2 * k + 1)];
        spectrum[2 * k] = er + (orr * wr - oi * wi);
        spectrum[2 * k + 1] = ei + (orr * wi + oi * wr);
    }
}

void FFT::inverse(const double *spectrum, double *signal, double *work) const {
    for (int k = 0; k < half; k++) {
        // X[k] and conj(X[half − k]); the DC and Nyquist bins are taken as real.
        const double xr = spectrum[2 * k], xi = k == 0 ? 0.0 : spectrum[2 * k + 1];
        const int m = half - k;
        const double yr = spectrum[2 * m], yi = (m == half || m == 0) ? 0.0 : -spectrum[2 * m + 1];
        const double er = xr + yr, ei = xi + yi;             // 2 × even part
        const double dr = xr - yr, di = xi - yi;             // 2 × odd part × rotation
        const double wr = rotation[size_t(2 * k)], wi = -rotation[size_t(2 * k + 1)];  // e^{+2πik/n}
        const double orr = dr * wr - di * wi, oi = dr * wi + di * wr;
        work[2 * k] = er - oi;   // even + i × odd
        work[2 * k + 1] = ei + orr;
    }
    complexTransform(work, true);
    for (int t = 0; t < half; t++) {
        signal[2 * t] = work[2 * t];
        signal[2 * t + 1] = work[2 * t + 1];
    }
}

std::vector<double> hannWindow(int n) {
    std::vector<double> window(static_cast<size_t>(n), 0.0);
    for (int i = 0; i < n; i++) window[size_t(i)] = 0.5 - 0.5 * std::cos(2 * kPi * i / n);
    return window;
}

void spectrogram(const FFT &fft, const double *window, const float *x, int64_t length, int64_t stride, int first, int count, float *re,
                 float *im, int64_t ld, double *work) {
    const int nfft = fft.size(), hop = nfft / 4, bins = nfft / 2;
    const int64_t pad = hop / 2 * 3;
    const double scale = 1.0 / std::sqrt(double(nfft));
    double *frame = work;
    double *spectrum = work + nfft;
    double *scratch = spectrum + nfft + 2;
    for (int j = first; j < first + count; j++) {
        // demucs pads by 3/2 hop (reflect) and drops the first two of torch's centred frames, so frame j
        // starts at j × hop − pad in the original signal.
        const int64_t origin = int64_t(j) * hop - pad;
        for (int t = 0; t < nfft; t++) {
            int64_t i = origin + t;
            if (i < 0) i = -i;
            if (i >= length) i = 2 * (length - 1) - i;
            if (i < 0) i = 0;  // only for signals shorter than the padding (never for a segment)
            frame[t] = double(x[i * stride]) * window[t];
        }
        fft.forward(frame, spectrum, scratch);
        for (int f = 0; f < bins; f++) {
            re[int64_t(f) * ld + j] = float(spectrum[2 * f] * scale);
            im[int64_t(f) * ld + j] = float(spectrum[2 * f + 1] * scale);
        }
    }
}

size_t inverseSpectrogramWork(int nfft, int64_t length) {
    const int hop = nfft / 4;
    const int64_t frames = (length + hop - 1) / hop;
    return size_t(nfft) + 4 + size_t(2 * nfft + 2) + size_t((frames + 3) * hop + nfft);
}

void inverseSpectrogram(const FFT &fft, const double *window, const float *re, const float *im, int64_t ld, int64_t length, float *y,
                        double *work) {
    const int nfft = fft.size(), hop = nfft / 4, bins = nfft / 2;
    const int64_t frames = (length + hop - 1) / hop;
    const int64_t pad = hop / 2 * 3;
    const double scale = 1.0 / std::sqrt(double(nfft));
    double *scratch = work;
    double *spectrum = scratch + nfft + 4;
    double *frame = spectrum + nfft + 2;
    double *ola = frame + nfft;
    // demucs adds a zero Nyquist bin and two zero frames on each side; torch then centres (n_fft / 2) and
    // demucs drops `pad` more samples. Output sample n sits at OLA position n + pad + nfft / 2 of a buffer
    // whose frame k (k = j + 2 for data frame j) starts at k × hop.
    const int64_t offset = pad + nfft / 2;
    const int64_t olaLength = (frames + 3) * hop + nfft;
    std::fill(ola, ola + olaLength, 0.0);
    for (int64_t j = 0; j < frames; j++) {
        for (int f = 0; f < bins; f++) {
            spectrum[2 * f] = re[int64_t(f) * ld + j];
            spectrum[2 * f + 1] = im[int64_t(f) * ld + j];
        }
        spectrum[2 * bins] = 0;
        spectrum[2 * bins + 1] = 0;
        fft.inverse(spectrum, frame, scratch);
        const int64_t start = (j + 2) * hop;
        for (int t = 0; t < nfft; t++) ola[start + t] += frame[t] * scale * window[t];
    }
    const int64_t totalFrames = frames + 4;
    for (int64_t n = 0; n < length; n++) {
        const int64_t p = n + offset;
        double envelope = 0;
        const int64_t lastFrame = std::min<int64_t>(totalFrames - 1, p / hop);
        for (int64_t k = lastFrame; k >= 0 && p - k * hop < nfft; k--) {
            const double w = window[p - k * hop];
            envelope += w * w;
        }
        y[n] = float(ola[p] / envelope);
    }
}

}  // namespace lgstems
