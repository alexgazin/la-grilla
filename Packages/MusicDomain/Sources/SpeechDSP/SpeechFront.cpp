// 60 · Voice 2.0 (group G, architect A11.2): the speech front end, our own DSP. A windowed-sinc resampler to
// 16 kHz, an energy VAD with an adaptive noise floor, voiced segments with the pauses around them (hands-free
// counts only isolated short commands), a 16 kHz ring, and an optional enrolled wake word (MFCC + DTW).
// No echo canceller in 60: hands-free listens only with headphones (manager decision).
// Runs on the speech worker thread: it allocates only in lg_front_create and lg_front_enroll.
#include "GrillaSpeech.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <deque>
#include <vector>

namespace {

constexpr int kRate = 16000;
constexpr int kFrame = 160;          // 10 ms VAD frames
constexpr double kPi = 3.14159265358979323846;

double besselI0(double x) {
    double sum = 1.0, term = 1.0;
    for (int k = 1; k < 30; ++k) {
        term *= (x / (2.0 * k)) * (x / (2.0 * k));
        sum += term;
        if (term < 1e-12 * sum) break;
    }
    return sum;
}

/// A Kaiser-windowed sinc low-pass sampled finely; linear interpolation between table points.
struct Resampler {
    double step = 1.0;      // input samples per output sample
    double cutoff = 1.0;    // in cycles per input sample × 2 (1 = input Nyquist)
    int half = 0;           // half width in input samples
    static constexpr int kPhases = 256;
    std::vector<float> table;
    std::vector<float> history;  // input samples from absolute index `base`
    int64_t base = 0;
    int64_t produced = 0;        // output samples so far
    bool passThrough = false;

    void configure(double inputRate) {
        step = inputRate / kRate;
        passThrough = std::fabs(step - 1.0) < 1e-9;
        cutoff = 0.92 * std::min(1.0, 1.0 / step);
        half = (int)std::ceil(16.0 / cutoff);
        const double beta = 8.0;
        table.assign((size_t)(2 * half * kPhases + 2), 0.0f);
        for (size_t i = 0; i < table.size(); ++i) {
            double t = (double)i / kPhases - half;
            double x = cutoff * t;
            double sinc = std::fabs(x) < 1e-9 ? 1.0 : std::sin(kPi * x) / (kPi * x);
            double r = t / half;
            double window = std::fabs(r) <= 1.0 ? besselI0(beta * std::sqrt(1.0 - r * r)) / besselI0(beta) : 0.0;
            table[i] = (float)(cutoff * sinc * window);
        }
        history.reserve((size_t)(inputRate * 0.5) + (size_t)(4 * half) + 4096);
    }

    float kernel(double t) const {
        double index = (t + half) * kPhases;
        if (index < 0 || index >= (double)(table.size() - 1)) return 0.0f;
        size_t i = (size_t)index;
        float frac = (float)(index - (double)i);
        return table[i] + (table[i + 1] - table[i]) * frac;
    }

    /// Appends input and calls `emit` for every 16 kHz sample that is ready.
    template <typename Emit> void push(const float *in, int frames, Emit emit) {
        if (passThrough) {
            for (int i = 0; i < frames; ++i) emit(in[i]);
            produced += frames;
            return;
        }
        history.insert(history.end(), in, in + frames);
        while (true) {
            double position = (double)produced * step;           // absolute input position
            int64_t centre = (int64_t)std::floor(position);
            if (centre + half + 1 >= base + (int64_t)history.size()) break;
            double sum = 0.0;
            for (int64_t k = centre - half + 1; k <= centre + half; ++k) {
                if (k < base) continue;
                sum += (double)history[(size_t)(k - base)] * kernel(position - (double)k);
            }
            emit((float)sum);
            ++produced;
        }
        int64_t keep = (int64_t)std::floor((double)produced * step) - half - 2;
        if (keep > base) {
            size_t drop = (size_t)std::min<int64_t>(keep - base, (int64_t)history.size());
            history.erase(history.begin(), history.begin() + (std::ptrdiff_t)drop);
            base += (int64_t)drop;
        }
    }
};

// MARK: MFCC for the optional wake word

constexpr int kMFCC = 13;
constexpr int kMel = 26;
constexpr int kFFT = 512;
using Feature = std::array<float, kMFCC>;

void fft(std::vector<double> &re, std::vector<double> &im) {
    const size_t n = re.size();
    for (size_t i = 1, j = 0; i < n; ++i) {
        size_t bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) { std::swap(re[i], re[j]); std::swap(im[i], im[j]); }
    }
    for (size_t len = 2; len <= n; len <<= 1) {
        double angle = -2.0 * kPi / (double)len;
        for (size_t i = 0; i < n; i += len) {
            for (size_t k = 0; k < len / 2; ++k) {
                double wr = std::cos(angle * (double)k), wi = std::sin(angle * (double)k);
                double xr = re[i + k + len / 2] * wr - im[i + k + len / 2] * wi;
                double xi = re[i + k + len / 2] * wi + im[i + k + len / 2] * wr;
                re[i + k + len / 2] = re[i + k] - xr; im[i + k + len / 2] = im[i + k] - xi;
                re[i + k] += xr; im[i + k] += xi;
            }
        }
    }
}

