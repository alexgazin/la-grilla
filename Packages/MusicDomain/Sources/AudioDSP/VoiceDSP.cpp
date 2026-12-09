// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 59 · Voice → MIDI v2 DSP (GrillaVoice.h), group E.
//
// Analyzer: 16 kHz resampling, pYIN candidates (Mauch & Dixon 2014) decoded by a fixed-lag HMM
// Viterbi, SuperFlux onsets (Böck & Widmer 2013), per-frame and per-onset beatbox features, chroma
// from a peak-picked log-frequency spectrum, and (chords mode) a Klapuri (2006) iterative
// harmonic-subtraction note draft or the Basic Pitch port. Everything is allocated in
// lg_voice_create; push/finish/readers only touch preallocated memory.
//
// Live follower: causal YIN (512 window, hop 64) with hysteresis note on/off and bends.
#include "GrillaVoice.h"
#include "VoiceDSP.hpp"
#include "BasicPitch.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <new>
#include <vector>

using namespace lgvoice;

namespace {

constexpr int kRate = LG_VOICE_RATE;
constexpr int kHop = LG_VOICE_HOP;          // 10 ms analysis frames
constexpr int kWin = 1024;                  // YIN frame (64 ms)
constexpr int kTauMax = 291;                // 55 Hz
constexpr int kTauMin = 4;                  // 4 kHz
constexpr int kIntegration = kWin - kTauMax - 1;  // 732
constexpr int kSN = 512, kSHop = 80;        // STFT for onsets and features (5 ms)
constexpr int kCN = 4096, kCHop = 640;      // chroma / Klapuri (40 ms)
constexpr int kStates = 360;                // 20-cent bins from 55 Hz
constexpr int kJump = 25;
constexpr int kLag = 100;                   // fixed-lag decoding, 1 s
constexpr int kMaxCand = 32;
constexpr int kRingSize = 16384;
constexpr float kNeg = -1e30f;
constexpr double kMinF0 = 55.0;
constexpr int kOnsetLookahead = 12;         // STFT frames
constexpr int kPolyVoices = 4;
// Band edges (Hz) for the per-onset features: band 0 is "low" (< 150 Hz), bands 6–7 "high" (> 5 kHz).
constexpr int kBands = 8;
constexpr float kBandEdge[kBands + 1] = {0, 150, 300, 600, 1200, 2500, 5000, 6500, 8001};

inline float dbOf(float rms) { return 20.0f * std::log10(std::max(rms, 1e-9f)); }
inline float midiOf(float hz) { return 69.0f + 12.0f * std::log2(hz / 440.0f); }
inline int binOf(double hz) {
    int b = int(std::lround(60.0 * std::log2(hz / kMinF0)));
    return b < 0 ? 0 : (b >= kStates ? kStates - 1 : b);
}

struct Candidate { float freq, prob; int bin; };

// Regularised incomplete beta CDF of Beta(a, b) at the 100 thresholds 0.01 … 1 (Simpson).
void betaWeights(double a, double b, float *weights) {
    const int steps = 20000;
    std::vector<double> cdf(size_t(steps + 1), 0.0);
    auto pdf = [&](double x) { return (x <= 0 || x >= 1) ? 0.0 : std::pow(x, a - 1) * std::pow(1 - x, b - 1); };
    double total = 0;
    for (int i = 1; i <= steps; ++i) {
        double x0 = double(i - 1) / steps, x1 = double(i) / steps, xm = 0.5 * (x0 + x1);
        total += (pdf(x0) + 4 * pdf(xm) + pdf(x1)) * (x1 - x0) / 6.0;
        cdf[size_t(i)] = total;
    }
    double previous = 0;
    for (int t = 1; t <= 100; ++t) {
        double c = cdf[size_t(t * steps / 100)] / total;
        weights[t - 1] = float(c - previous);
        previous = c;
    }
}

}  // namespace

struct LGVoiceAnalyzer {
    int mode = 0;
    int inRate = 0;
    int maxSeconds = 0;
    int64_t inputSamples = 0, maxInput = 0;
    bool finished = false;
    Resampler resampler;

    // 16 kHz stream
    std::vector<float> ring;
    int64_t n16 = 0;
    double dcX = 0, dcY = 0;
    int64_t total16 = -1;     // set at finish

    // limits
    int maxFrames = 0, maxStft = 0, maxChroma = 0, maxOnsets = 0, maxNotes = 0;

    // FFTs and windows
    FFT fftYin, fftStft, fftChroma;
    std::vector<float> hannS, hannC;
    std::vector<float> re, im, re2, im2;
    std::vector<double> prefix;
    std::vector<float> cmnd;
    float beta[100] = {};

    // STFT outputs (per 5 ms frame)
    int64_t stftDone = 0;
    std::vector<float> odf, env5, env10, power, centroid, lowR, highR, flat, zc, whistleF, whistleD;
    std::vector<float> bands;               // maxStft × kBands band powers (onset "new energy" features)
    int nBands = 0;
    std::vector<int32_t> bandLo, bandHi;    // triangular log filterbank (bins)
    std::vector<float> bandW;               // weights, concatenated
    std::vector<int32_t> bandOff;
    std::vector<float> logSpec;             // (lag+1) × nBands ring
    int64_t onsetChecked = 0;
    std::vector<float> scratch;
    std::vector<float> onsetT, onsetS;
    std::vector<int32_t> onsetM;
    int onsetCount = 0;
    float envMax = 0;                       // loudest 5 ms envelope so far (relative onset gate)

    // YIN / HMM
    int64_t yinDone = 0;
    std::vector<LGVoiceFrame> frames;
    int64_t decoded = 0;
    std::vector<float> deltaV, deltaU, newV, newU;
    std::vector<int16_t> back;              // (kLag + 1) × 2 × kStates
    std::vector<Candidate> cand;            // (kLag + 1) × kMaxCand
    std::vector<int32_t> candCount;         // kLag + 1
    float logTri[2 * kJump + 1] = {};
    float logStay = 0, logSwitch = 0;

    // chroma / Klapuri
    int64_t chromaDone = 0;
    std::vector<float> chroma;              // maxChroma × 12
    std::vector<float> cBinMidi;            // per FFT bin
    std::vector<float> mag;
    std::vector<float> polyPitch, polySal;  // maxChroma × kPolyVoices
    std::vector<int32_t> polyCount;
    std::vector<float> whiten, residual;
    std::vector<float> erbCenter;
    // outputs computed on read
    std::vector<LGVoiceNote> notes, polyNotes;
    std::vector<float> midiS, smooth;
    std::vector<int32_t> marks;
    BasicPitch *basic = nullptr;

    ~LGVoiceAnalyzer() { delete basic; }

    bool init(double rate, int voiceMode, int seconds);
    void push16(float x);
    void processReady();
    void stftFrame(int64_t m);
    void yinFrame(int64_t k);
    void chromaFrame(int64_t c);
    void pickOnsets(int64_t upTo);
    void emit(int64_t frame, int state, const Candidate *list, int count);
    void flushDecoder();
    bool chords() const { return mode == LG_VOICE_CHORDS || mode == LG_VOICE_CHORDS_LITE; }
    float sample(int64_t i) const { return (i < 0 || (total16 >= 0 && i >= total16)) ? 0.0f : ring[size_t(i & (kRingSize - 1))]; }
    int segmentNotes();
    int buildPolyNotes();
    void onsetFeatures(int index, LGVoiceOnset &out) const;
};

