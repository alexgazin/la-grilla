// 59 · Voice → MIDI v2 internals shared by VoiceDSP.cpp and BasicPitch.cpp (group E).
// Plain C++17, no allocation outside init(), deterministic (no threads, no time, no randomness).
#pragma once
#include <cmath>
#include <cstdint>
#include <vector>

namespace lgvoice {

constexpr double kPi = 3.14159265358979323846;

// In-place iterative radix-2 complex FFT of a fixed power-of-two size.
struct FFT {
    int n = 0;
    std::vector<float> cosT, sinT;  // n / 2 twiddles
    std::vector<int32_t> rev;
    bool init(int size) {
        if (size < 2 || (size & (size - 1)) != 0) return false;
        n = size;
        cosT.resize(size_t(n / 2));
        sinT.resize(size_t(n / 2));
        for (int i = 0; i < n / 2; ++i) {
            double a = 2.0 * kPi * double(i) / double(n);
            cosT[size_t(i)] = float(std::cos(a));
            sinT[size_t(i)] = float(std::sin(a));
        }
        rev.resize(size_t(n));
        int bits = 0;
        while ((1 << bits) < n) ++bits;
        for (int i = 0; i < n; ++i) {
            int r = 0;
            for (int b = 0; b < bits; ++b) r |= ((i >> b) & 1) << (bits - 1 - b);
            rev[size_t(i)] = r;
        }
        return true;
    }
    // sign = -1: forward (e^{-i}), +1: inverse (unscaled).
    void run(float *re, float *im, int sign) const {
        for (int i = 0; i < n; ++i) {
            int j = rev[size_t(i)];
            if (j > i) {
                float t = re[i]; re[i] = re[j]; re[j] = t;
                t = im[i]; im[i] = im[j]; im[j] = t;
            }
        }
        for (int len = 2; len <= n; len <<= 1) {
            int half = len >> 1, step = n / len;
            for (int start = 0; start < n; start += len) {
                for (int k = 0; k < half; ++k) {
                    float c = cosT[size_t(k * step)], s = float(sign) * sinT[size_t(k * step)];
                    int a = start + k, b = a + half;
                    float tr = re[b] * c - im[b] * s;
                    float ti = re[b] * s + im[b] * c;
                    re[b] = re[a] - tr; im[b] = im[a] - ti;
                    re[a] += tr; im[a] += ti;
                }
            }
        }
    }
    void forward(float *re, float *im) const { run(re, im, -1); }
    void inverse(float *re, float *im) const { run(re, im, 1); }
};

// Band-limited (Kaiser-windowed sinc) resampler between integer rates. Output sample n sits at
// input position n · in / out exactly (linear phase, delay compensated): output n is produced once
// input sample floor(n · in / out) + half has arrived. Inputs before the first sample are zeros.
// The coefficients of every output phase are precomputed (out / gcd(in, out) phases: 1 for
// 48 → 16 kHz, 160 for 44.1 → 16 kHz), so each output is one contiguous dot product.
struct Resampler {
    int64_t inRate = 0, outRate = 0;
    int half = 0, taps = 0, phases = 0;
    std::vector<float> coeffs;  // phases × taps, tap t multiplies input ip - half + 1 + t
    std::vector<float> ring;    // mirrored history: sample i at i % size and i % size + size
    int64_t size = 0;
    int64_t received = 0;       // input samples pushed
    int64_t produced = 0;       // output samples produced
    bool passthrough = false;

    static double bessel0(double x) {
        double sum = 1, term = 1;
        for (int k = 1; k < 40; ++k) {
            term *= (x / (2.0 * k)) * (x / (2.0 * k));
            sum += term;
            if (term < 1e-12 * sum) break;
        }
        return sum;
    }
    static int64_t gcd(int64_t a, int64_t b) { while (b) { int64_t t = a % b; a = b; b = t; } return a; }
    // zeroCrossings: half-length in periods of the lower rate (24 offline, 8 live).
    bool init(int in, int out, int zeroCrossings) {
        if (in <= 0 || out <= 0) return false;
        inRate = in; outRate = out;
        received = produced = 0;
        passthrough = in == out;
        int64_t low = in < out ? in : out;
        half = passthrough ? 0 : int((int64_t(zeroCrossings) * in + low - 1) / low);
        taps = 2 * half;
        size = 1;
        while (size < int64_t(taps + 64)) size <<= 1;
        ring.assign(size_t(2 * size), 0.0f);
        if (passthrough) return true;
        int64_t p = out / gcd(in, out);
        if (p > 2048) return false;  // pathological rate pair (the app uses 44.1 / 48 kHz)
        phases = int(p);
        coeffs.assign(size_t(phases) * size_t(taps), 0.0f);
        double cutoff = 0.46 * double(low) / double(in);  // cycles per input sample (0.92 · Nyquist)
        double beta = 8.0, norm = bessel0(beta);
        for (int ph = 0; ph < phases; ++ph) {
            // Output n with (n · in) % out == r has fractional position frac = r / out; phases
            // repeat every `phases` outputs, and r = (ph · in) % out for output index ph.
            double frac = double((int64_t(ph) * in) % out) / double(out);
            for (int t = 0; t < taps; ++t) {
                double d = double(t - half + 1) - frac;  // (-half, half]
                double x = 2.0 * cutoff * d;
                double sinc = std::fabs(x) < 1e-12 ? 1.0 : std::sin(kPi * x) / (kPi * x);
                double r = d / double(half);
                double w = std::fabs(r) >= 1.0 ? 0.0 : bessel0(beta * std::sqrt(1.0 - r * r)) / norm;
                coeffs[size_t(ph) * size_t(taps) + size_t(t)] = float(2.0 * cutoff * sinc * w);
            }
        }
        return true;
    }
    // Output samples that the next input sample (index `received`) completes.
    template <class Sink> void push(float x, Sink &&sink) {
        int64_t slot = received % size;
        ring[size_t(slot)] = x;
        ring[size_t(slot + size)] = x;
        ++received;
        if (passthrough) { sink(x); ++produced; return; }
        for (;;) {
            int64_t num = produced * inRate;
            int64_t ip = num / outRate;
            if (ip + half >= received) return;  // needs input up to ip + half
            int64_t first = ip - half + 1;      // may be negative: the ring starts zeroed
            const float *c = &coeffs[size_t(produced % phases) * size_t(taps)];
            int64_t base = ((first % size) + size) % size;
            const float *h = &ring[size_t(base)];
            float acc = 0;
            for (int t = 0; t < taps; ++t) acc += c[t] * h[t];
            sink(acc);
            ++produced;
        }
    }
    double lookaheadSeconds() const { return passthrough ? 0.0 : double(half) / double(inRate); }
};

inline float safeSample(float x) { return std::isfinite(x) ? (x > 4.0f ? 4.0f : (x < -4.0f ? -4.0f : x)) : 0.0f; }

}  // namespace lgvoice