std::vector<Feature> mfcc(const float *x, int frames) {
    std::vector<Feature> out;
    const int window = 400, hop = 160;
    if (frames < window) return out;
    auto mel = [](double hz) { return 2595.0 * std::log10(1.0 + hz / 700.0); };
    auto hzOf = [](double m) { return 700.0 * (std::pow(10.0, m / 2595.0) - 1.0); };
    double low = mel(80.0), high = mel(7600.0);
    std::array<double, kMel + 2> edges{};
    for (int i = 0; i < kMel + 2; ++i) edges[(size_t)i] = hzOf(low + (high - low) * i / (kMel + 1)) * kFFT / kRate;
    std::vector<double> re(kFFT), im(kFFT);
    for (int start = 0; start + window <= frames; start += hop) {
        std::fill(re.begin(), re.end(), 0.0);
        std::fill(im.begin(), im.end(), 0.0);
        for (int i = 0; i < window; ++i) {
            double pre = x[start + i] - (i > 0 ? 0.97 * x[start + i - 1] : 0.0);
            re[(size_t)i] = pre * (0.54 - 0.46 * std::cos(2.0 * kPi * i / (window - 1)));
        }
        fft(re, im);
        std::array<double, kMel> bands{};
        for (int b = 0; b < kMel; ++b) {
            double a = edges[(size_t)b], c = edges[(size_t)b + 1], d = edges[(size_t)b + 2], sum = 0.0;
            for (int k = (int)std::floor(a); k <= (int)std::ceil(d) && k <= kFFT / 2; ++k) {
                if (k < 0) continue;
                double w = k < c ? (k - a) / std::max(c - a, 1e-9) : (d - k) / std::max(d - c, 1e-9);
                if (w <= 0) continue;
                sum += w * (re[(size_t)k] * re[(size_t)k] + im[(size_t)k] * im[(size_t)k]);
            }
            bands[(size_t)b] = std::log(sum + 1e-10);
        }
        Feature f{};
        for (int c = 0; c < kMFCC; ++c) {
            double sum = 0.0;
            for (int b = 0; b < kMel; ++b) sum += bands[(size_t)b] * std::cos(kPi * c * (b + 0.5) / kMel);
            f[(size_t)c] = (float)sum;
        }
        out.push_back(f);
    }
    // Only the word: frames more than 30 dB under the loudest one (pre-roll, pauses) are dropped.
    if (!out.empty()) {
        float loudest = -1e30f;
        for (const auto &f : out) loudest = std::max(loudest, f[0]);
        const float floor = loudest - 30.0f * (float)std::log(10.0) / 10.0f * (float)kMel; // c0 is a sum of kMel log bands
        size_t first = 0, last = out.size();
        while (first < out.size() && out[first][0] < floor) ++first;
        while (last > first && out[last - 1][0] < floor) --last;
        out = std::vector<Feature>(out.begin() + (std::ptrdiff_t)first, out.begin() + (std::ptrdiff_t)last);
    }
    // Cepstral mean normalisation removes the microphone and room colour.
    Feature mean{};
    for (const auto &f : out) for (int c = 0; c < kMFCC; ++c) mean[(size_t)c] += f[(size_t)c] / (float)out.size();
    for (auto &f : out) for (int c = 0; c < kMFCC; ++c) f[(size_t)c] -= mean[(size_t)c];
    return out;
}