bool LGVoiceAnalyzer::init(double rate, int voiceMode, int seconds) {
    mode = voiceMode;
    inRate = int(std::lround(rate));
    maxSeconds = seconds;
    maxInput = int64_t(seconds) * inRate;
    if (!resampler.init(inRate, kRate, 24)) return false;
    ring.assign(kRingSize, 0.0f);
    maxFrames = seconds * 100 + 4;
    maxStft = seconds * 200 + 8;
    maxChroma = seconds * 25 + 4;
    maxOnsets = seconds * 26 + 16;
    maxNotes = seconds * 20 + 16;
    if (!fftYin.init(kWin) || !fftStft.init(kSN) || !fftChroma.init(kCN)) return false;
    hannS.resize(kSN);
    for (int i = 0; i < kSN; ++i) hannS[size_t(i)] = float(0.5 - 0.5 * std::cos(2 * kPi * i / kSN));
    hannC.resize(kCN);
    for (int i = 0; i < kCN; ++i) hannC[size_t(i)] = float(0.5 - 0.5 * std::cos(2 * kPi * i / kCN));
    re.assign(kCN, 0); im.assign(kCN, 0); re2.assign(kCN, 0); im2.assign(kCN, 0);
    prefix.assign(kWin + 1, 0);
    cmnd.assign(kTauMax + 2, 1.0f);
    betaWeights(2.0, 11.333, beta);

    for (auto *v : {&odf, &env5, &env10, &power, &centroid, &lowR, &highR, &flat, &zc, &whistleF, &whistleD}) v->assign(size_t(maxStft), 0.0f);
    bands.assign(size_t(maxStft) * kBands, 0.0f);
    // Log filterbank: 24 bands per octave from 40 Hz to 7.8 kHz, triangular on magnitude bins;
    // bands that collapse onto the same bins are dropped (as SuperFlux does at low resolution).
    {
        std::vector<double> centers;
        for (double f = 40.0; f < 7800.0; f *= std::pow(2.0, 1.0 / 24.0)) centers.push_back(f);
        std::vector<int> binsC;
        for (double f : centers) {
            int b = int(std::lround(f / (double(kRate) / kSN)));
            if (binsC.empty() || b > binsC.back()) binsC.push_back(b);
        }
        nBands = int(binsC.size()) - 2;
        bandOff.assign(size_t(nBands + 1), 0);
        for (int i = 0; i < nBands; ++i) {
            int lo = binsC[size_t(i)], mid = binsC[size_t(i + 1)], hi = binsC[size_t(i + 2)];
            bandLo.push_back(lo); bandHi.push_back(hi);
            for (int b = lo; b <= hi; ++b) {
                double w = b <= mid ? (mid == lo ? 1.0 : double(b - lo) / (mid - lo)) : (hi == mid ? 1.0 : double(hi - b) / (hi - mid));
                bandW.push_back(float(w));
            }
            bandOff[size_t(i + 1)] = int32_t(bandW.size());
        }
    }
    logSpec.assign(size_t(3 * nBands), 0.0f);
    scratch.assign(256, 0.0f);
    onsetT.assign(size_t(maxOnsets), 0); onsetS.assign(size_t(maxOnsets), 0); onsetM.assign(size_t(maxOnsets), 0);

    frames.assign(size_t(maxFrames), LGVoiceFrame{});
    deltaV.assign(kStates, kNeg); deltaU.assign(kStates, 0); newV.assign(kStates, kNeg); newU.assign(kStates, 0);
    back.assign(size_t((kLag + 1) * 2 * kStates), 0);
    cand.assign(size_t((kLag + 1) * kMaxCand), Candidate{0, 0, 0});
    candCount.assign(kLag + 1, 0);
    double norm = 0;
    for (int d = -kJump; d <= kJump; ++d) norm += double(kJump + 1 - std::abs(d));
    for (int d = -kJump; d <= kJump; ++d) logTri[d + kJump] = float(std::log(double(kJump + 1 - std::abs(d)) / norm));
    logStay = float(std::log(0.99));
    logSwitch = float(std::log(0.01));

    chroma.assign(size_t(maxChroma * 12), 0.0f);
    cBinMidi.assign(kCN / 2 + 1, 0.0f);
    for (int b = 1; b <= kCN / 2; ++b) cBinMidi[size_t(b)] = midiOf(float(b) * float(kRate) / kCN);
    mag.assign(kCN / 2 + 1, 0.0f);
    polyPitch.assign(size_t(maxChroma * kPolyVoices), 0); polySal.assign(size_t(maxChroma * kPolyVoices), 0);
    polyCount.assign(size_t(maxChroma), 0);
    whiten.assign(kCN / 2 + 1, 0); residual.assign(kCN / 2 + 1, 0);
    for (int b = 0; b < 32; ++b) erbCenter.push_back(float(229.0 * (std::pow(10.0, (b + 1) / 21.4) - 1.0)));

    notes.assign(size_t(maxNotes), LGVoiceNote{});
    polyNotes.assign(size_t(maxNotes * kPolyVoices), LGVoiceNote{});
    midiS.assign(size_t(maxFrames), 0); smooth.assign(size_t(maxFrames), 0); marks.assign(size_t(maxFrames), 0);
    if (mode == LG_VOICE_CHORDS && BasicPitch::available()) {
        basic = new (std::nothrow) BasicPitch();
        if (basic && !basic->init(rate, seconds, false)) { delete basic; basic = nullptr; }
    }
    return true;
}

void LGVoiceAnalyzer::push16(float x) {
    if (total16 >= 0 && n16 >= total16) x = 0;
    // DC blocker (≈ 13 Hz).
    double y = double(x) - dcX + 0.995 * dcY;
    dcX = x; dcY = y;
    ring[size_t(n16 & (kRingSize - 1))] = float(y);
    ++n16;
    processReady();
}

void LGVoiceAnalyzer::processReady() {
    // After finish the frame counts are fixed: K analysis frames, 2K STFT frames, C chroma frames.
    int64_t limK = maxFrames, limM = maxStft, limC = maxChroma;
    if (total16 >= 0) {
        limK = std::min<int64_t>(limK, (total16 - 1) / kHop + 1);
        limM = std::min<int64_t>(limM, 2 * limK);
        limC = std::min<int64_t>(limC, (total16 - 1) / kCHop + 1);
    }
    // STFT frame m is centred at 80 m and needs samples up to 80 m + 256.
    while (stftDone < limM && stftDone * kSHop + kSN / 2 <= n16) stftFrame(stftDone++);
    pickOnsets(stftDone - kOnsetLookahead);
    while (yinDone < limK && yinDone * kHop + kWin / 2 <= n16 && stftDone > 2 * yinDone + 1) yinFrame(yinDone++);
    while (chromaDone < limC && chromaDone * kCHop + kCN / 2 <= n16) chromaFrame(chromaDone++);
}

void LGVoiceAnalyzer::stftFrame(int64_t m) {
    int64_t start = m * kSHop - kSN / 2;
    double e5 = 0, e10 = 0;
    int crossings = 0;
    float previous = sample(m * kSHop - 1);
    for (int j = 0; j < kSN; ++j) {
        float x = sample(start + j);
        re[size_t(j)] = x * hannS[size_t(j)];
        im[size_t(j)] = 0;
        int rel = j - kSN / 2;
        if (rel >= -40 && rel < 40) e5 += double(x) * x;
        if (rel >= -80 && rel < 80) e10 += double(x) * x;
        if (rel >= 0 && rel < kSHop) {
            if ((x >= 0) != (previous >= 0)) ++crossings;
            previous = x;
        }
    }
    fftStft.forward(re.data(), im.data());
    const float binHz = float(kRate) / kSN;
    double total = 0, weighted = 0, low = 0, high = 0, logSum = 0, flatSum = 0;
    int flatCount = 0, peakBin = -1;
    float peakPow = 0;
    for (int b = 0; b <= kSN / 2; ++b) {
        float p = re[size_t(b)] * re[size_t(b)] + im[size_t(b)] * im[size_t(b)];
        re2[size_t(b)] = p;
        im2[size_t(b)] = std::sqrt(p);
        float f = float(b) * binHz;
        {
            int band = 0;
            while (band + 1 < kBands && f >= kBandEdge[band + 1]) ++band;
            bands[size_t(m) * kBands + size_t(band)] += p;
        }
        total += p;
        weighted += double(p) * f;
        if (f < 150.0f) low += p;
        if (f > 5000.0f) high += p;
        if (f >= 100.0f && f <= 7500.0f) {
            logSum += std::log(double(p) + 1e-12);
            flatSum += p;
            ++flatCount;
            if (f >= 800.0f && p > peakPow) { peakPow = p; peakBin = b; }
        }
    }
    size_t mi = size_t(m);
    env5[mi] = float(std::sqrt(e5 / 80.0));
    env10[mi] = float(std::sqrt(e10 / 160.0));
    power[mi] = float(total);
    zc[mi] = float(crossings);
    bool audible = total > 1e-9;
    centroid[mi] = audible ? float(weighted / total) : 0.0f;
    lowR[mi] = audible ? float(low / total) : 0.0f;
    highR[mi] = audible ? float(high / total) : 0.0f;
    double am = flatCount ? flatSum / flatCount : 0;
    flat[mi] = (audible && am > 0) ? float(std::exp(logSum / flatCount) / (am + 1e-12)) : 0.0f;
    // Whistle: one dominant spectral peak above 800 Hz.
    whistleF[mi] = 0; whistleD[mi] = 0;
    if (audible && peakBin > 1 && peakBin < kSN / 2 - 1 && flatSum > 0) {
        double around = 0;
        for (int b = peakBin - 2; b <= peakBin + 2; ++b) around += re2[size_t(b)];
        float l = std::log(re2[size_t(peakBin - 1)] + 1e-12f), c = std::log(re2[size_t(peakBin)] + 1e-12f), r = std::log(re2[size_t(peakBin + 1)] + 1e-12f);
        float den = l - 2 * c + r;
        float delta = den < 0 ? 0.5f * (l - r) / den : 0.0f;
        delta = std::max(-0.5f, std::min(0.5f, delta));
        whistleF[mi] = (float(peakBin) + delta) * binHz;
        whistleD[mi] = float(around / flatSum);
    }
    // SuperFlux: log filtered magnitude, maximum filter over 3 bands, lag 2 frames (10 ms).
    float *cur = &logSpec[size_t((m % 3) * nBands)];
    const float *old = &logSpec[size_t(((m + 1) % 3) * nBands)];  // frame m − 2
    for (int i = 0; i < nBands; ++i) {
        double s = 0;
        const float *w = &bandW[size_t(bandOff[size_t(i)])];
        for (int b = bandLo[size_t(i)]; b <= bandHi[size_t(i)]; ++b) s += double(w[b - bandLo[size_t(i)]]) * im2[size_t(b)];
        cur[i] = float(std::log10(1.0 + s));
    }
    double flux = 0;
    if (m >= 2) {
        for (int i = 0; i < nBands; ++i) {
            float ref = old[i];
            if (i > 0) ref = std::max(ref, old[i - 1]);
            if (i + 1 < nBands) ref = std::max(ref, old[i + 1]);
            float d = cur[i] - ref;
            if (d > 0) flux += d;
        }
    }
    odf[mi] = float(flux);
}

