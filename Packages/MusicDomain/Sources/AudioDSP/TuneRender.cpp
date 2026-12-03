// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 60 · Offline resynthesis engines (GrillaTune.h, group T): graph edits, harmonies and doubles
// rendered from the singer's own voice (architect A2.3, A3).
//
//   LG_TUNE_PSOLA  our TD-PSOLA (PSOLA.hpp, marks from PSOLA.cpp): synthesis marks in target time
//                  spaced by the target period, each taking the grain of the analysis mark nearest
//                  to its source time (the inverse time map), resampled by the formant shift.
//   LG_TUNE_WORLD  WORLD (vendored, modified BSD): CheapTrick and D4C fed with our f0, the target
//                  f0, a frequency-warped envelope for the formant shift, and Synthesis.
//   Time maps      voiced audio follows the map through the engine; everything else (consonants,
//                  breaths, polyphonic takes) is stretched by Signalsmith Stretch (MIT) segment by
//                  segment (exact(), crossfaded); a segment of slope 1 is copied sample for sample.
//
// Only what is edited is resynthesised: the source (or its stretch) passes untouched wherever a
// frame is unvoiced or has no pitch change (|ratio - 1| < 0.5 cent), no formant shift and slope 1;
// edited voiced frames crossfade to the engine's output over 10 ms (the f0 frame interpolation).
// Worker thread only; allocates; single-threaded and deterministic (byte-identical renders for the
// same inputs on one platform; Signalsmith runs with a fixed seed).
#include "GrillaTune.h"
#include "PSOLA.hpp"
#include "VoiceDSP.hpp"
#include "ThirdParty/signalsmith/signalsmith-stretch.h"
#include "world/cheaptrick.h"
#include "world/d4c.h"
#include "world/synthesis.h"

#include <algorithm>
#include <cmath>
#include <vector>

namespace {

constexpr double kChunkSeconds = 15.0;    // engine regions longer than this are rendered in pieces
constexpr double kOverlapSeconds = 0.06;  // crossfade between pieces and between stretch segments

// A monotonic piecewise-linear map from source to target samples, slope 1 outside its points.
struct TimeMap {
    std::vector<double> s, t;
    bool identity = true;
    bool build(const LGTimePoint *points, int count, double rate) {
        s.clear(); t.clear(); identity = true;
        if (!points || count <= 0) return true;
        for (int i = 0; i < count; ++i) {
            double a = points[i].sourceSeconds, b = points[i].targetSeconds;
            if (!std::isfinite(a) || !std::isfinite(b) || a < 0 || b < 0 || a > 7200 || b > 7200) return false;
            if (i > 0 && (a <= s.back() / rate + 1e-9 || b <= t.back() / rate + 1e-9)) return false;
            s.push_back(a * rate);
            t.push_back(b * rate);
            if (std::fabs(a - b) > 1e-9) identity = false;
        }
        return true;
    }
    static double through(const std::vector<double> &x, const std::vector<double> &y, double v) {
        if (v <= x.front()) return y.front() + (v - x.front());
        if (v >= x.back()) return y.back() + (v - x.back());
        size_t i = size_t(std::upper_bound(x.begin(), x.end(), v) - x.begin());
        double w = (v - x[i - 1]) / (x[i] - x[i - 1]);
        return y[i - 1] + w * (y[i] - y[i - 1]);
    }
    double forward(double source) const { return identity ? source : through(s, t, source); }
    double inverse(double target) const { return identity ? target : through(t, s, target); }
    double slope(double source) const {
        if (identity || s.size() < 2 || source < s.front() || source >= s.back()) return 1.0;
        size_t i = size_t(std::upper_bound(s.begin(), s.end(), source) - s.begin());
        return (t[i] - t[i - 1]) / (s[i] - s[i - 1]);
    }
};

struct Planar {  // channel-indexed views for Signalsmith
    std::vector<std::vector<float>> data;
    struct Channel { float *p; float &operator[](int i) { return p[i]; } };
    Channel operator[](int c) { return Channel{data[size_t(c)].data()}; }
};

}  // namespace

