// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 59 · Basic Pitch C++ port (group E): Spotify's lightweight audio-to-MIDI model, run on-device
// with plain C++ (no CoreML, no TensorFlow). The CQT kernels, the octave low-pass filter and all
// weights come from the reference model through scripts/voice/export_basic_pitch.py
// (BasicPitchWeights.inc); this file re-implements the reference inference (2 s windows, 30 frames
// of overlap, per-window normalised log CQT, harmonic stacking, six Conv2D layers) and its note
// decoding (basic_pitch/note_creation.py: output_to_notes_polyphonic with inferred onsets and
// the melodia trick). Parity with the reference is tested in Tests/basic_pitch_test.cpp.
//
// NOTICE (Apache License 2.0, https://www.apache.org/licenses/LICENSE-2.0):
//   Basic Pitch
//   Copyright 2022 Spotify AB
//   This product includes software developed at Spotify AB (http://www.spotify.com/).
// The model weights in BasicPitchWeights.inc are from basic-pitch 0.4.0
// (saved_models/icassp_2022/nmp.onnx). This port is a derivative work under the same licence;
// the app's Acknowledgements must carry this NOTICE and the licence text
// (scripts/voice/BASIC_PITCH_NOTICE.txt).
#include "BasicPitch.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>

#if __has_include("BasicPitchWeights.inc")
#include "BasicPitchWeights.inc"
#endif