void LGVoiceAnalyzer::pickOnsets(int64_t upTo) {
    const bool beatbox = mode == LG_VOICE_BEATBOX;
    const int minGap = beatbox ? 8 : 12;
    const float delta = beatbox ? 0.35f : 0.9f, rise = beatbox ? 4.0f : 4.0f;
    while (onsetChecked < upTo) {
        int64_t m = onsetChecked++;
        if (m < 2) continue;
        float v = odf[size_t(m)];
        if (v <= 0) continue;
        bool peak = v > odf[size_t(m - 1)] && v >= odf[size_t(m - 2)];
        for (int64_t j = m + 1; peak && j <= m + 6 && j < stftDone; ++j) if (odf[size_t(j)] > v) peak = false;
        if (!peak) continue;
        int64_t a = std::max<int64_t>(0, m - 40), b = std::min<int64_t>(stftDone - 1, m + 10);
        int count = 0;
        for (int64_t j = a; j <= b; ++j) scratch[size_t(count++)] = odf[size_t(j)];
        std::nth_element(scratch.begin(), scratch.begin() + count / 2, scratch.begin() + count);
        float median = scratch[size_t(count / 2)];
        double mean = 0;
        int64_t pa = std::max<int64_t>(0, m - 20);
        for (int64_t j = pa; j < m; ++j) mean += odf[size_t(j)];
        mean = m > pa ? mean / double(m - pa) : 0;
        float threshold = 1.5f * median + 0.5f * float(mean) + delta;
        if (v < threshold) continue;
        float before = 1e9f, after = 0;
        for (int64_t j = std::max<int64_t>(0, m - 6); j <= m; ++j) before = std::min(before, env5[size_t(j)]);
        for (int64_t j = m; j <= m + 6 && j < stftDone; ++j) after = std::max(after, env5[size_t(j)]);
        for (int64_t j = std::max<int64_t>(0, m - 1); j <= m + 6 && j < stftDone; ++j) envMax = std::max(envMax, env5[size_t(j)]);
        if (dbOf(after) - dbOf(before) < rise || dbOf(after) < -60.0f || dbOf(after) < dbOf(envMax) - (beatbox ? 26.0f : 35.0f)) continue;
        if (onsetCount > 0 && m - onsetM[size_t(onsetCount - 1)] < minGap) continue;
        if (onsetCount >= maxOnsets) continue;
        onsetM[size_t(onsetCount)] = int32_t(m);
        // The flux peak (lag 10 ms) lands within ≈ 1 ms of a percussive attack: no offset.
        onsetT[size_t(onsetCount)] = float(m * kSHop) / kRate;
        onsetS[size_t(onsetCount)] = v - threshold;
        ++onsetCount;
    }
}

void LGVoiceAnalyzer::yinFrame(int64_t k) {
    const int64_t start = k * kHop - kWin / 2;
    float *x = re2.data();
    double rmsAcc = 0;
    prefix[0] = 0;
    for (int j = 0; j < kWin; ++j) {
        float v = sample(start + j);
        x[j] = v;
        prefix[size_t(j + 1)] = prefix[size_t(j)] + double(v) * v;
        if (j >= kWin / 2 - 256 && j < kWin / 2 + 256) rmsAcc += double(v) * v;
    }
    float rms = float(std::sqrt(rmsAcc / 512.0));
    float rmsDb = dbOf(rms);
    // YIN difference through one complex FFT: re = frame, im = its first W samples.
    for (int j = 0; j < kWin; ++j) { re[size_t(j)] = x[j]; im[size_t(j)] = j < kIntegration ? x[j] : 0.0f; }
    fftYin.forward(re.data(), im.data());
    for (int b = 0; b <= kWin / 2; ++b) {
        int mb = (kWin - b) & (kWin - 1);
        float a = re[size_t(b)], bi = im[size_t(b)], c = re[size_t(mb)], d = im[size_t(mb)];
        float xr = 0.5f * (a + c), xi = 0.5f * (bi - d);
        float yr = 0.5f * (bi + d), yi = 0.5f * (c - a);
        float pr = yr * xr + yi * xi, pi = yr * xi - yi * xr;
        re2[size_t(kWin + b)] = pr; im2[size_t(kWin + b)] = pi;
    }
    for (int b = 0; b <= kWin / 2; ++b) {
        re[size_t(b)] = re2[size_t(kWin + b)]; im[size_t(b)] = im2[size_t(kWin + b)];
        if (b > 0 && b < kWin / 2) { re[size_t(kWin - b)] = re2[size_t(kWin + b)]; im[size_t(kWin - b)] = -im2[size_t(kWin + b)]; }
    }
    fftYin.inverse(re.data(), im.data());
    const double e0 = prefix[kIntegration] - prefix[0];
    Candidate list[kMaxCand];
    int count = 0;
    float voiced = 0;
    if (e0 > 1e-9 && rmsDb > -60.0f) {
        double running = 0;
        cmnd[0] = 1;
        for (int tau = 1; tau <= kTauMax; ++tau) {
            double r = re[size_t(tau)] / double(kWin);
            double et = prefix[size_t(tau + kIntegration)] - prefix[size_t(tau)];
            double d = std::max(0.0, e0 + et - 2.0 * r);
            running += d;
            cmnd[size_t(tau)] = running > 0 ? float(d * tau / running) : 1.0f;
        }
        cmnd[kTauMax + 1] = 1;
        // Troughs.
        float tTau[kMaxCand], tHeight[kMaxCand];
        int troughs = 0, globalMin = -1;
        for (int tau = kTauMin; tau <= kTauMax && troughs < kMaxCand; ++tau) {
            float c = cmnd[size_t(tau)];
            if (c < 1.0f && c < cmnd[size_t(tau - 1)] && c <= cmnd[size_t(tau + 1)]) {
                float a = cmnd[size_t(tau - 1)], b = cmnd[size_t(tau + 1)];
                float den = a - 2 * c + b;
                float shift = den > 0 ? 0.5f * (a - b) / den : 0.0f;
                shift = std::max(-0.5f, std::min(0.5f, shift));
                tTau[troughs] = float(tau) + shift;
                tHeight[troughs] = c;
                if (globalMin < 0 || c < tHeight[globalMin]) globalMin = troughs;
                ++troughs;
            }
        }
        float probs[kMaxCand] = {};
        const double lambda = 2.0, base = 1.0 - std::exp(-lambda);
        for (int t = 0; t < 100; ++t) {
            float threshold = float(t + 1) * 0.01f;
            int below = 0;
            for (int i = 0; i < troughs; ++i) below += tHeight[i] < threshold;
            if (below == 0) {
                if (globalMin >= 0) probs[globalMin] += 0.01f * beta[t];
                continue;
            }
            double denom = 1.0 - std::exp(-lambda * below);
            int position = 0;
            for (int i = 0; i < troughs; ++i) {
                if (tHeight[i] >= threshold) continue;
                probs[i] += float(beta[t] * base * std::exp(-lambda * position) / denom);
                ++position;
            }
        }
        float gate = std::max(0.0f, std::min(1.0f, (rmsDb + 60.0f) / 12.0f));
        for (int i = 0; i < troughs; ++i) {
            float f = float(kRate) / tTau[i];
            float p = probs[i] * gate;
            if (p <= 1e-6f || f < kMinF0 || f > 3520.0f) continue;
            int bin = binOf(f);
            int found = -1;
            for (int j = 0; j < count; ++j) if (list[j].bin == bin) found = j;
            if (found >= 0) {
                if (p > list[found].prob) list[found].freq = f;
                list[found].prob += p;
            } else {
                list[count++] = Candidate{f, p, bin};
            }
            voiced += p;
        }
        // Whistle refinement from the 5 ms STFT frame at the same centre.
        size_t sm = size_t(2 * k);
        if (whistleD[sm] > 0.6f && whistleF[sm] >= 800.0f && whistleF[sm] <= 3520.0f) {
            float wf = whistleF[sm];
            int near = -1;
            for (int j = 0; j < count; ++j) if (std::fabs(1200.0f * std::log2(list[j].freq / wf)) < 60.0f) near = j;
            if (near >= 0) {
                list[near].freq = wf;
                list[near].bin = binOf(wf);
            } else if (count < kMaxCand) {
                float p = std::min(1.0f, whistleD[sm]) * gate * 0.9f;
                list[count++] = Candidate{wf, p, binOf(wf)};
                voiced += p;
            }
        }
        voiced = std::min(1.0f, voiced);
    }
    LGVoiceFrame &fr = frames[size_t(k)];
    fr.time = float(double(k) * LG_VOICE_FRAME_SECONDS);
    fr.f0 = 0;
    fr.voicedProb = voiced;
    fr.rms = rms;
    size_t s0 = size_t(2 * k), s1 = size_t(2 * k + 1);
    fr.flux = std::max(odf[s0], odf[s1]);
    fr.centroid = centroid[s0];
    fr.lowRatio = lowR[s0];
    fr.highRatio = highR[s0];
    fr.flatness = flat[s0];

    // HMM step (sparse voiced states, banded transitions).
    const float logU = std::log(std::max(1e-6f, (1.0f - voiced) * 0.05f));
    int16_t *bp = &back[size_t((k % (kLag + 1)) * 2 * kStates)];
    const int slot = int(k % (kLag + 1));
    const int prevSlot = int((k + kLag) % (kLag + 1));
    const Candidate *prevList = &cand[size_t(prevSlot * kMaxCand)];
    const int prevCount = k > 0 ? candCount[size_t(prevSlot)] : 0;
    if (k == 0) {
        float init = std::log(0.5f / kStates);
        for (int s = 0; s < kStates; ++s) { newU[size_t(s)] = init + logU; newV[size_t(s)] = kNeg; bp[s] = 0; bp[kStates + s] = int16_t(kStates + s); }
        for (int j = 0; j < count; ++j) newV[size_t(list[j].bin)] = init + std::log(std::max(1e-9f, list[j].prob));
    } else {
        // Unvoiced targets.
        for (int s = 0; s < kStates; ++s) {
            float best = kNeg; int arg = kStates + s;
            int lo = std::max(0, s - kJump), hi = std::min(kStates - 1, s + kJump);
            for (int q = lo; q <= hi; ++q) {
                float v = deltaU[size_t(q)] + logTri[q - s + kJump];
                if (v > best) { best = v; arg = kStates + q; }
            }
            best += logStay;
            for (int j = 0; j < prevCount; ++j) {
                int q = prevList[j].bin;
                if (std::abs(q - s) > kJump) continue;
                float v = deltaV[size_t(q)] + logTri[q - s + kJump] + logSwitch;
                if (v > best) { best = v; arg = q; }
            }
            newU[size_t(s)] = best + logU;
            bp[kStates + s] = int16_t(arg);
        }
        for (int s = 0; s < kStates; ++s) newV[size_t(s)] = kNeg;
        for (int j = 0; j < count; ++j) {
            int s = list[j].bin;
            float best = kNeg; int arg = kStates + s;
            for (int i = 0; i < prevCount; ++i) {
                int q = prevList[i].bin;
                if (std::abs(q - s) > kJump) continue;
                float v = deltaV[size_t(q)] + logTri[q - s + kJump] + logStay;
                if (v > best) { best = v; arg = q; }
            }
            int lo = std::max(0, s - kJump), hi = std::min(kStates - 1, s + kJump);
            for (int q = lo; q <= hi; ++q) {
                float v = deltaU[size_t(q)] + logTri[q - s + kJump] + logSwitch;
                if (v > best) { best = v; arg = kStates + q; }
            }
            newV[size_t(s)] = best + std::log(std::max(1e-9f, list[j].prob));
            bp[s] = int16_t(arg);
        }
    }
    float top = kNeg;
    for (int s = 0; s < kStates; ++s) top = std::max(top, std::max(newU[size_t(s)], newV[size_t(s)]));
    for (int s = 0; s < kStates; ++s) {
        deltaU[size_t(s)] = newU[size_t(s)] - top;
        deltaV[size_t(s)] = newV[size_t(s)] > kNeg * 0.5f ? newV[size_t(s)] - top : kNeg;
    }
    Candidate *store = &cand[size_t(slot * kMaxCand)];
    for (int j = 0; j < count; ++j) store[j] = list[j];
    candCount[size_t(slot)] = count;
    if (k >= kLag) {
        // Fixed-lag decision for frame k − kLag.
        int state = 0; float best = kNeg;
        for (int s = 0; s < kStates; ++s) {
            if (deltaV[size_t(s)] > best) { best = deltaV[size_t(s)]; state = s; }
            if (deltaU[size_t(s)] > best) { best = deltaU[size_t(s)]; state = kStates + s; }
        }
        for (int64_t t = k; t > k - kLag; --t) state = back[size_t((t % (kLag + 1)) * 2 * kStates + state)];
        int64_t target = k - kLag;
        int ts = int(target % (kLag + 1));
        emit(target, state, &cand[size_t(ts * kMaxCand)], candCount[size_t(ts)]);
    }
}