/// Length-normalised DTW distance (Euclidean frames, c0 excluded).
float dtw(const std::vector<Feature> &a, const std::vector<Feature> &b) {
    if (a.empty() || b.empty()) return 1e9f;
    const size_t n = a.size(), m = b.size();
    std::vector<float> previous(m + 1, 1e30f), current(m + 1, 1e30f);
    previous[0] = 0.0f;
    for (size_t i = 1; i <= n; ++i) {
        current[0] = 1e30f;
        for (size_t j = 1; j <= m; ++j) {
            float d = 0.0f;
            for (int c = 1; c < kMFCC; ++c) {
                float diff = a[i - 1][(size_t)c] - b[j - 1][(size_t)c];
                d += diff * diff;
            }
            d = std::sqrt(d);
            current[j] = d + std::min({previous[j], current[j - 1], previous[j - 1]});
        }
        std::swap(previous, current);
    }
    return previous[m] / (float)(n + m);
}

struct Segment {
    int64_t start, end;     // 16 kHz sample indices
    float confidence, quietBefore;
    bool closed;
    bool wake;
};

} // namespace

struct LGSpeechFront {
    Resampler resampler;
    std::vector<float> ring;
    int64_t written = 0;            // 16 kHz samples received
    // VAD
    std::array<float, kFrame> frame{};
    std::array<float, kFrame> previousFrame{};
    int periodicFrames = 0;
    int frameFill = 0;
    double floorDB = -70.0;
    bool floorSet = false;
    int64_t frameIndex = 0;
    std::array<bool, 5> recent{};
    bool inSegment = false;
    int64_t firstVoiced = 0, lastVoiced = 0;
    int unvoicedRun = 0;
    double snrSum = 0.0;
    int voicedFrames = 0;
    int64_t lastEnd = 0;
    std::deque<Segment> segments;
    // Wake word
    std::vector<std::vector<Feature>> templates;
    float wakeThreshold = 0.0f;
    std::vector<float> scratch;
};