namespace lgvoice {

#ifdef LG_BASIC_PITCH_WEIGHTS
namespace {

constexpr int kSr = 22050, kHopLength = 256, kWindow = 43844, kFrames = 172;
constexpr int kOverlapFrames = 30, kOverlap = kOverlapFrames * kHopLength, kWindowHop = kWindow - kOverlap;  // 36164
constexpr int kKeep = kFrames - kOverlapFrames;                                                            // 142
constexpr int kBins = 309, kOctaves = 9, kFilters = 36, kTaps = 256, kStackBins = 264, kKeys = 88, kHarm = 8;
constexpr int kShifts[kHarm] = {-36, 0, 36, 57, 72, 84, 93, 101};  // round(36 · log2 h), h = ½, 1 … 7
constexpr int kAnnotFps = kSr / kHopLength;                          // 86 (integer, as the reference)
constexpr float kOnsetThreshold = 0.5f, kFrameThreshold = 0.3f;
constexpr int kMinNoteLength = 11, kEnergyTolerance = 11, kMidiOffset = 21, kMaxFreqIndex = 87;

inline float sigmoid(float x) { return 1.0f / (1.0f + std::exp(-x)); }

// Weights re-laid out for the inner loops: [in][kt][kf][out] (output channels contiguous).
struct Layer {
    int out = 0, in = 0, kt = 0, kf = 0, padT = 0, padF = 0, stride = 1;
    std::vector<float> w, b;
    void init(const float *oihw, const float *bias, int o, int i, int h, int wd, int pt, int pf, int s) {
        out = o; in = i; kt = h; kf = wd; padT = pt; padF = pf; stride = s;
        w.assign(size_t(o) * i * h * wd, 0.0f);
        for (int co = 0; co < o; ++co)
            for (int ci = 0; ci < i; ++ci)
                for (int y = 0; y < h; ++y)
                    for (int x = 0; x < wd; ++x)
                        w[((size_t(ci) * h + y) * wd + x) * o + co] = oihw[((size_t(co) * i + ci) * h + y) * wd + x];
        b.assign(bias, bias + o);
        if (o == 1) {
            w1.assign(size_t(i) * h * wd, 0.0f);
            for (int ci = 0; ci < i; ++ci)
                for (int y = 0; y < h; ++y)
                    for (int x = 0; x < wd; ++x) w1[(size_t(y) * wd + x) * i + ci] = oihw[(size_t(ci) * h + y) * wd + x];
        }
    }
    // in: [T][inW][in] → out: [T][outW][out], zero "same" padding, stride on the frequency axis.
    // OUT is a compile-time channel count so the innermost loop vectorises (8 or 32 lanes); the
    // single-output layers sum eight interleaved partials over the input channels instead.
    template <int OUT> void runT(const float *src, int inW, float *dst, int outW, int act) const {
        for (int t = 0; t < kFrames; ++t) {
            for (int g = 0; g < outW; ++g) {
                float acc[OUT];
                for (int co = 0; co < OUT; ++co) acc[co] = b[size_t(co)];
                int f0 = g * stride - padF;
                int kfLo = std::max(0, -f0), kfHi = std::min(kf, inW - f0);
                for (int y = 0; y < kt; ++y) {
                    int row = t + y - padT;
                    if (row < 0 || row >= kFrames) continue;
                    const float *line = src + size_t(row) * inW * in;
                    for (int ci = 0; ci < in; ++ci) {
                        const float *wk = &w[((size_t(ci) * kt + y) * kf) * OUT];
                        for (int x = kfLo; x < kfHi; ++x) {
                            float v = line[size_t(f0 + x) * in + ci];
                            const float *wv = wk + size_t(x) * OUT;
                            for (int co = 0; co < OUT; ++co) acc[co] += v * wv[co];
                        }
                    }
                }
                float *o = dst + (size_t(t) * outW + g) * OUT;
                for (int co = 0; co < OUT; ++co) o[co] = act == 1 ? std::max(0.0f, acc[co]) : (act == 2 ? sigmoid(acc[co]) : acc[co]);
            }
        }
    }
    void runSingle(const float *src, int inW, float *dst, int outW, int act) const {
        // w1: [kt][kf][in] for contiguous channel dot products.
        for (int t = 0; t < kFrames; ++t) {
            for (int g = 0; g < outW; ++g) {
                float part[8] = {0, 0, 0, 0, 0, 0, 0, 0};
                float tail = 0;
                int f0 = g * stride - padF;
                int kfLo = std::max(0, -f0), kfHi = std::min(kf, inW - f0);
                for (int y = 0; y < kt; ++y) {
                    int row = t + y - padT;
                    if (row < 0 || row >= kFrames) continue;
                    for (int x = kfLo; x < kfHi; ++x) {
                        const float *v = src + (size_t(row) * inW + size_t(f0 + x)) * in;
                        const float *wv = &w1[(size_t(y) * kf + x) * in];
                        int ci = 0;
                        for (; ci + 8 <= in; ci += 8)
                            for (int l = 0; l < 8; ++l) part[l] += v[ci + l] * wv[ci + l];
                        for (; ci < in; ++ci) tail += v[ci] * wv[ci];
                    }
                }
                float acc = b[0] + tail;
                for (int l = 0; l < 8; ++l) acc += part[l];
                dst[size_t(t) * outW + g] = act == 1 ? std::max(0.0f, acc) : (act == 2 ? sigmoid(acc) : acc);
            }
        }
    }
    std::vector<float> w1;
    void run(const float *src, int inW, float *dst, int outW, int act) const {
        if (out == 8) runT<8>(src, inW, dst, outW, act);
        else if (out == 32) runT<32>(src, inW, dst, outW, act);
        else runSingle(src, inW, dst, outW, act);
    }
};

struct Model {
    Layer contour, contourReduced, note1, note2, onset1, onset2;
    Model() {
        contour.init(bpw::kContourW, bpw::kContourB, 8, 8, 3, 39, 1, 19, 1);
        contourReduced.init(bpw::kContourReducedW, bpw::kContourReducedB, 1, 8, 5, 5, 2, 2, 1);
        note1.init(bpw::kNote1W, bpw::kNote1B, 32, 1, 7, 7, 3, 2, 3);
        note2.init(bpw::kNote2W, bpw::kNote2B, 1, 32, 7, 3, 3, 1, 1);
        onset1.init(bpw::kOnset1W, bpw::kOnset1B, 32, 8, 5, 5, 2, 1, 3);
        onset2.init(bpw::kOnset2W, bpw::kOnset2B, 1, 33, 3, 3, 1, 1, 1);
    }
};

const Model &model() { static const Model m; return m; }

// Scratch for one window.
struct Scratch {
    std::vector<float> octave, padded, next;  // CQT signal chain
    std::vector<float> cqt;                   // [T][309] magnitude, then normalised + BN
    std::vector<float> stack;                 // [T][264][8]
    std::vector<float> c1;                    // [T][264][8]
    std::vector<float> contour;               // [T][264]
    std::vector<float> n1;                    // [T][88][32]
    std::vector<float> note;                  // [T][88]
    std::vector<float> o1;                    // [T][88][32]
    std::vector<float> cat;                   // [T][88][33]
    std::vector<float> onset;                 // [T][88]
    void init() {
        octave.assign(kWindow + 512, 0.0f);
        padded.assign(kWindow + 1024, 0.0f);
        next.assign(kWindow / 2 + 512, 0.0f);
        cqt.assign(size_t(kFrames) * kBins, 0.0f);
        stack.assign(size_t(kFrames) * kStackBins * kHarm, 0.0f);
        c1.assign(size_t(kFrames) * kStackBins * 8, 0.0f);
        contour.assign(size_t(kFrames) * kStackBins, 0.0f);
        n1.assign(size_t(kFrames) * kKeys * 32, 0.0f);
        note.assign(size_t(kFrames) * kKeys, 0.0f);
        o1.assign(size_t(kFrames) * kKeys * 32, 0.0f);
        cat.assign(size_t(kFrames) * kKeys * 33, 0.0f);
        onset.assign(size_t(kFrames) * kKeys, 0.0f);
    }
};

// nnAudio CQT2010v2 as the reference configures it (no early downsampling): the top-octave
// kernels on the reflect-padded signal, then a 256-tap low-pass + decimate by 2 per octave.
void cqtWindow(const float *window, Scratch &s) {
    std::vector<float> &x = s.octave;
    std::memcpy(x.data(), window, sizeof(float) * kWindow);
    int length = kWindow, hop = kHopLength;
    float re[kFilters], im[kFilters];
    for (int oct = 0; oct < kOctaves; ++oct) {
        // Reflect padding by 128 (TF REFLECT: the edge sample is not repeated).
        float *p = s.padded.data();
        for (int k = 0; k < 128; ++k) p[k] = x[size_t(128 - k)];
        std::memcpy(p + 128, x.data(), sizeof(float) * size_t(length));
        for (int k = 0; k < 128; ++k) p[128 + length + k] = x[size_t(length - 2 - k)];
        // (length + 256 − 256) / hop + 1 = 172 frames at every octave.
        int base = (kOctaves - 1 - oct) * kFilters - (kOctaves * kFilters - kBins);  // bin of filter 0
        for (int t = 0; t < kFrames; ++t) {
            const float *seg = p + size_t(t) * hop;
            for (int k = 0; k < kFilters; ++k) { re[k] = 0; im[k] = 0; }
            for (int k = 0; k < kFilters; ++k) {
                const float *kr = bpw::kCqtReal + k * kTaps, *ki = bpw::kCqtImag + k * kTaps;
                float a = 0, b = 0;
                for (int j = 0; j < kTaps; ++j) { a += seg[j] * kr[j]; b += seg[j] * ki[j]; }
                re[k] = a; im[k] = -b;
            }
            for (int k = 0; k < kFilters; ++k) {
                int bin = base + k;
                if (bin < 0) continue;
                float sc = bpw::kCqtScale[bin];
                float r = re[k] * sc, i = im[k] * sc;
                s.cqt[size_t(t) * kBins + size_t(bin)] = std::sqrt(r * r + i * i);
            }
        }
        if (oct + 1 == kOctaves) break;
        // Low-pass (zero padding 127 on both sides) and decimate by 2.
        int outLength = (length + 254 - kTaps) / 2 + 1;
        for (int n = 0; n < outLength; ++n) {
            float acc = 0;
            int start = 2 * n - 127;
            int jLo = std::max(0, -start), jHi = std::min(kTaps, length - start);
            for (int j = jLo; j < jHi; ++j) acc += x[size_t(start + j)] * bpw::kLowpass[j];
            s.next[size_t(n)] = acc;
        }
        std::memcpy(x.data(), s.next.data(), sizeof(float) * size_t(outLength));
        length = outLength;
        hop /= 2;
    }
    // NormalizedLog over the window, then the batch norm.
    float lo = 1e30f, hi = -1e30f;
    for (size_t i = 0; i < s.cqt.size(); ++i) {
        float v = s.cqt[i];
        float lp = (std::log(v * v + 1e-10f) * 0.4342944622039795f) * 10.0f;
        s.cqt[i] = lp;
        lo = std::min(lo, lp);
    }
    for (size_t i = 0; i < s.cqt.size(); ++i) { s.cqt[i] -= lo; hi = std::max(hi, s.cqt[i]); }
    for (size_t i = 0; i < s.cqt.size(); ++i) {
        float v = hi == 0.0f ? 0.0f : s.cqt[i] / hi;
        s.cqt[i] = v * bpw::kBnScale + bpw::kBnShift;
    }
    // Harmonic stacking: channel h reads bin f + shift_h (zero outside), first 264 bins.
    for (int t = 0; t < kFrames; ++t)
        for (int f = 0; f < kStackBins; ++f)
            for (int h = 0; h < kHarm; ++h) {
                int src = f + kShifts[h];
                s.stack[(size_t(t) * kStackBins + f) * kHarm + h] = (src >= 0 && src < kBins) ? s.cqt[size_t(t) * kBins + size_t(src)] : 0.0f;
            }
}

void runWindow(const float *window, Scratch &s) {
    const Model &m = model();
    cqtWindow(window, s);
    m.contour.run(s.stack.data(), kStackBins, s.c1.data(), kStackBins, 1);
    m.contourReduced.run(s.c1.data(), kStackBins, s.contour.data(), kStackBins, 2);
    m.note1.run(s.contour.data(), kStackBins, s.n1.data(), kKeys, 1);
    m.note2.run(s.n1.data(), kKeys, s.note.data(), kKeys, 2);
    m.onset1.run(s.stack.data(), kStackBins, s.o1.data(), kKeys, 1);
    for (size_t i = 0; i < size_t(kFrames) * kKeys; ++i) {
        s.cat[i * 33] = s.note[i];
        std::memcpy(&s.cat[i * 33 + 1], &s.o1[i * 32], sizeof(float) * 32);
    }
    m.onset2.run(s.cat.data(), kKeys, s.onset.data(), kKeys, 2);
}

}  // namespace

struct BasicPitch::Impl {
    Resampler resampler;
    Scratch scratch;
    bool keepContour = false;
    int64_t inputSamples = 0, maxInput = 0;   // at the input rate
    int64_t samples = 0;                      // 22.05 kHz samples of real audio
    int64_t maxSamples = 0;
    std::vector<float> window;                // the current 2 s window
    int fill = 0;
    int maxFrames = 0, frames = 0;            // stored output frames
    std::vector<float> onset, note, contour;  // [frames][88 | 264]
    std::vector<float> remaining, inferred;   // decoding scratch
    std::vector<LGVoiceNote> notes;
    int noteCount = -1;
    bool finished = false;