void LGVoiceAnalyzer::emit(int64_t frame, int state, const Candidate *list, int count) {
    LGVoiceFrame &fr = frames[size_t(frame)];
    fr.f0 = 0;
    if (state < kStates) {
        for (int j = 0; j < count; ++j) if (list[j].bin == state) fr.f0 = list[j].freq;
        if (fr.f0 <= 0) fr.f0 = float(kMinF0 * std::pow(2.0, state / 60.0));
    }
    decoded = frame + 1;
}

void LGVoiceAnalyzer::flushDecoder() {
    if (yinDone == 0 || decoded >= yinDone) return;
    int64_t last = yinDone - 1;
    int state = 0; float best = kNeg;
    for (int s = 0; s < kStates; ++s) {
        if (deltaV[size_t(s)] > best) { best = deltaV[size_t(s)]; state = s; }
        if (deltaU[size_t(s)] > best) { best = deltaU[size_t(s)]; state = kStates + s; }
    }
    // Walk back from the last frame to the first undecided one, writing states on the way.
    int64_t first = decoded;
    int64_t t = last;
    for (;;) {
        int ts = int(t % (kLag + 1));
        LGVoiceFrame &fr = frames[size_t(t)];
        fr.f0 = 0;
        if (state < kStates) {
            const Candidate *list = &cand[size_t(ts * kMaxCand)];
            for (int j = 0; j < candCount[size_t(ts)]; ++j) if (list[j].bin == state) fr.f0 = list[j].freq;
            if (fr.f0 <= 0) fr.f0 = float(kMinF0 * std::pow(2.0, state / 60.0));
        }
        if (t == first) break;
        state = back[size_t(ts * 2 * kStates + state)];
        --t;
    }
    decoded = yinDone;
}

void LGVoiceAnalyzer::chromaFrame(int64_t c) {
    int64_t start = c * kCHop - kCN / 2;
    double energy = 0;
    for (int j = 0; j < kCN; ++j) {
        float x = sample(start + j);
        energy += double(x) * x;
        re[size_t(j)] = x * hannC[size_t(j)];
        im[size_t(j)] = 0;
    }
    float rmsDb = dbOf(float(std::sqrt(energy / kCN)));
    float *out = &chroma[size_t(c * 12)];
    for (int i = 0; i < 12; ++i) out[i] = 0;
    polyCount[size_t(c)] = 0;
    if (rmsDb < -60.0f) return;
    fftChroma.forward(re.data(), im.data());
    float peakMag = 0;
    for (int b = 0; b <= kCN / 2; ++b) {
        mag[size_t(b)] = std::sqrt(re[size_t(b)] * re[size_t(b)] + im[size_t(b)] * im[size_t(b)]);
        peakMag = std::max(peakMag, mag[size_t(b)]);
    }
    const float binHz = float(kRate) / kCN;
    const int lo = int(55.0f / binHz), hi = int(4200.0f / binHz);
    for (int b = std::max(2, lo); b <= hi; ++b) {
        float m = mag[size_t(b)];
        if (m < peakMag * 1e-3f || m <= mag[size_t(b - 1)] || m < mag[size_t(b + 1)]) continue;
        float l = std::log(mag[size_t(b - 1)] + 1e-9f), cc = std::log(m + 1e-9f), r = std::log(mag[size_t(b + 1)] + 1e-9f);
        float den = l - 2 * cc + r;
        float delta = den < 0 ? 0.5f * (l - r) / den : 0.0f;
        delta = std::max(-0.5f, std::min(0.5f, delta));
        float pitch = midiOf((float(b) + delta) * binHz);
        float n = std::round(pitch);
        float w = 1.0f - std::fabs(pitch - n);
        int pc = ((int(n) % 12) + 12) % 12;
        out[pc] += w * std::log1p(m * (100.0f / 1024.0f));
    }
    float top = 0;
    for (int i = 0; i < 12; ++i) top = std::max(top, out[i]);
    if (top > 0) for (int i = 0; i < 12; ++i) out[i] /= top;
    if (!chords() || basic) return;

    // Klapuri (2006): spectral whitening, then iterative salience + harmonic subtraction.
    const int nb = kCN / 2 + 1;
    {
        int bands = int(erbCenter.size());
        float gamma[34];
        for (int i = 0; i < bands; ++i) {
            float cLo = i > 0 ? erbCenter[size_t(i - 1)] : 0.0f, cMid = erbCenter[size_t(i)], cHi = i + 1 < bands ? erbCenter[size_t(i + 1)] : cMid * 1.2f;
            double acc = 0, wsum = 0;
            for (int b = int(cLo / binHz); b <= int(cHi / binHz) && b < nb; ++b) {
                float f = float(b) * binHz;
                float w = f <= cMid ? (f - cLo) / std::max(1e-3f, cMid - cLo) : (cHi - f) / std::max(1e-3f, cHi - cMid);
                if (w <= 0) continue;
                acc += double(w) * mag[size_t(b)] * mag[size_t(b)];
                wsum += w;
            }
            float sigma = float(std::sqrt(acc / std::max(1e-9, wsum)));
            gamma[i] = std::pow(std::max(sigma, peakMag * 1e-4f), 0.33f - 1.0f);
        }
        for (int b = 0; b < nb; ++b) {
            float f = float(b) * binHz;
            float g = gamma[0];
            if (f >= erbCenter.back()) g = gamma[bands - 1];
            else {
                for (int i = 0; i + 1 < bands; ++i) {
                    if (f >= erbCenter[size_t(i)] && f < erbCenter[size_t(i + 1)]) {
                        float t = (f - erbCenter[size_t(i)]) / (erbCenter[size_t(i + 1)] - erbCenter[size_t(i)]);
                        g = gamma[i] + (gamma[i + 1] - gamma[i]) * t;
                        break;
                    }
                }
            }
            whiten[size_t(b)] = mag[size_t(b)] * g;
            residual[size_t(b)] = whiten[size_t(b)];
        }
    }
    const float alpha = 52.0f, betaK = 320.0f;
    float sumSal = 0, previousScore = 0;
    int voices = 0;
    float firstSal = 0;
    for (int iter = 0; iter < kPolyVoices; ++iter) {
        float bestSal = 0, bestF = 0;
        for (int step = 0; step <= 300; ++step) {           // MIDI 36 … 96 in 0.2 semitones
            float midi = 36.0f + 0.2f * step;
            float f0 = 440.0f * std::pow(2.0f, (midi - 69.0f) / 12.0f);
            float sal = 0;
            for (int h = 1; h <= 20; ++h) {
                float fh = f0 * h;
                if (fh > 7000.0f) break;
                float width = fh * 0.012f + binHz;
                int b0 = std::max(1, int((fh - width) / binHz)), b1 = std::min(nb - 2, int((fh + width) / binHz) + 1);
                float mx = 0;
                for (int b = b0; b <= b1; ++b) mx = std::max(mx, residual[size_t(b)]);
                sal += (f0 + alpha) / (h * f0 + betaK) * mx;
            }
            if (sal > bestSal) { bestSal = sal; bestF = f0; }
        }
        if (bestSal <= 0) break;
        if (iter == 0) firstSal = bestSal;
        float score = (sumSal + bestSal) / std::pow(float(iter + 1), 0.7f);
        if (iter > 0 && (score <= previousScore || bestSal < 0.18f * firstSal)) break;
        previousScore = score;
        sumSal += bestSal;
        // Subtract its partials (main lobe ±2 bins): the fundamental by 89 %, upper partials by
        // less (Klapuri's g weighting), so partials shared with other notes survive.
        const float g1 = (bestF + alpha) / (bestF + betaK);
        for (int h = 1; h <= 20; ++h) {
            float fh = bestF * h;
            if (fh > 7000.0f) break;
            float width = fh * 0.012f + binHz;
            int b0 = std::max(1, int((fh - width) / binHz)), b1 = std::min(nb - 2, int((fh + width) / binHz) + 1);
            int arg = b0;
            for (int b = b0; b <= b1; ++b) if (residual[size_t(b)] > residual[size_t(arg)]) arg = b;
            float g = (bestF + alpha) / (h * bestF + betaK) / g1;
            float keep = 1.0f - 0.89f * std::min(1.0f, g);
            for (int b = std::max(1, arg - 2); b <= std::min(nb - 1, arg + 2); ++b) residual[size_t(b)] *= keep;
        }
        polyPitch[size_t(c * kPolyVoices + voices)] = midiOf(bestF);
        polySal[size_t(c * kPolyVoices + voices)] = bestSal / std::max(1e-9f, firstSal);
        ++voices;
    }
    polyCount[size_t(c)] = voices;
}