struct LGTuneRender {
    double rate = 48000;
    int channels = 1;
    int engine = LG_TUNE_PSOLA;
    int64_t maxFrames = 0;
    std::vector<lgpsola::Mark> marks;
    std::vector<float> region, regionWeight, regionOut, stretchWeight, edit;
    std::vector<double> worldX, worldY, worldLow;
};

// The build-60 gate (architect A2.1, tune_render_test): WORLD builds under -Wall -Wextra -Werror,
// keeps the formant error <= 6 % at +-7 semitones and renders a 3-minute take in <= 10 s.
constexpr bool kWorldPassedGate = false;

int lg_tune_available(int engine) { return engine == LG_TUNE_PSOLA || (engine == LG_TUNE_WORLD && kWorldPassedGate) ? 1 : 0; }

LGTuneRender *lg_tune_create(double rate, int channels, int engine, int maxSeconds) {
    const bool ungated = (engine & LG_TUNE_UNGATED) != 0;
    engine &= ~LG_TUNE_UNGATED;
    if (!(rate >= 8000 && rate <= 192000) || channels < 1 || channels > 2 || maxSeconds < 1 || maxSeconds > 7200 ||
        (engine != LG_TUNE_PSOLA && engine != LG_TUNE_WORLD) || (!ungated && !lg_tune_available(engine)))
        return nullptr;
    LGTuneRender *r = new (std::nothrow) LGTuneRender();
    if (!r) return nullptr;
    r->rate = rate;
    r->channels = channels;
    r->engine = engine;
    r->maxFrames = int64_t(std::ceil(rate * maxSeconds));
    return r;
}

void lg_tune_destroy(LGTuneRender *r) { delete r; }

namespace {

struct Job {
    LGTuneRender *r;
    const float *source;
    int64_t frames;
    const float *hz, *voiced, *target, *formant;
    int f0Frames;
    TimeMap map;
    float *out;
    int64_t outFrames;
    double hop;