namespace {

void closeSegment(LGSpeechFront *f) {
    if (f->segments.empty()) return;
    // Under 120 ms of voicing is a knock, a hit or a breath, not a word: forget it.
    if (f->periodicFrames < 12) { f->segments.pop_back(); f->inSegment = false; return; }
    Segment &s = f->segments.back();
    s.closed = true;
    s.end = std::min<int64_t>(f->lastVoiced + kFrame + kRate * 12 / 100, f->written);
    s.confidence = f->voicedFrames > 0 ? (float)std::clamp((f->snrSum / f->voicedFrames - 6.0) / 24.0, 0.0, 1.0) : 0.0f;
    f->lastEnd = s.end;
    f->inSegment = false;
    double seconds = (double)(s.end - s.start) / kRate;
    if (!f->templates.empty() && seconds >= 0.2 && seconds <= 1.6) {
        int count = (int)(s.end - s.start);
        f->scratch.resize((size_t)count);
        if (lg_front_audio(f, (float)((double)s.start / kRate), (float)((double)s.end / kRate), f->scratch.data(), count) > 0) {
            auto features = mfcc(f->scratch.data(), count);
            float best = 1e9f;
            for (const auto &t : f->templates) best = std::min(best, dtw(features, t));
            s.wake = best <= f->wakeThreshold;
        }
    }
}

/// Voicing: the frame's normalised autocorrelation peak over 80–400 Hz lags (with the previous frame for
/// context). Speech vowels are periodic; drum hits and noise are not.
double periodicity(const LGSpeechFront *f) {
    constexpr int window = 2 * kFrame;
    float x[window];
    std::memcpy(x, f->previousFrame.data(), sizeof(float) * kFrame);
    std::memcpy(x + kFrame, f->frame.data(), sizeof(float) * kFrame);
    double best = 0.0;
    for (int lag = kRate / 400; lag <= kRate / 80; ++lag) {
        double num = 0.0, a = 0.0, b = 0.0;
        for (int i = lag; i < window; ++i) { num += (double)x[i] * x[i - lag]; a += (double)x[i] * x[i]; b += (double)x[i - lag] * x[i - lag]; }
        if (a > 0 && b > 0) best = std::max(best, num / std::sqrt(a * b));
    }
    return best;
}

void analyseFrame(LGSpeechFront *f) {
    double energy = 0.0;
    for (float v : f->frame) energy += (double)v * v;
    double db = 10.0 * std::log10(energy / kFrame + 1e-12);
    if (!f->floorSet) { f->floorDB = std::max(db, -80.0); f->floorSet = true; }
    bool loud = db > f->floorDB + 9.0 && db > -55.0;
    // Periodic (voiced) frames open a segment; loud unvoiced frames (consonants) only hold an open one.
    bool periodic = loud && periodicity(f) >= 0.45;
    bool voiced = f->inSegment ? loud : periodic;
    if (periodic && f->inSegment) ++f->periodicFrames;
    std::memcpy(f->previousFrame.data(), f->frame.data(), sizeof(float) * kFrame);
    // The floor falls fast and rises slowly (2 dB a second), so steady music becomes the floor but speech does not.
    if (db < f->floorDB) f->floorDB = 0.7 * f->floorDB + 0.3 * db;
    else f->floorDB = std::min(db, f->floorDB + 0.02);
    f->recent[(size_t)(f->frameIndex % 5)] = voiced;
    int64_t frameStart = f->frameIndex * kFrame;
    if (voiced) { f->lastVoiced = frameStart; f->snrSum += db - f->floorDB; ++f->voicedFrames; }
    if (!f->inSegment) {
        int count = (int)std::count(f->recent.begin(), f->recent.end(), true);
        if (voiced && count >= 3) {
            int64_t onset = frameStart - 4 * kFrame;
            for (int k = 4; k >= 0; --k) if (f->recent[(size_t)((f->frameIndex - k + 5) % 5)]) { onset = frameStart - k * kFrame; break; }
            Segment s{};
            s.start = std::max<int64_t>(0, onset - kRate * 8 / 100);
            s.end = f->written;
            s.quietBefore = (float)((double)(s.start - f->lastEnd) / kRate);
            if (f->segments.empty() && f->lastEnd == 0) s.quietBefore = (float)((double)s.start / kRate);
            f->segments.push_back(s);
            if (f->segments.size() > 64) f->segments.pop_front();
            f->inSegment = true;
            f->firstVoiced = onset;
            f->unvoicedRun = 0;
            f->snrSum = std::max(0.0, db - f->floorDB);
            f->voicedFrames = 1;
            f->periodicFrames = 1;
        }
    } else {
        f->segments.back().end = f->written;
        f->unvoicedRun = voiced ? 0 : f->unvoicedRun + 1;
        if (f->unvoicedRun >= 25) closeSegment(f);   // 250 ms of quiet ends it
    }
    ++f->frameIndex;
}

} // namespace