// --- Reference note segmentation ---------------------------------------------------------------
int LGVoiceAnalyzer::segmentNotes() {
    const int64_t n = decoded;
    int noteCount = 0;
    if (n <= 0) return 0;
    for (int64_t k = 0; k < n; ++k) {
        float f0 = frames[size_t(k)].f0;
        midiS[size_t(k)] = f0 > 0 ? midiOf(f0) : 0.0f;
        marks[size_t(k)] = 0;
    }
    // Bridge unvoiced blips of ≤ 3 frames between frames within a semitone.
    for (int64_t k = 1; k < n; ++k) {
        if (midiS[size_t(k)] != 0 || midiS[size_t(k - 1)] == 0) continue;
        int64_t e = k;
        while (e < n && midiS[size_t(e)] == 0) ++e;
        if (e < n && e - k <= 3 && std::fabs(midiS[size_t(e)] - midiS[size_t(k - 1)]) < 1.0f) {
            for (int64_t j = k; j < e; ++j) {
                float t = float(j - k + 1) / float(e - k + 1);
                midiS[size_t(j)] = midiS[size_t(k - 1)] + (midiS[size_t(e)] - midiS[size_t(k - 1)]) * t;
            }
        }
        k = e;
    }
    // marks: 1 = boundary before this frame.
    int64_t k = 0;
    while (k < n) {
        if (midiS[size_t(k)] == 0) { ++k; continue; }
        int64_t runStart = k;
        while (k < n && midiS[size_t(k)] != 0) ++k;
        int64_t runEnd = k;  // exclusive
        if (runEnd - runStart < 5) continue;
        // Energy dips ≥ 6 dB.
        for (int64_t j = runStart + 3; j < runEnd - 3; ++j) {
            float d = dbOf(frames[size_t(j)].rms);
            if (d > dbOf(frames[size_t(j - 1)].rms) || d > dbOf(frames[size_t(j + 1)].rms)) continue;
            float leftMax = -200, rightMax = -200;
            for (int64_t q = std::max(runStart, j - 15); q < j; ++q) leftMax = std::max(leftMax, dbOf(frames[size_t(q)].rms));
            for (int64_t q = j + 1; q <= std::min(runEnd - 1, j + 15); ++q) rightMax = std::max(rightMax, dbOf(frames[size_t(q)].rms));
            if (leftMax - d >= 6.0f && rightMax - d >= 6.0f) marks[size_t(j + 1)] = 2;
        }
        // Onsets inside a run split it only as a re-articulation: the level before the onset dips
        // ≥ 3 dB under the note before it and rises ≥ 3 dB after it. (A murmur or consonant
        // leading into the vowel at the start of a run has no note before it, so it never splits.)
        for (int i = 0; i < onsetCount; ++i) {
            int64_t f = int64_t(std::lround(onsetT[size_t(i)] / LG_VOICE_FRAME_SECONDS));
            if (f < runStart + 10 || f >= runEnd - 3) continue;
            float earlier = 0, dip = 1e9f, after = 0;
            for (int64_t q = std::max(runStart, f - 15); q < f - 3; ++q) earlier = std::max(earlier, frames[size_t(q)].rms);
            for (int64_t q = f - 3; q <= f; ++q) dip = std::min(dip, frames[size_t(q)].rms);
            for (int64_t q = f; q < std::min(runEnd, f + 4); ++q) after = std::max(after, frames[size_t(q)].rms);
            if (dbOf(earlier) - dbOf(dip) >= 3.0f && dbOf(after) - dbOf(dip) >= 3.0f) {
                bool near = false;
                for (int64_t q = std::max(runStart, f - 5); q <= std::min(runEnd - 1, f + 5); ++q) near = near || marks[size_t(q)] != 0;
                if (!near) marks[size_t(f)] = 3;
            }
        }
        // Pieces between articulation marks; within each, stable cores split by pitch.
        int64_t a = runStart;
        while (a < runEnd) {
            int64_t b = a + 1;
            while (b < runEnd && marks[size_t(b)] == 0) ++b;
            // Smoothed contour (median over ±10 frames, clipped to the piece).
            for (int64_t q = a; q < b; ++q) {
                int64_t lo = std::max(a, q - 10), hi = std::min(b - 1, q + 10);
                int cnt = 0;
                for (int64_t r = lo; r <= hi; ++r) scratch[size_t(cnt++)] = midiS[size_t(r)];
                std::nth_element(scratch.begin(), scratch.begin() + cnt / 2, scratch.begin() + cnt);
                smooth[size_t(q)] = scratch[size_t(cnt / 2)];
            }
            // Cores: frames where the smoothed pitch is near a semitone and flat; runs of ≥ 4 frames.
            int64_t pieceStart = a;
            int lastCorePitch = -1000;
            int64_t lastCoreEnd = -1;
            int64_t q = a;
            while (q < b) {
                auto stable = [&](int64_t r) {
                    float s = smooth[size_t(r)];
                    float slope = std::fabs(smooth[size_t(std::min(b - 1, r + 3))] - smooth[size_t(std::max(a, r - 3))]);
                    return std::fabs(s - std::round(s)) < 0.4f && slope < 0.25f;
                };
                if (!stable(q)) { ++q; continue; }
                int pitch = int(std::lround(smooth[size_t(q)]));
                int64_t e = q;
                while (e < b && stable(e) && int(std::lround(smooth[size_t(e)])) == pitch) ++e;
                if (e - q >= 4) {
                    if (lastCorePitch != -1000 && pitch != lastCorePitch) {
                        // Boundary where the raw contour crosses the midpoint between the cores.
                        float mid = 0.5f * float(pitch + lastCorePitch);
                        int64_t cut = (lastCoreEnd + q) / 2;
                        for (int64_t r = lastCoreEnd; r <= q; ++r) {
                            float m0 = midiS[size_t(r - 1)], m1 = midiS[size_t(r)];
                            if ((m0 - mid) * (m1 - mid) <= 0 && r > lastCoreEnd) { cut = r; break; }
                        }
                        if (cut > pieceStart && cut < b) { marks[size_t(cut)] = 4; pieceStart = cut; }
                    }
                    lastCorePitch = pitch;
                    lastCoreEnd = e;
                }
                q = e;
            }
            a = b;
        }
    }
    // Emit notes between boundaries.
    k = 0;
    while (k < n && noteCount < maxNotes) {
        if (midiS[size_t(k)] == 0) { ++k; continue; }
        int64_t s = k;
        ++k;
        while (k < n && midiS[size_t(k)] != 0 && marks[size_t(k)] == 0) ++k;
        int64_t e = k;
        if (e - s < 6) continue;
        int64_t ms = s + 4, me = e - 3;
        if (me - ms < 2) { ms = s; me = e; }
        int cnt = 0;
        for (int64_t q = ms; q < me && cnt < 255; ++q) scratch[size_t(cnt++)] = midiS[size_t(q)];
        if (me - ms > 255) {
            // Long notes: median of a strided subsample.
            cnt = 0;
            int64_t stride = (me - ms + 254) / 255;
            for (int64_t q = ms; q < me && cnt < 255; q += stride) scratch[size_t(cnt++)] = midiS[size_t(q)];
        }
        std::nth_element(scratch.begin(), scratch.begin() + cnt / 2, scratch.begin() + cnt);
        float pitch = scratch[size_t(cnt / 2)];
        double conf = 0;
        float peak = 0;
        for (int64_t q = s; q < e; ++q) conf += frames[size_t(q)].voicedProb;
        for (int64_t q = s; q < std::min(e, s + 15); ++q) peak = std::max(peak, frames[size_t(q)].rms);
        LGVoiceNote &note = notes[size_t(noteCount++)];
        note.onset = float(double(s) * LG_VOICE_FRAME_SECONDS);
        note.duration = float(double(e - s) * LG_VOICE_FRAME_SECONDS);
        note.pitch = pitch;
        note.confidence = float(conf / double(e - s));
        note.peakRMS = peak;
    }
    return noteCount;
}