    void sample22(float x) {
        if (samples >= maxSamples) return;
        ++samples;
        window[size_t(fill++)] = x;
        if (fill == kWindow) flushWindow();
    }
    void flushWindow() {
        for (int i = fill; i < kWindow; ++i) window[size_t(i)] = 0.0f;
        runWindow(window.data(), scratch);
        int keep = std::min(kKeep, maxFrames - frames);
        for (int t = 0; t < keep; ++t) {
            int src = t + kOverlapFrames / 2;
            std::memcpy(&onset[size_t(frames + t) * kKeys], &scratch.onset[size_t(src) * kKeys], sizeof(float) * kKeys);
            std::memcpy(&note[size_t(frames + t) * kKeys], &scratch.note[size_t(src) * kKeys], sizeof(float) * kKeys);
            if (keepContour) std::memcpy(&contour[size_t(frames + t) * kStackBins], &scratch.contour[size_t(src) * kStackBins], sizeof(float) * kStackBins);
        }
        frames += std::max(0, keep);
        // The next window starts kWindowHop later: keep the last kOverlap samples.
        std::memmove(window.data(), window.data() + kWindowHop, sizeof(float) * kOverlap);
        fill = kOverlap;
    }
    int targetFrames() const { return int((samples * kAnnotFps) / kSr); }
    int decode();
};

int BasicPitch::Impl::decode() {
    const int n = std::min(frames, targetFrames());
    int count = 0;
    if (n <= 0) return 0;
    const size_t cells = size_t(n) * kKeys;
    // Inferred onsets: max(onsets, rescaled min over 1- and 2-frame rises of the frames).
    float onsetMax = 0, diffMax = 0;
    for (size_t i = 0; i < cells; ++i) onsetMax = std::max(onsetMax, onset[i]);
    for (int t = 0; t < n; ++t)
        for (int f = 0; f < kKeys; ++f) {
            float d = 1e30f;
            for (int k = 1; k <= 2; ++k) {
                float prev = t - k >= 0 ? note[size_t(t - k) * kKeys + f] : 0.0f;
                d = std::min(d, note[size_t(t) * kKeys + f] - prev);
            }
            if (d < 0 || t < 2) d = 0;
            inferred[size_t(t) * kKeys + f] = d;
            diffMax = std::max(diffMax, d);
        }
    for (size_t i = 0; i < cells; ++i) {
        float d = diffMax > 0 ? onsetMax * inferred[i] / diffMax : 0.0f;
        inferred[i] = std::max(onset[i], d);
    }
    std::memcpy(remaining.data(), note.data(), sizeof(float) * cells);
    auto clearAround = [&](int t, int f) {
        remaining[size_t(t) * kKeys + f] = 0;
        if (f < kMaxFreqIndex) remaining[size_t(t) * kKeys + f + 1] = 0;
        if (f > 0) remaining[size_t(t) * kKeys + f - 1] = 0;
    };
    auto mean = [&](int a, int b, int f) {
        double s = 0;
        for (int t = a; t < b; ++t) s += note[size_t(t) * kKeys + f];
        return float(s / std::max(1, b - a));
    };
    const int capacity = int(notes.size());
    // Onset peaks (strict local maxima in time, ≥ 0.5), latest first, high keys first.
    for (int t = n - 1; t >= 0; --t) {
        for (int f = kKeys - 1; f >= 0; --f) {
            float v = inferred[size_t(t) * kKeys + f];
            if (t == 0 || t == n - 1) continue;
            if (!(v > inferred[size_t(t - 1) * kKeys + f] && v > inferred[size_t(t + 1) * kKeys + f]) || v < kOnsetThreshold) continue;
            if (t >= n - 1) continue;
            int i = t + 1, k = 0;
            while (i < n - 1 && k < kEnergyTolerance) {
                if (remaining[size_t(i) * kKeys + f] < kFrameThreshold) ++k;
                else k = 0;
                ++i;
            }
            i -= k;
            if (i - t <= kMinNoteLength) continue;
            for (int q = t; q < i; ++q) clearAround(q, f);
            if (count < capacity) notes[size_t(count++)] = LGVoiceNote{float(t), float(i), float(f + kMidiOffset), mean(t, i, f), 0};
        }
    }
    // Melodia trick: grow notes around the strongest remaining frames.
    for (;;) {
        size_t arg = 0;
        float top = -1;
        for (size_t c = 0; c < cells; ++c) if (remaining[c] > top) { top = remaining[c]; arg = c; }
        if (!(top > kFrameThreshold)) break;
        int mid = int(arg / kKeys), f = int(arg % kKeys);
        remaining[arg] = 0;
        int i = mid + 1, k = 0;
        while (i < n - 1 && k < kEnergyTolerance) {
            if (remaining[size_t(i) * kKeys + f] < kFrameThreshold) ++k;
            else k = 0;
            clearAround(i, f);
            ++i;
        }
        int end = i - 1 - k;
        i = mid - 1; k = 0;
        while (i > 0 && k < kEnergyTolerance) {
            if (remaining[size_t(i) * kKeys + f] < kFrameThreshold) ++k;
            else k = 0;
            clearAround(i, f);
            --i;
        }
        int start = i + 1 + k;
        if (end - start <= kMinNoteLength) continue;
        if (count < capacity) notes[size_t(count++)] = LGVoiceNote{float(start), float(end), float(f + kMidiOffset), mean(start, end, f), 0};
    }
    std::sort(notes.begin(), notes.begin() + count, [](const LGVoiceNote &l, const LGVoiceNote &r) {
        return l.onset != r.onset ? l.onset < r.onset : l.pitch < r.pitch;
    });
    // Frames → seconds exactly as basic_pitch.note_creation.model_frames_to_time.
    const double windowOffset = double(kHopLength) / kSr * (double(kFrames) - double(kWindow) / kHopLength) + 0.0018;
    auto seconds = [&](float frame) {
        double i = frame;
        return float(i * kHopLength / kSr - windowOffset * std::floor(i / kFrames));
    };
    for (int j = 0; j < count; ++j) {
        LGVoiceNote &note = notes[size_t(j)];
        float a = seconds(note.onset), b = seconds(note.duration);  // duration holds the end frame here
        note.onset = a;
        note.duration = b - a;
    }
    return count;
}

bool BasicPitch::available() { return true; }

bool BasicPitch::init(double inputRate, int maxSeconds, bool keepContour) {
    if (impl) return false;
    if (!std::isfinite(inputRate) || inputRate < 8000 || inputRate > 96000 || maxSeconds < 1 || maxSeconds > LG_VOICE_MAX_SECONDS) return false;
    Impl *p = new (std::nothrow) Impl();
    if (!p) return false;
    try {
        int rate = int(std::lround(inputRate));
        if (!p->resampler.init(rate, kSr, 24)) { delete p; return false; }
        p->keepContour = keepContour;
        p->maxInput = int64_t(maxSeconds) * rate;
        p->maxSamples = int64_t(maxSeconds) * kSr;
        p->window.assign(kWindow, 0.0f);
        // The reference prepends half the overlap (15 frames) of zeros.
        p->fill = kOverlap / 2;
        p->maxFrames = int((p->maxSamples * kAnnotFps) / kSr) + kKeep;
        p->onset.assign(size_t(p->maxFrames) * kKeys, 0.0f);
        p->note.assign(size_t(p->maxFrames) * kKeys, 0.0f);
        if (keepContour) p->contour.assign(size_t(p->maxFrames) * kStackBins, 0.0f);
        p->remaining.assign(size_t(p->maxFrames) * kKeys, 0.0f);
        p->inferred.assign(size_t(p->maxFrames) * kKeys, 0.0f);
        p->notes.assign(size_t(maxSeconds) * 64 + 64, LGVoiceNote{});
        p->scratch.init();
        (void)model();
    } catch (...) {
        delete p;
        return false;
    }
    impl = p;
    return true;
}

void BasicPitch::push(const float *mono, int frames) {
    if (!impl || impl->finished || !mono || frames <= 0) return;
    int64_t take = std::min<int64_t>(frames, impl->maxInput - impl->inputSamples);
    Impl *p = impl;
    auto sink = [p](float y) { p->sample22(y); };
    for (int64_t i = 0; i < take; ++i) p->resampler.push(safeSample(mono[i]), sink);
    p->inputSamples += std::max<int64_t>(0, take);
}

void BasicPitch::finish() {
    if (!impl || impl->finished) return;
    Impl *p = impl;
    p->finished = true;
    int64_t total = (p->inputSamples * kSr + p->resampler.inRate - 1) / p->resampler.inRate;
    total = std::min(total, p->maxSamples);
    auto sink = [p](float y) { if (p->samples < p->maxSamples) p->sample22(y); };
    while (p->samples < total) p->resampler.push(0.0f, sink);
    // Zero-padded windows until the reference's frame count is covered.
    while (p->frames < std::min(p->targetFrames(), p->maxFrames)) p->flushWindow();
    p->noteCount = p->decode();
}

int BasicPitch::frameCount() const { return impl ? std::min(impl->frames, impl->finished ? impl->targetFrames() : impl->frames) : 0; }

int BasicPitch::posteriorgram(int which, float *out, int capacityFrames) const {
    if (!impl || which < 0 || which > 2 || (which == 2 && !impl->keepContour)) return 0;
    int n = frameCount();
    if (!out) return n;
    n = std::min(n, std::max(0, capacityFrames));
    int bins = which == 2 ? kStackBins : kKeys;
    const std::vector<float> &src = which == 0 ? impl->onset : (which == 1 ? impl->note : impl->contour);
    std::memcpy(out, src.data(), sizeof(float) * size_t(n) * size_t(bins));
    return n;
}

int BasicPitch::notes(LGVoiceNote *out, int capacity) {
    if (!impl || !impl->finished) return 0;
    int n = std::max(0, impl->noteCount);
    if (!out) return n;
    n = std::min(n, std::max(0, capacity));
    std::memcpy(out, impl->notes.data(), sizeof(LGVoiceNote) * size_t(n));
    return n;
}

bool BasicPitch::firstLayers(const float *window, std::vector<float> &stacked, std::vector<float> &conv1) {
    Scratch s;
    s.init();
    cqtWindow(window, s);
    model().contour.run(s.stack.data(), kStackBins, s.c1.data(), kStackBins, 1);
    stacked = s.stack;
    conv1 = s.c1;
    return true;
}

BasicPitch::~BasicPitch() { delete impl; }

#else  // no weights compiled in: the non-NN path ships alone

struct BasicPitch::Impl {};
bool BasicPitch::available() { return false; }
bool BasicPitch::init(double, int, bool) { return false; }
void BasicPitch::push(const float *, int) {}
void BasicPitch::finish() {}
int BasicPitch::frameCount() const { return 0; }
int BasicPitch::posteriorgram(int, float *, int) const { return 0; }
int BasicPitch::notes(LGVoiceNote *, int) { return 0; }
bool BasicPitch::firstLayers(const float *, std::vector<float> &, std::vector<float> &) { return false; }
BasicPitch::~BasicPitch() { delete impl; }

#endif

}  // namespace lgvoice