extern "C" {

LGSpeechFront *lg_front_create(double inputRate, int ringSeconds) {
    if (!(inputRate >= 8000.0 && inputRate <= 192000.0)) return nullptr;
    auto *f = new LGSpeechFront;
    f->resampler.configure(inputRate);
    f->ring.assign((size_t)(std::max(ringSeconds, 4) * kRate), 0.0f);
    f->scratch.reserve((size_t)(2 * kRate));
    return f;
}

int lg_front_push(LGSpeechFront *f, const float *mic, const float *reference, int frames) {
    if (!f || !mic || frames <= 0) return 0;
    (void)reference; // no echo canceller in 60: hands-free needs headphones
    const size_t size = f->ring.size();
    f->resampler.push(mic, frames, [f, size](float sample) {
        f->ring[(size_t)(f->written % (int64_t)size)] = sample;
        ++f->written;
        f->frame[(size_t)f->frameFill++] = sample;
        if (f->frameFill == kFrame) { f->frameFill = 0; analyseFrame(f); }
    });
    return frames;
}

int lg_front_set_echo_delay(LGSpeechFront *f, float milliseconds) {
    (void)f; (void)milliseconds;
    return 0;
}

int lg_front_segments(LGSpeechFront *f, LGSpeechSegment *out, int capacity) {
    if (!f || !out || capacity <= 0) return 0;
    int64_t oldest = f->written - (int64_t)f->ring.size();
    int n = 0;
    for (size_t i = 0; i < f->segments.size() && n < capacity; ++i) {
        const Segment &s = f->segments[i];
        if (s.start < oldest) continue;
        LGSpeechSegment o{};
        o.start = (float)((double)s.start / kRate);
        o.end = (float)((double)s.end / kRate);
        o.confidence = s.confidence;
        o.quietBefore = std::max(0.0f, s.quietBefore);
        o.closed = s.closed ? 1 : 0;
        int64_t next = i + 1 < f->segments.size() ? f->segments[i + 1].start : f->written;
        o.quietAfter = s.closed ? (float)((double)(next - s.end) / kRate) : 0.0f;
        o.wake = s.wake ? 1 : 0;
        out[n++] = o;
    }
    return n;
}

int lg_front_audio(LGSpeechFront *f, float start, float end, float *pcm16k, int capacity) {
    if (!f || !pcm16k || capacity <= 0 || !(end > start)) return 0;
    int64_t a = (int64_t)std::llround((double)start * kRate), b = (int64_t)std::llround((double)end * kRate);
    int64_t oldest = std::max<int64_t>(0, f->written - (int64_t)f->ring.size());
    a = std::max(a, oldest);
    b = std::min(b, f->written);
    if (b <= a) return 0;
    int count = (int)std::min<int64_t>(b - a, capacity);
    const int64_t size = (int64_t)f->ring.size();
    for (int i = 0; i < count; ++i) pcm16k[i] = f->ring[(size_t)((a + i) % size)];
    return count;
}

float lg_front_level(LGSpeechFront *f) {
    if (!f || f->written == 0) return -120.0f;
    int64_t count = std::min<int64_t>(kRate / 10, f->written);
    double sum = 0.0;
    const int64_t size = (int64_t)f->ring.size();
    for (int64_t i = f->written - count; i < f->written; ++i) {
        float v = f->ring[(size_t)(i % size)];
        sum += (double)v * v;
    }
    return (float)(10.0 * std::log10(sum / (double)count + 1e-12));
}

double lg_front_time(LGSpeechFront *f) { return f ? (double)f->written / kRate : 0.0; }

int lg_front_enroll(LGSpeechFront *f, const float *pcm16k, int frames) {
    if (!f) return 0;
    if (!pcm16k || frames < kRate / 5 || f->templates.size() >= 3) return (int)f->templates.size();
    auto features = mfcc(pcm16k, frames);
    if (features.size() < 10) return (int)f->templates.size();
    f->templates.push_back(std::move(features));
    // Threshold: the spread between the takes, with headroom; one take gets a fixed default.
    float spread = 0.0f;
    int pairs = 0;
    for (size_t i = 0; i < f->templates.size(); ++i)
        for (size_t j = i + 1; j < f->templates.size(); ++j) { spread = std::max(spread, dtw(f->templates[i], f->templates[j])); ++pairs; }
    f->wakeThreshold = pairs > 0 ? spread * 1.25f : 9.0f;
    return (int)f->templates.size();
}

int lg_front_echo(LGSpeechFront *f, LGEchoStats *out) {
    (void)f;
    if (out) std::memset(out, 0, sizeof *out);
    return 0;
}

void lg_front_destroy(LGSpeechFront *f) { delete f; }

int lg_speech_resample(const float *in, int frames, double inputRate, float *out16k, int capacity) {
    if (!in || frames <= 0 || !out16k || capacity <= 0 || !(inputRate >= 8000.0 && inputRate <= 192000.0)) return 0;
    Resampler r;
    r.configure(inputRate);
    int written = 0;
    r.push(in, frames, [&](float v) { if (written < capacity) out16k[written++] = v; });
    // Flush the filter's tail with silence so the last samples come out.
    std::vector<float> tail((size_t)(2 * r.half + 8), 0.0f);
    int64_t expected = (int64_t)std::floor((double)frames / r.step);
    r.push(tail.data(), (int)tail.size(), [&](float v) { if (written < capacity && written < expected) out16k[written++] = v; });
    return written;
}

} // extern "C"