int LGVoiceAnalyzer::buildPolyNotes() {
    if (!chords()) return 0;
    if (basic) return 0;
    const int64_t n = chromaDone;
    int count = 0;
    // Per pitch: active start frame, last seen frame, salience sum, last emitted note.
    int64_t start[128], last[128];
    float sal[128];
    int frames2[128], emitted[128];
    for (int p = 0; p < 128; ++p) { start[p] = -1; last[p] = -1; sal[p] = 0; frames2[p] = 0; emitted[p] = -1; }
    auto close = [&](int p) {
        if (start[p] < 0) return;
        if (frames2[p] >= 2 && count < int(polyNotes.size())) {
            float on = std::max(0.0f, float(start[p]) * 0.04f - 0.04f);
            // The 256 ms window sees a note up to ≈ 130 ms before it starts: snap to the nearest
            // onset within −80 … +170 ms of the first frame that saw it.
            float best = on, bestD = 1e9f;
            bool snapped = false;
            for (int i = 0; i < onsetCount; ++i) {
                float d = onsetT[size_t(i)] - on;
                if (d >= -0.08f && d <= 0.17f && std::fabs(d - 0.05f) < bestD) { bestD = std::fabs(d - 0.05f); best = onsetT[size_t(i)]; snapped = true; }
            }
            float off = float(last[p]) * 0.04f + 0.04f;
            float conf = std::min(1.0f, sal[p] / float(frames2[p]));
            // A pitch that flickers back without a new onset (or onto the same onset) continues
            // its previous note.
            if (emitted[p] >= 0) {
                LGVoiceNote &previous = polyNotes[size_t(emitted[p])];
                float previousEnd = previous.onset + previous.duration;
                if ((!snapped && best - previousEnd < 0.4f) || std::fabs(best - previous.onset) < 1e-4f) {
                    previous.duration = std::max(previous.duration, off - previous.onset);
                    start[p] = -1; frames2[p] = 0; sal[p] = 0;
                    return;
                }
            }
            emitted[p] = count;
            LGVoiceNote &note = polyNotes[size_t(count++)];
            note.onset = best;
            note.duration = std::max(0.05f, off - best);
            note.pitch = float(p);
            note.confidence = conf;
            note.peakRMS = 0;
        }
        start[p] = -1; frames2[p] = 0; sal[p] = 0;
    };
    int onsetIndex = 0;
    for (int64_t c = 0; c < n; ++c) {
        float t = float(c) * 0.04f;
        // A strong onset between this frame and the previous ends sustained notes (re-struck chords).
        bool struck = false;
        while (onsetIndex < onsetCount && onsetT[size_t(onsetIndex)] <= t - 0.06f) {
            if (onsetT[size_t(onsetIndex)] > t - 0.10f) struck = true;
            ++onsetIndex;
        }
        bool present[128] = {};
        float here[128] = {};
        for (int v = 0; v < polyCount[size_t(c)]; ++v) {
            int p = int(std::lround(polyPitch[size_t(c * kPolyVoices + v)]));
            if (p < 0 || p > 127) continue;
            present[p] = true;
            here[p] = polySal[size_t(c * kPolyVoices + v)];
        }
        for (int p = 0; p < 128; ++p) {
            if (present[p]) {
                if (start[p] >= 0 && struck && c - start[p] >= 3) close(p);
                if (start[p] < 0) start[p] = c;
                last[p] = c; sal[p] += here[p]; ++frames2[p];
            } else if (start[p] >= 0 && c - last[p] >= 3) {
                close(p);
            }
        }
    }
    for (int p = 0; p < 128; ++p) close(p);
    std::sort(polyNotes.begin(), polyNotes.begin() + count, [](const LGVoiceNote &l, const LGVoiceNote &r) {
        return l.onset != r.onset ? l.onset < r.onset : l.pitch < r.pitch;
    });
    return count;
}

void LGVoiceAnalyzer::onsetFeatures(int index, LGVoiceOnset &out) const {
    int64_t m0 = onsetM[size_t(index)];
    int64_t m1 = std::min<int64_t>(stftDone, m0 + 10);
    // Band features describe the onset's new energy: per band, the increase over the frame 20 ms
    // before the onset peak, so a hat over a kick's ringing tail still reads as a hat.
    int64_t pre = m0 - 4;
    double newBand[kBands] = {};
    double fl = 0, wsum = 0, z = 0;
    float peak = 0;
    for (int64_t j = m0; j < m1; ++j) {
        for (int b = 0; b < kBands; ++b) {
            double before = pre >= 0 ? bands[size_t(pre) * kBands + size_t(b)] : 0.0;
            newBand[b] += std::max(0.0, double(bands[size_t(j) * kBands + size_t(b)]) - before);
        }
        double w = power[size_t(j)];
        wsum += w;
        fl += w * flat[size_t(j)];
        z += zc[size_t(j)];
        peak = std::max(peak, env10[size_t(j)]);
    }
    double total = 0, cen = 0;
    for (int b = 0; b < kBands; ++b) {
        total += newBand[b];
        cen += newBand[b] * 0.5 * double(kBandEdge[b] + std::min(8000.0f, kBandEdge[b + 1]));
    }
    out.time = onsetT[size_t(index)];
    out.strength = onsetS[size_t(index)];
    out.peakDB = dbOf(peak);
    out.lowRatio = total > 0 ? float(newBand[0] / total) : 0;
    out.centroid = total > 0 ? float(cen / total) : 0;
    out.flatness = wsum > 0 ? float(fl / wsum) : 0;
    out.highRatio = total > 0 ? float((newBand[6] + newBand[7]) / total) : 0;
    out.zcr = m1 > m0 ? float(z / (double(m1 - m0) * kSHop / kRate)) : 0;
    // Decay: from the 5 ms envelope peak to −12 dB (a room tail at −10 dB barely moves it).
    int64_t limit = std::min<int64_t>(stftDone, m0 + 120);
    if (index + 1 < onsetCount) limit = std::min<int64_t>(limit, onsetM[size_t(index + 1)]);
    int64_t pk = m0;
    for (int64_t j = m0; j < std::min<int64_t>(limit, m0 + 10); ++j) if (env5[size_t(j)] > env5[size_t(pk)]) pk = j;
    float target = env5[size_t(pk)] * 0.25f;
    int64_t j = pk;
    while (j < limit && env5[size_t(j)] > target) ++j;
    out.decay = float(double(j - pk) * kSHop / kRate);
    // Rule-based default class: kick = low and dark; hat = bright (a hat over a kick tail still has
    // ≥ 25 % of its power above 5 kHz); open vs closed by decay; the rest is snare.
    float kickScore = (out.lowRatio - 0.3f) * 3.0f + (600.0f - out.centroid) / 600.0f - out.highRatio * 8.0f;
    float hatScore = std::max((out.highRatio - 0.22f) * 6.0f, (out.centroid - 4500.0f) / 1500.0f);
    if (kickScore > 0.0f && hatScore < 0.0f) {
        out.kind = LG_BEATBOX_KICK;
        out.confidence = std::min(1.0f, 0.5f + 0.5f * std::min(kickScore, -hatScore));
    } else if (hatScore > 0.0f) {
        bool open = out.decay > 0.08f;
        out.kind = open ? LG_BEATBOX_OPEN_HAT : LG_BEATBOX_CLOSED_HAT;
        float margin = std::fabs(out.decay - 0.08f) / 0.04f;
        out.confidence = std::min(1.0f, 0.5f + 0.25f * std::min(hatScore, margin));
    } else {
        out.kind = LG_BEATBOX_SNARE;
        out.confidence = std::min(1.0f, 0.5f + 0.5f * std::min(-hatScore, -kickScore));
    }
}