    bool voicedAt(int k) const { return k >= 0 && k < f0Frames && std::isfinite(hz[k]) && hz[k] > 0 && (!voiced || voiced[k] >= 0.5f); }
    double ratioAt(int k) const {
        if (!target || !voicedAt(k) || !std::isfinite(target[k]) || target[k] <= 0) return 1.0;
        return double(target[k]) / double(hz[k]);
    }
    double formantAt(int k) const {
        if (!formant || k < 0 || k >= f0Frames || !std::isfinite(formant[k])) return 0.0;
        return std::max(-12.0, std::min(12.0, double(formant[k])));
    }
    // Interpolated (in log) pitch ratio and formant shift at a source sample position.
    double ratio(double position) const {
        double f = position / hop;
        int k = int(std::floor(f));
        double w = f - k;
        return std::exp(std::log(ratioAt(k)) * (1 - w) + std::log(ratioAt(k + 1)) * w);
    }
    double formantShift(double position) const {
        double f = position / hop;
        int k = int(std::floor(f));
        double w = f - k;
        return formantAt(k) * (1 - w) + formantAt(k + 1) * w;
    }
    double sample(int c, double position) const {  // Hermite read of channel c, zeros outside
        const int64_t base = int64_t(std::floor(position));
        const float t = float(position - double(base));
        auto at = [&](int64_t i) { return (i < 0 || i >= frames) ? 0.0f : source[i * r->channels + c]; };
        return lgpsola::hermite(at(base - 1), at(base), at(base + 1), at(base + 2), t);
    }
};

// The background: the source on the target time line (a copy, shifted copies or Signalsmith).
void background(Job &job) {
    const int ch = job.r->channels;
    if (job.map.identity) {
        for (int64_t i = 0; i < job.outFrames * ch; ++i) job.out[i] = i < job.frames * ch ? job.source[i] : 0.0f;
        return;
    }
    std::fill(job.out, job.out + job.outFrames * ch, 0.0f);
    std::vector<float> &weight = job.r->stretchWeight;
    weight.assign(size_t(job.outFrames), 0.0f);
    // Segments in source samples: before the first point, between points, after the last.
    std::vector<double> edges;
    edges.push_back(std::min(0.0, job.map.s.front()));
    for (double v : job.map.s) edges.push_back(v);
    edges.push_back(std::max(double(job.frames), job.map.s.back()));
    const double overlap = kOverlapSeconds * job.r->rate;
    for (size_t k = 0; k + 1 < edges.size(); ++k) {
        const double sa = edges[k], sb = edges[k + 1];
        if (sb - sa < 1) continue;
        const double ta = job.map.forward(sa), tb = job.map.forward(sb);
        const double slope = (tb - ta) / (sb - sa);
        // The piece covers the segment plus an overlap on each side (in target samples).
        const double margin = overlap / std::min(1.0, slope);
        const double s0 = std::max(0.0, sa - margin), s1 = std::min(double(job.frames), sb + margin);
        if (s1 - s0 < 1) continue;
        auto weightAt = [&](double t) {  // linear ramps of `overlap` centred on ta and tb
            double w = 1.0;
            if (k > 0) w = std::min(w, std::max(0.0, (t - (ta - overlap / 2)) / overlap));
            if (k + 2 < edges.size()) w = std::min(w, std::max(0.0, ((tb + overlap / 2) - t) / overlap));
            return w;
        };
        if (std::fabs(slope - 1.0) < 1e-9) {
            const double offset = ta - sa;
            for (int64_t s = int64_t(std::ceil(s0)); s < int64_t(s1); ++s) {
                const int64_t t = s + int64_t(std::llround(offset));
                if (t < 0 || t >= job.outFrames) continue;
                const float w = float(weightAt(double(t)));
                if (w <= 0) continue;
                for (int c = 0; c < ch; ++c) job.out[t * ch + c] += w * job.source[s * ch + c];
                weight[size_t(t)] += w;
            }
            continue;
        }
        const int inputSamples = int(std::lround(s1 - s0));
        const int outputSamples = std::max(1, int(std::lround((s1 - s0) * slope)));
        Planar in, outp;
        in.data.assign(size_t(ch), std::vector<float>(size_t(inputSamples), 0.0f));
        outp.data.assign(size_t(ch), std::vector<float>(size_t(outputSamples), 0.0f));
        const int64_t first = int64_t(std::lround(s0));
        for (int i = 0; i < inputSamples; ++i)
            for (int c = 0; c < ch; ++c) in.data[size_t(c)][size_t(i)] = (first + i) < job.frames ? job.source[(first + i) * ch + c] : 0.0f;
        signalsmith::stretch::SignalsmithStretch<float> stretch(0x4c475354L);
        stretch.presetDefault(ch, float(job.r->rate));
        bool done = stretch.exact(in, inputSamples, outp, outputSamples);
        if (!done) {  // too short for the stretcher: linear resampling
            for (int i = 0; i < outputSamples; ++i) {
                double p = double(i) / slope;
                int b = int(p);
                double f = p - b;
                for (int c = 0; c < ch; ++c) {
                    float a0 = b < inputSamples ? in.data[size_t(c)][size_t(b)] : 0.0f, a1 = b + 1 < inputSamples ? in.data[size_t(c)][size_t(b + 1)] : 0.0f;
                    outp.data[size_t(c)][size_t(i)] = float(a0 + (a1 - a0) * f);
                }
            }
        }
        // The piece is stretched uniformly by this segment's slope, so its source sample sa must land on
        // ta (the margin before sa follows this slope too, not the previous segment's).
        const double t0 = ta - (sa - double(first)) * slope;
        for (int i = 0; i < outputSamples; ++i) {
            const int64_t t = int64_t(std::llround(t0)) + i;
            if (t < 0 || t >= job.outFrames) continue;
            const float w = float(weightAt(double(t)));
            if (w <= 0) continue;
            for (int c = 0; c < ch; ++c) job.out[t * ch + c] += w * outp.data[size_t(c)][size_t(i)];
            weight[size_t(t)] += w;
        }
    }
    for (int64_t t = 0; t < job.outFrames; ++t)
        if (weight[size_t(t)] > 1e-6f && std::fabs(weight[size_t(t)] - 1.0f) > 1e-6f)
            for (int c = 0; c < ch; ++c) job.out[t * ch + c] /= weight[size_t(t)];
}

// PSOLA over target samples [a, b) into job.r->region (channels interleaved) and regionWeight.
// False when there is nothing to render from (no marks): the source stays there.
bool psolaRegion(Job &job, int64_t a, int64_t b) {
    LGTuneRender &r = *job.r;
    const int ch = r.channels;
    const int64_t length = b - a;
    r.region.assign(size_t(length * ch), 0.0f);
    r.regionWeight.assign(size_t(length), 0.0f);
    if (r.marks.empty()) return false;
    auto nearest = [&](double s) -> const lgpsola::Mark & {
        auto it = std::lower_bound(r.marks.begin(), r.marks.end(), s, [](const lgpsola::Mark &m, double v) { return double(m.position) < v; });
        if (it == r.marks.end()) return r.marks.back();
        if (it == r.marks.begin()) return *it;
        auto prev = it - 1;
        return (s - double(prev->position)) <= (double(it->position) - s) ? *prev : *it;
    };
    // Start on the mark nearest to the region's source start, mapped to target time.
    const lgpsola::Mark &start = nearest(job.map.inverse(double(a)));
    double ts = job.map.forward(double(start.position));
    while (ts > double(a) - 2.0 * start.period) ts -= double(start.period) / std::max(0.25, job.ratio(job.map.inverse(ts)));
    for (int guard = 0; ts < double(b) + 2.0 * start.period && guard < 10000000; ++guard) {
        const double s = job.map.inverse(ts);
        const lgpsola::Mark &m = nearest(s);
        const double hzSource = lgpsola::hzAt(job.hz, job.voiced, job.f0Frames, s, r.rate);
        const double ratio = job.ratio(s);
        const double resample = std::pow(2.0, job.formantShift(s) / 12.0);
        const double h = double(m.period) / resample;
        const int64_t first = std::max<int64_t>(a, int64_t(std::ceil(ts - h))), last = std::min<int64_t>(b - 1, int64_t(std::floor(ts + h)));
        lgpsola::grain(ts, double(m.position), h, resample, first, last, [&](int64_t i, float w, double pos) {
            const size_t slot = size_t(i - a);
            r.regionWeight[slot] += w;
            for (int c = 0; c < ch; ++c) r.region[slot * size_t(ch) + size_t(c)] += w * float(job.sample(c, pos));
        });
        const double outHz = (hzSource > 0 ? hzSource : r.rate / double(m.period)) * ratio;
        ts += r.rate / std::max(20.0, outHz);
    }
    for (int64_t i = 0; i < length; ++i) {
        const float norm = 1.0f / std::max(1.0f, r.regionWeight[size_t(i)]);
        for (int c = 0; c < ch; ++c) r.region[size_t(i * ch + c)] *= norm;
    }
    return true;
}

// WORLD over target samples [a, b) into job.r->region. False when the source span is too short.
bool worldRegion(Job &job, int64_t a, int64_t b) {
    LGTuneRender &r = *job.r;
    const int ch = r.channels;
    const int64_t length = b - a;
    r.region.assign(size_t(length * ch), 0.0f);
    const int fs = int(std::lround(r.rate));
    const double hop = job.hop;
    const double pad = 0.1 * r.rate;
    const int64_t s0 = std::max<int64_t>(0, int64_t(std::floor(job.map.inverse(double(a)) - pad)));
    const int64_t s1 = std::min<int64_t>(job.frames, int64_t(std::ceil(job.map.inverse(double(b)) + pad)));
    if (s1 - s0 < int64_t(4 * hop)) return false;
    const int analysisFrames = int((s1 - s0) / int64_t(hop)) + 1;
    std::vector<double> positions(static_cast<size_t>(analysisFrames)), f0(static_cast<size_t>(analysisFrames));
    for (int j = 0; j < analysisFrames; ++j) {
        positions[size_t(j)] = j * 0.01;
        const double s = double(s0) + j * hop;
        const int k = int(std::lround(s / hop));
        f0[size_t(j)] = job.voicedAt(k) ? lgpsola::hzAt(job.hz, job.voiced, job.f0Frames, s, r.rate) : 0.0;
    }
    CheapTrickOption cheap;
    InitializeCheapTrickOption(fs, &cheap);
    // WORLD's default floor (71 Hz) keeps the FFT at 2048 points at 48 kHz (60 Hz would double it).
    cheap.fft_size = GetFFTSizeForCheapTrick(fs, &cheap);
    const int bins = cheap.fft_size / 2 + 1;
    D4COption d4c;
    InitializeD4COption(&d4c);
    // D4C, WORLD's slowest stage, runs on a 16 kHz copy: aperiodicity is a coarse band quantity,
    // and the bins above 8 kHz take its top band. That cuts the render time by about 40 %.
    const int apRate = fs > 16000 ? 16000 : fs;
    CheapTrickOption cheapLow;
    InitializeCheapTrickOption(apRate, &cheapLow);
    const int apFFT = GetFFTSizeForCheapTrick(apRate, &cheapLow), apBins = apFFT / 2 + 1;
    std::vector<double> aperLow(size_t(analysisFrames) * size_t(apBins));
    std::vector<double *> apLow(static_cast<size_t>(analysisFrames));
    for (int j = 0; j < analysisFrames; ++j) apLow[size_t(j)] = &aperLow[size_t(j) * size_t(apBins)];
    std::vector<int> apIndex(static_cast<size_t>(bins));
    std::vector<double> apWeight(static_cast<size_t>(bins));
    for (int bin = 0; bin < bins; ++bin) {
        const double low = double(bin) * fs / cheap.fft_size / (double(apRate) / apFFT);
        const double clamped = std::min(double(apBins - 1), low);
        apIndex[size_t(bin)] = std::min(apBins - 2, int(std::floor(clamped)));
        apWeight[size_t(bin)] = clamped - apIndex[size_t(bin)];
    }
    lgvoice::Resampler down;
    const int targetFrames = int(length / int64_t(hop)) + 2;
    std::vector<double> spectra(size_t(analysisFrames) * size_t(bins)), aper(size_t(analysisFrames) * size_t(bins));
    std::vector<double *> sp(static_cast<size_t>(analysisFrames)), ap(static_cast<size_t>(analysisFrames));
    std::vector<double> spT(size_t(targetFrames) * size_t(bins)), apT(size_t(targetFrames) * size_t(bins)), f0T(static_cast<size_t>(targetFrames));
    std::vector<double *> spTp(static_cast<size_t>(targetFrames)), apTp(static_cast<size_t>(targetFrames));
    for (int j = 0; j < analysisFrames; ++j) { sp[size_t(j)] = &spectra[size_t(j) * size_t(bins)]; ap[size_t(j)] = &aper[size_t(j) * size_t(bins)]; }
    for (int i = 0; i < targetFrames; ++i) { spTp[size_t(i)] = &spT[size_t(i) * size_t(bins)]; apTp[size_t(i)] = &apT[size_t(i) * size_t(bins)]; }
    r.worldX.assign(size_t(s1 - s0), 0.0);
    r.worldY.assign(size_t(length), 0.0);
    for (int c = 0; c < ch; ++c) {
        for (int64_t i = s0; i < s1; ++i) r.worldX[size_t(i - s0)] = job.source[i * ch + c];
        CheapTrick(r.worldX.data(), int(s1 - s0), fs, positions.data(), f0.data(), analysisFrames, &cheap, sp.data());
        if (apRate == fs) {
            r.worldLow.assign(r.worldX.begin(), r.worldX.end());
        } else {
            down.init(fs, apRate, 16);
            const int64_t want = int64_t(std::ceil(double(s1 - s0) * apRate / fs));
            r.worldLow.clear();
            auto sink = [&](float v) { if (int64_t(r.worldLow.size()) < want) r.worldLow.push_back(v); };
            for (double v : r.worldX) down.push(float(v), sink);
            for (int i = 0; int64_t(r.worldLow.size()) < want && i < 4 * down.half + 64; ++i) down.push(0.0f, sink);
            while (int64_t(r.worldLow.size()) < want) r.worldLow.push_back(0.0);
        }
        D4C(r.worldLow.data(), int(r.worldLow.size()), apRate, positions.data(), f0.data(), analysisFrames, apFFT, &d4c, apLow.data());
        for (int j = 0; j < analysisFrames; ++j)
            for (int bin = 0; bin < bins; ++bin) {
                const int b0 = apIndex[size_t(bin)];
                const double u = apWeight[size_t(bin)];
                ap[size_t(j)][bin] = apLow[size_t(j)][b0] * (1 - u) + apLow[size_t(j)][b0 + 1] * u;
            }
        for (int i = 0; i < targetFrames; ++i) {
            const double s = job.map.inverse(double(a) + i * hop);
            const double jf = std::max(0.0, std::min(double(analysisFrames - 1), (s - double(s0)) / hop));
            const int j0 = int(std::floor(jf)), j1 = std::min(analysisFrames - 1, j0 + 1);
            const double w = jf - j0;
            const int k = int(std::lround(s / hop));
            const double source = job.voicedAt(k) ? lgpsola::hzAt(job.hz, job.voiced, job.f0Frames, s, r.rate) : 0.0;
            f0T[size_t(i)] = source > 0 ? source * job.ratio(s) : 0.0;
            const double warp = std::pow(2.0, job.formantShift(s) / 12.0);
            for (int bin = 0; bin < bins; ++bin) {
                const double from = std::min(double(bins - 1), double(bin) / warp);  // the envelope moves up by `warp`
                const int b0 = int(std::floor(from)), b1 = std::min(bins - 1, b0 + 1);
                const double u = from - b0;
                const double e0 = sp[size_t(j0)][b0] * (1 - u) + sp[size_t(j0)][b1] * u, e1 = sp[size_t(j1)][b0] * (1 - u) + sp[size_t(j1)][b1] * u;
                spTp[size_t(i)][bin] = std::max(1e-16, e0 * (1 - w) + e1 * w);
                apTp[size_t(i)][bin] = ap[size_t(j0)][bin] * (1 - w) + ap[size_t(j1)][bin] * w;
            }
        }
        Synthesis(f0T.data(), targetFrames, spTp.data(), apTp.data(), cheap.fft_size, 10.0, fs, int(length), r.worldY.data());
        for (int64_t i = 0; i < length; ++i) r.region[size_t(i * ch + c)] = float(r.worldY[size_t(i)]);
    }
    return true;
}

}  // namespace