struct LGBasicPitch {
    lgvoice::BasicPitch model;
};

int lg_basic_pitch_available(void) { return lgvoice::BasicPitch::available() ? 1 : 0; }

LGBasicPitch *lg_basic_pitch_create(double inputRate, int maxSeconds, int keepContour) {
    if (!lgvoice::BasicPitch::available()) return nullptr;
    LGBasicPitch *b = new (std::nothrow) LGBasicPitch();
    if (!b) return nullptr;
    if (!b->model.init(inputRate, maxSeconds, keepContour != 0)) { delete b; return nullptr; }
    return b;
}

int lg_basic_pitch_push(LGBasicPitch *b, const float *mono, int frames) {
    if (!b || frames < 0 || (!mono && frames > 0)) return 0;
    b->model.push(mono, frames);
    return 1;
}

int lg_basic_pitch_finish(LGBasicPitch *b) {
    if (!b) return 0;
    b->model.finish();
    return 1;
}

int lg_basic_pitch_frame_count(LGBasicPitch *b) { return b ? b->model.frameCount() : 0; }

int lg_basic_pitch_posteriorgram(LGBasicPitch *b, int which, float *out, int capacityFrames) {
    return b ? b->model.posteriorgram(which, out, capacityFrames) : 0;
}

int lg_basic_pitch_notes(LGBasicPitch *b, LGVoiceNote *out, int capacity) { return b ? b->model.notes(out, capacity) : 0; }

void lg_basic_pitch_destroy(LGBasicPitch *b) { delete b; }