// --- C API -------------------------------------------------------------------------------------
LGVoiceAnalyzer *lg_voice_create(double inputRate, int mode, int maxSeconds) {
    if (!std::isfinite(inputRate) || inputRate < 8000.0 || inputRate > 96000.0) return nullptr;
    if (mode < LG_VOICE_MELODY || mode > LG_VOICE_CHORDS_LITE || maxSeconds < 1 || maxSeconds > LG_VOICE_MAX_SECONDS) return nullptr;
    LGVoiceAnalyzer *a = new (std::nothrow) LGVoiceAnalyzer();
    if (!a) return nullptr;
    try {
        if (!a->init(inputRate, mode, maxSeconds)) { delete a; return nullptr; }
    } catch (...) {
        delete a;
        return nullptr;
    }
    return a;
}

int lg_voice_push(LGVoiceAnalyzer *a, const float *mono, int frames) {
    if (!a || a->finished || frames < 0 || (!mono && frames > 0)) return 0;
    int64_t room = a->maxInput - a->inputSamples;
    int64_t take = std::min<int64_t>(room, frames);
    auto sink = [a](float y) { a->push16(y); };
    for (int64_t i = 0; i < take; ++i) a->resampler.push(safeSample(mono[i]), sink);
    if (a->basic) a->basic->push(mono, int(take));
    a->inputSamples += take;
    return take == frames ? 1 : 0;
}

int lg_voice_finish(LGVoiceAnalyzer *a) {
    if (!a) return 0;
    if (a->finished) return 1;
    a->finished = true;
    int64_t total = (a->inputSamples * kRate + a->inRate - 1) / a->inRate;
    if (total < 1) total = 1;
    auto sink = [a](float y) { a->push16(y); };
    // Drain the resampler up to the last real output sample, then pad the 16 kHz stream with zeros.
    while (a->resampler.produced < total) a->resampler.push(0.0f, sink);
    a->total16 = total;
    int64_t frameCount = (total - 1) / kHop + 1;
    int64_t need = std::max<int64_t>({(frameCount - 1) * kHop + kWin / 2, (2 * frameCount - 1) * kSHop + kSN / 2, (total - 1) / kCHop * kCHop + kCN / 2});
    while (a->n16 < need) a->push16(0.0f);
    a->processReady();
    a->pickOnsets(a->stftDone);
    a->flushDecoder();
    if (a->basic) a->basic->finish();
    return 1;
}

int lg_voice_frames(LGVoiceAnalyzer *a, LGVoiceFrame *out, int capacity) {
    if (!a) return 0;
    int n = int(a->decoded);
    if (!out) return n;
    n = std::min(n, std::max(0, capacity));
    std::memcpy(out, a->frames.data(), size_t(n) * sizeof(LGVoiceFrame));
    return n;
}

int lg_voice_onsets(LGVoiceAnalyzer *a, float *times, float *strengths, int capacity) {
    if (!a) return 0;
    int n = a->onsetCount;
    if (!times && !strengths) return n;
    n = std::min(n, std::max(0, capacity));
    for (int i = 0; i < n; ++i) {
        if (times) times[i] = a->onsetT[size_t(i)];
        if (strengths) strengths[i] = a->onsetS[size_t(i)];
    }
    return n;
}

int lg_voice_chroma(LGVoiceAnalyzer *a, float *out12, int capacity) {
    if (!a) return 0;
    // One vector per decided analysis frame whose chroma window is done.
    int64_t n = std::min<int64_t>(a->decoded, a->chromaDone * 4);
    if (a->finished) n = a->decoded;
    if (!out12) return int(n);
    n = std::min<int64_t>(n, std::max(0, capacity));
    for (int64_t k = 0; k < n; ++k) {
        int64_t c = std::min<int64_t>(a->chromaDone - 1, (k + 2) / 4);
        if (c < 0) { std::memset(out12 + k * 12, 0, 12 * sizeof(float)); continue; }
        std::memcpy(out12 + k * 12, &a->chroma[size_t(c * 12)], 12 * sizeof(float));
    }
    return int(n);
}

int lg_voice_chroma_sync(LGVoiceAnalyzer *a, const float *bounds, int count, float *out12) {
    if (!a || !bounds || !out12 || count < 2) return 0;
    for (int i = 0; i + 1 < count; ++i) {
        float acc[12] = {};
        int64_t c0 = int64_t(std::ceil(bounds[i] / 0.04f)), c1 = int64_t(std::ceil(bounds[i + 1] / 0.04f));
        c0 = std::max<int64_t>(0, c0);
        c1 = std::min<int64_t>(a->chromaDone, c1);
        if (c1 <= c0 && c0 < a->chromaDone) c1 = c0 + 1;
        for (int64_t c = c0; c < c1; ++c) for (int b = 0; b < 12; ++b) acc[b] += a->chroma[size_t(c * 12 + b)];
        float top = 0;
        for (int b = 0; b < 12; ++b) top = std::max(top, acc[b]);
        for (int b = 0; b < 12; ++b) out12[i * 12 + b] = top > 0 ? acc[b] / top : 0.0f;
    }
    return count - 1;
}

int lg_voice_onset_features(LGVoiceAnalyzer *a, LGVoiceOnset *out, int capacity) {
    if (!a) return 0;
    int n = a->onsetCount;
    if (!out) return n;
    n = std::min(n, std::max(0, capacity));
    for (int i = 0; i < n; ++i) a->onsetFeatures(i, out[i]);
    return n;
}

int lg_voice_notes(LGVoiceAnalyzer *a, LGVoiceNote *out, int capacity) {
    if (!a) return 0;
    int n = a->segmentNotes();
    if (!out) return n;
    n = std::min(n, std::max(0, capacity));
    std::memcpy(out, a->notes.data(), size_t(n) * sizeof(LGVoiceNote));
    return n;
}

int lg_voice_poly_notes(LGVoiceAnalyzer *a, LGVoiceNote *out, int capacity) {
    if (!a || !a->chords()) return 0;
    if (a->basic) return a->basic->notes(out, capacity);
    int n = a->buildPolyNotes();
    if (!out) return n;
    n = std::min(n, std::max(0, capacity));
    std::memcpy(out, a->polyNotes.data(), size_t(n) * sizeof(LGVoiceNote));
    return n;
}

int lg_voice_poly_engine(LGVoiceAnalyzer *a) {
    if (!a || !a->chords()) return LG_VOICE_POLY_NONE;
    return a->basic ? LG_VOICE_POLY_BASIC_PITCH : LG_VOICE_POLY_KLAPURI;
}

void lg_voice_destroy(LGVoiceAnalyzer *a) { delete a; }

// --- Live follower -----------------------------------------------------------------------------
namespace {
constexpr int kFWin = 512, kFHop = 64, kFTauMax = 245, kFTauMin = 5, kFIntegration = kFWin - kFTauMax - 1;
}

struct LGVoiceFollower {
    Resampler resampler;
    FFT fft;
    std::vector<float> ring, re, im, x, tmpR, tmpI;
    std::vector<double> prefix;
    std::vector<float> cm;
    int64_t n16 = 0;
    double dcX = 0, dcY = 0;
    int sinceHop = 0;
    // state
    bool active = false;
    int pitch = 0;
    float lastBend = 0, lastBendTime = -1;
    int pendingHops = 0;
    float pendingMidi = 0;
    int unvoicedHops = 0;
    float peakDb = -120;
    // jump tracking
    int jumpHops = 0;
    bool jumping = false;
    float jumpFrom = 0;
    float history[8] = {};
    int historyCount = 0;
    bool dipped = false;
    double lookahead = 0;
    LGVoiceEvent *events = nullptr;
    int capacity = 0, written = 0;