int lg_tune_render(LGTuneRender *r, const float *source, int frames, const float *sourceHz, const float *voiced, int f0Frames,
                   const float *targetHz, const float *formantSemitones, const LGTimePoint *timeMap, int timePoints,
                   float *out, int capacity) {
    if (!r || !source || frames <= 0 || int64_t(frames) > r->maxFrames || !sourceHz || f0Frames <= 0 || !out || capacity <= 0) return 0;
    Job job{r, source, frames, sourceHz, voiced, targetHz, formantSemitones, f0Frames, TimeMap{}, out, 0, r->rate * 0.01};
    if (!job.map.build(timeMap, timePoints, r->rate)) return 0;
    const int64_t length = int64_t(std::llround(job.map.forward(double(frames))));
    if (length <= 0) return 0;
    job.outFrames = std::min<int64_t>(length, capacity);
    background(job);
    // Frames the engine renders: voiced, and pitch, formant or time edited.
    std::vector<float> &edit = r->edit;
    edit.assign(size_t(f0Frames) + 2, 0.0f);
    bool any = false;
    for (int k = 0; k < f0Frames; ++k) {
        if (!job.voicedAt(k)) continue;
        const bool pitch = std::fabs(1200.0 * std::log2(job.ratioAt(k))) >= 0.5;
        const bool shift = std::fabs(job.formantAt(k)) > 1e-6;
        const bool time = std::fabs(job.map.slope(k * job.hop) - 1.0) > 1e-9;
        if (pitch || shift || time) { edit[size_t(k)] = 1.0f; any = true; }
    }
    if (!any) return int(job.outFrames);
    if (r->engine == LG_TUNE_PSOLA) lgpsola::findMarks(source, frames, r->channels, r->rate, sourceHz, voiced, f0Frames, r->marks);
    auto gainAt = [&](int64_t t) {  // the edit share at a target sample (linear between f0 frames)
        const double f = job.map.inverse(double(t)) / job.hop;
        const int k = int(std::floor(f));
        if (k < -1 || k >= f0Frames) return 0.0f;
        const double w = f - k;
        const float e0 = k >= 0 ? edit[size_t(k)] : 0.0f, e1 = k + 1 < f0Frames ? edit[size_t(k + 1)] : 0.0f;
        return float(e0 * (1 - w) + e1 * w);
    };
    // Regions: runs of edited frames (bridging two frames), in target samples, cut into pieces.
    const int ch = r->channels;
    const int64_t chunk = int64_t(kChunkSeconds * r->rate), overlap = int64_t(kOverlapSeconds * r->rate);
    int k = 0;
    while (k < f0Frames) {
        if (edit[size_t(k)] <= 0) { ++k; continue; }
        int k1 = k;
        for (int j = k + 1; j < f0Frames; ++j) {
            if (edit[size_t(j)] > 0) k1 = j;
            else if (j - k1 > 2) break;
        }
        const int64_t a = std::max<int64_t>(0, int64_t(std::floor(job.map.forward((k - 1) * job.hop))));
        const int64_t b = std::min<int64_t>(job.outFrames, int64_t(std::ceil(job.map.forward((k1 + 1) * job.hop))) + 1);
        k = k1 + 1;
        if (b <= a) continue;
        std::vector<float> &acc = r->regionOut;
        if (r->engine == LG_TUNE_PSOLA) {
            if (!psolaRegion(job, a, b)) continue;
            acc = r->region;
        } else {
            // WORLD keeps a spectrum per frame, so long regions go in pieces with complementary
            // linear crossfades of 2 x overlap.
            acc.assign(size_t((b - a) * ch), 0.0f);
            bool rendered = true;
            for (int64_t pa = a; pa < b && rendered; pa += chunk) {
                const int64_t qa = std::max(a, pa - overlap), qb = std::min(b, pa + chunk + overlap);
                rendered = worldRegion(job, qa, qb);
                for (int64_t t = qa; t < qb; ++t) {
                    double w = 1.0;
                    if (pa > a) w = std::min(w, double(t - (pa - overlap)) / double(2 * overlap));
                    if (pa + chunk < b) w = std::min(w, double((pa + chunk + overlap) - t) / double(2 * overlap));
                    w = std::max(0.0, std::min(1.0, w));
                    for (int c = 0; c < ch; ++c) acc[size_t((t - a) * ch + c)] += float(w) * r->region[size_t((t - qa) * ch + c)];
                }
            }
            if (!rendered) continue;
        }
        for (int64_t t = a; t < b; ++t) {
            const float g = gainAt(t);
            if (g <= 0) continue;
            for (int c = 0; c < ch; ++c) {
                float &o = out[t * ch + c];
                o += (acc[size_t((t - a) * ch + c)] - o) * g;
            }
        }
    }
    return int(job.outFrames);
}