    bool init(double rate) {
        if (!resampler.init(int(std::lround(rate)), kRate, 8)) return false;
        if (!fft.init(kFWin)) return false;
        ring.assign(1024, 0.0f);
        re.assign(kFWin, 0); im.assign(kFWin, 0); x.assign(kFWin, 0); tmpR.assign(kFWin, 0); tmpI.assign(kFWin, 0);
        prefix.assign(kFWin + 1, 0);
        cm.assign(kFTauMax + 2, 1.0f);
        lookahead = resampler.lookaheadSeconds();
        return true;
    }
    void add(float t, int kind, int p, int velocity, float cents) {
        if (written < capacity) events[written] = LGVoiceEvent{t, kind, p, velocity, cents};
        ++written;
    }
    void push16(float s) {
        double y = double(s) - dcX + 0.995 * dcY;
        dcX = s; dcY = y;
        ring[size_t(n16 & 1023)] = float(y);
        ++n16;
        if (++sinceHop >= kFHop) { sinceHop = 0; hop(); }
    }
    // Causal YIN over the newest 512 samples: the integration window is the newest part.
    bool yin(float &midi, float &clarity, float &rmsDb) {
        double e = 0;
        for (int j = 0; j < kFWin; ++j) x[size_t(j)] = ring[size_t((n16 - kFWin + j) & 1023)];
        // Reverse so that lag τ compares the newest samples with older ones.
        for (int j = 0; j < kFWin; ++j) { re[size_t(j)] = x[size_t(kFWin - 1 - j)]; }
        prefix[0] = 0;
        for (int j = 0; j < kFWin; ++j) prefix[size_t(j + 1)] = prefix[size_t(j)] + double(re[size_t(j)]) * re[size_t(j)];
        for (int j = kFWin - 256; j < kFWin; ++j) e += double(x[size_t(j)]) * x[size_t(j)];
        rmsDb = dbOf(float(std::sqrt(e / 256.0)));
        for (int j = 0; j < kFWin; ++j) { tmpR[size_t(j)] = re[size_t(j)]; im[size_t(j)] = j < kFIntegration ? re[size_t(j)] : 0.0f; }
        std::copy(tmpR.begin(), tmpR.end(), re.begin());
        fft.forward(re.data(), im.data());
        for (int b = 0; b <= kFWin / 2; ++b) {
            int mb = (kFWin - b) & (kFWin - 1);
            float a = re[size_t(b)], bi = im[size_t(b)], c = re[size_t(mb)], d = im[size_t(mb)];
            float xr = 0.5f * (a + c), xi = 0.5f * (bi - d), yr = 0.5f * (bi + d), yi = 0.5f * (c - a);
            tmpR[size_t(b)] = yr * xr + yi * xi; tmpI[size_t(b)] = yr * xi - yi * xr;
        }
        for (int b = 0; b <= kFWin / 2; ++b) {
            re[size_t(b)] = tmpR[size_t(b)]; im[size_t(b)] = tmpI[size_t(b)];
            if (b > 0 && b < kFWin / 2) { re[size_t(kFWin - b)] = tmpR[size_t(b)]; im[size_t(kFWin - b)] = -tmpI[size_t(b)]; }
        }
        fft.inverse(re.data(), im.data());
        double e0 = prefix[kFIntegration];
        if (e0 < 1e-9 || rmsDb < -60.0f) { clarity = 0; midi = 0; return false; }
        double running = 0;
        for (int tau = 1; tau <= kFTauMax; ++tau) {
            double r = re[size_t(tau)] / double(kFWin);
            double et = prefix[size_t(tau + kFIntegration)] - prefix[size_t(tau)];
            double d = std::max(0.0, e0 + et - 2.0 * r);
            running += d;
            cm[size_t(tau)] = running > 0 ? float(d * tau / running) : 1.0f;
        }
        cm[0] = 1; cm[kFTauMax + 1] = 1;
        int chosen = -1;
        for (int tau = kFTauMin; tau <= kFTauMax; ++tau) {
            if (cm[size_t(tau)] < 0.2f) {
                while (tau + 1 <= kFTauMax && cm[size_t(tau + 1)] < cm[size_t(tau)]) ++tau;
                chosen = tau;
                break;
            }
        }
        if (chosen < 0) {
            chosen = kFTauMin;
            for (int tau = kFTauMin; tau <= kFTauMax; ++tau) if (cm[size_t(tau)] < cm[size_t(chosen)]) chosen = tau;
        }
        float a = cm[size_t(chosen - 1)], c = cm[size_t(chosen)], b = cm[size_t(chosen + 1)];
        float den = a - 2 * c + b;
        float shift = den > 0 ? 0.5f * (a - b) / den : 0.0f;
        shift = std::max(-0.5f, std::min(0.5f, shift));
        clarity = 1.0f - c;
        midi = midiOf(float(kRate) / (float(chosen) + shift));
        return c < 0.3f;
    }
    void hop() {
        float midi = 0, clarity = 0, rmsDb = -120;
        bool voiced = yin(midi, clarity, rmsDb);
        float now = float(double(n16) / kRate + lookahead);
        if (!active) {
            if (voiced && rmsDb > -45.0f) {
                if (pendingHops > 0 && std::fabs(midi - pendingMidi) < 0.5f) ++pendingHops;
                else pendingHops = 1;
                pendingMidi = midi;
                if (pendingHops >= 2) {
                    pitch = int(std::lround(midi));
                    int velocity = int(std::lround(30.0f + (std::min(-6.0f, std::max(-45.0f, rmsDb)) + 45.0f) / 39.0f * 90.0f));
                    float cents = (midi - float(pitch)) * 100.0f;
                    add(now, LG_VOICE_EVENT_ON, pitch, velocity, cents);
                    active = true; lastBend = cents; lastBendTime = now; unvoicedHops = 0; peakDb = rmsDb;
                    jumpHops = 0; jumping = false; historyCount = 0; dipped = false;
                }
            } else {
                pendingHops = 0;
            }
            return;
        }
        // Active note.
        if (rmsDb < -50.0f || (!voiced && ++unvoicedHops >= 10)) {
            add(now, LG_VOICE_EVENT_OFF, pitch, 0, 0);
            active = false; pendingHops = 0;
            return;
        }
        if (!voiced) return;
        unvoicedHops = 0;
        peakDb = std::max(peakDb - 0.05f, rmsDb);
        // Re-articulation: a dip ≥ 9 dB under the running peak, then a 6 dB rise.
        if (rmsDb < peakDb - 9.0f) dipped = true;
        else if (dipped && rmsDb > peakDb - 3.0f) {
            dipped = false;
            add(now, LG_VOICE_EVENT_OFF, pitch, 0, 0);
            pitch = int(std::lround(midi));
            int velocity = int(std::lround(30.0f + (std::min(-6.0f, std::max(-45.0f, rmsDb)) + 45.0f) / 39.0f * 90.0f));
            add(now, LG_VOICE_EVENT_ON, pitch, velocity, (midi - float(pitch)) * 100.0f);
            lastBend = (midi - float(pitch)) * 100.0f; lastBendTime = now; peakDb = rmsDb; jumpHops = 0; jumping = false; historyCount = 0;
            return;
        }
        // Track the last 8 hops (32 ms) to tell an abrupt jump from a slide.
        for (int i = 7; i > 0; --i) history[i] = history[i - 1];
        history[0] = midi;
        historyCount = std::min(8, historyCount + 1);
        // A jump moves faster than any slide or vibrato (> 0.8 semitone in 8 ms; a 100 ms slide
        // over a fourth moves 0.4). While it settles the bends hold; once stable, a jump that
        // landed ≥ 0.75 semitone from where it started re-attacks, anything else resumes bending.
        bool fast = historyCount >= 3 && std::fabs(history[0] - history[2]) > 0.8f;
        if (fast && !jumping) { jumping = true; jumpFrom = float(pitch) + lastBend / 100.0f; jumpHops = 0; }
        if (jumping) {
            bool stable = historyCount >= 3 && std::fabs(history[0] - history[1]) < 0.3f && std::fabs(history[1] - history[2]) < 0.3f;
            ++jumpHops;
            if (stable && !fast) {
                jumping = false;
                if (std::fabs(midi - jumpFrom) >= 0.75f) {
                    add(now, LG_VOICE_EVENT_OFF, pitch, 0, 0);
                    pitch = int(std::lround(midi));
                    int velocity = int(std::lround(30.0f + (std::min(-6.0f, std::max(-45.0f, rmsDb)) + 45.0f) / 39.0f * 90.0f));
                    add(now, LG_VOICE_EVENT_ON, pitch, velocity, (midi - float(pitch)) * 100.0f);
                    lastBend = (midi - float(pitch)) * 100.0f; lastBendTime = now;
                    return;
                }
            } else if (jumpHops <= 12) {
                return;  // hold the bend while the window crosses the jump
            } else {
                jumping = false;  // 48 ms without settling: follow it with bends
            }
        }
        float deviation = midi - float(pitch);
        float cents = std::max(-4800.0f, std::min(4800.0f, deviation * 100.0f));
        if (std::fabs(cents - lastBend) >= 3.0f && now - lastBendTime >= 0.0075f) {
            add(now, LG_VOICE_EVENT_BEND, pitch, 0, cents);
            lastBend = cents; lastBendTime = now;
        }
    }
};

LGVoiceFollower *lg_voice_follow_create(double inputRate) {
    if (!std::isfinite(inputRate) || inputRate < 8000.0 || inputRate > 96000.0) return nullptr;
    LGVoiceFollower *f = new (std::nothrow) LGVoiceFollower();
    if (!f) return nullptr;
    try {
        if (!f->init(inputRate)) { delete f; return nullptr; }
    } catch (...) {
        delete f;
        return nullptr;
    }
    return f;
}

int lg_voice_follow_push(LGVoiceFollower *f, const float *mono, int frames, LGVoiceEvent *events, int capacity) {
    if (!f || frames < 0 || (!mono && frames > 0)) return 0;
    f->events = events;
    f->capacity = events ? std::max(0, capacity) : 0;
    f->written = 0;
    auto sink = [f](float y) { f->push16(y); };
    for (int i = 0; i < frames; ++i) f->resampler.push(safeSample(mono[i]), sink);
    int n = std::min(f->written, f->capacity);
    f->events = nullptr;
    return n;
}

void lg_voice_follow_destroy(LGVoiceFollower *f) { delete f; }
