// 61 · Shared helpers for the stems tests (group S): the deterministic signals of scripts/stems/reference.py,
// bit for bit (integer hashing and IEEE float32 + − × ÷ only), golden lookup, comparisons and the full-model
// path. Header-only so every stems test links just the StemsDSP sources.
#ifndef GRILLA_STEMS_TEST_SUPPORT_HPP
#define GRILLA_STEMS_TEST_SUPPORT_HPP
#include "GrillaStems.h"
#include "LGDM.hpp"
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <sys/stat.h>
#include <vector>

static int failures = 0;
#define CHECK(cond, ...)                                                 \
    do {                                                                 \
        if (!(cond)) {                                                   \
            std::printf("FAIL %s:%d: %s — ", __FILE__, __LINE__, #cond); \
            std::printf(__VA_ARGS__);                                    \
            std::printf("\n");                                           \
            ++failures;                                                  \
        }                                                                \
    } while (0)

namespace stemstest {

inline float noise(int64_t index, uint32_t seed) {
    uint64_t h = (uint64_t(index) * 2654435761ull + uint64_t(seed) * 40503ull) & 0xFFFFFFFFull;
    h ^= h >> 16;
    h = (h * 0x7FEB352Dull) & 0xFFFFFFFFull;
    h ^= h >> 15;
    h = (h * 0x846CA68Bull) & 0xFFFFFFFFull;
    h ^= h >> 16;
    return (float(uint32_t(h >> 8)) / 16777216.0f) * 2.0f - 1.0f;
}

inline float triangle(int64_t index, int period) {
    const float phase = float(index % period) / float(period);
    return 4.0f * std::fabs(phase - 0.5f) - 1.0f;
}

// reference.test_mix: planar [2][frames].
inline std::vector<float> testMix(int64_t frames, int seed) {
    std::vector<float> mix(size_t(2 * frames));
    for (int c = 0; c < 2; c++)
        for (int64_t i = 0; i < frames; i++) {
            const float a = 0.25f * triangle(i, 97 + 13 * c + seed);
            const float b = 0.15f * triangle(i, 331 + 7 * c + 3 * seed);
            const float n = 0.1f * noise(i * 2 + c, uint32_t(seed));
            mix[size_t(c) * size_t(frames) + size_t(i)] = a + b + n;
        }
    return mix;
}

// reference.test_tensor (scale 1).
inline std::vector<float> testTensor(size_t count, int seed) {
    std::vector<float> values(count);
    for (size_t i = 0; i < count; i++) values[i] = noise(int64_t(i), uint32_t(seed));
    return values;
}

inline std::vector<float> golden(const lgstems::LGDMFile &file, const char *name, size_t expected) {
    const lgstems::TensorRef *ref = file.find(name);
    std::vector<float> values;
    if (!ref || ref->dtype != lgstems::kDtypeF32 || (expected && size_t(ref->count) != expected)) {
        std::printf("FAIL golden %s missing or of the wrong size\n", name);
        ++failures;
        return values;
    }
    values.resize(size_t(ref->count));
    ref->widen(values.data());
    return values;
}

struct Difference {
    double maxAbs = 0, maxRef = 0, snr = 0;
    double relative() const { return maxAbs / std::fmax(maxRef, 1e-30); }
};

inline Difference compare(const float *a, const float *b, size_t n) {
    Difference d;
    double error = 0, signal = 0;
    for (size_t i = 0; i < n; i++) {
        const double e = double(a[i]) - double(b[i]);
        d.maxAbs = std::fmax(d.maxAbs, std::fabs(e));
        d.maxRef = std::fmax(d.maxRef, std::fabs(double(b[i])));
        error += e * e;
        signal += double(b[i]) * double(b[i]);
    }
    d.snr = 10 * std::log10((signal + 1e-300) / (error + 1e-300));
    return d;
}

inline bool exists(const std::string &path) {
    struct stat info {};
    return stat(path.c_str(), &info) == 0;
}

// The full model: GRILLA_STEMS_MODEL, else ~/.cache/la-grilla/stems/htdemucs-4s.lgdm; "" when absent.
inline std::string fullModelPath() {
    if (const char *path = std::getenv("GRILLA_STEMS_MODEL")) return exists(path) ? path : "";
    const char *home = std::getenv("HOME");
    if (!home) return "";
    const std::string path = std::string(home) + "/.cache/la-grilla/stems/htdemucs-4s.lgdm";
    return exists(path) ? path : "";
}

inline bool fullModelRequired() {
    const char *value = std::getenv("GRILLA_STEMS_REQUIRE");
    return value && value[0] == '1';
}

inline const char *fixtures() { return "Tests/Fixtures/stems/"; }

// The input of segment `index` from a planar mix, interleaved, zeros outside the source.
inline void segmentInput(const LGStemsJob *job, int index, const float *mix, int64_t frames, int segmentFrames, std::vector<float> &input) {
    input.assign(size_t(2 * segmentFrames), 0.f);
    const int64_t start = lg_stems_job_segment_start(job, index);
    for (int64_t n = 0; n < segmentFrames; n++) {
        const int64_t frame = start + n;
        if (frame < 0 || frame >= frames) continue;
        for (int c = 0; c < 2; c++) input[size_t(2 * n + c)] = mix[size_t(c) * size_t(frames) + size_t(frame)];
    }
}

// Copies `count` returned frames (stem blocks of `capacity`) into a planar [sources × 2][frames] output.
inline void collect(const float *out, int64_t capacity, int64_t first, int64_t count, int sources, int64_t frames, std::vector<float> &planar) {
    for (int s = 0; s < sources; s++)
        for (int c = 0; c < 2; c++)
            for (int64_t n = 0; n < count; n++)
                planar[(size_t(s) * 2 + size_t(c)) * size_t(frames) + size_t(first + n)] = out[size_t(s) * size_t(capacity) * 2 + size_t(n) * 2 + size_t(c)];
}

// Runs a whole job through the public API; returns the planar stems ([sources × 2][frames]) or an empty
// vector on an error (counted as a failure).
inline std::vector<float> separate(LGStemsModel *model, const std::vector<float> &mix, int64_t frames, float mean, float std,
                                   const LGStemsOptions &options, std::vector<double> *seconds = nullptr) {
    LGStemsModelInfo info{};
    lg_stems_info(model, &info);
    LGStemsJob *job = lg_stems_job_create(model, frames, mean, std, &options);
    if (!job) { std::printf("FAIL job create\n"); ++failures; return {}; }
    std::vector<float> planar(size_t(info.sources) * 2 * size_t(frames), 0.f), input;
    std::vector<float> out(size_t(info.sources) * 2 * size_t(info.segmentFrames));
    int64_t expected = 0;
    for (int index = 0; index < lg_stems_job_segments(job); index++) {
        segmentInput(job, index, mix.data(), frames, info.segmentFrames, input);
        int64_t first = -1;
        const int64_t count = lg_stems_job_run(job, index, input.data(), out.data(), info.segmentFrames, &first);
        if (count < 0 || first != expected) {
            std::printf("FAIL segment %d returned %lld frames from %lld (expected from %lld)\n", index, (long long)count, (long long)first, (long long)expected);
            ++failures;
            lg_stems_job_destroy(job);
            return {};
        }
        collect(out.data(), info.segmentFrames, first, count, info.sources, frames, planar);
        expected += count;
        if (seconds) {
            LGStemsStats stats{};
            lg_stems_job_stats(job, &stats);
            seconds->push_back(stats.lastSegmentSeconds);
        }
    }
    int64_t first = -1;
    const int64_t rest = lg_stems_job_flush(job, out.data(), info.segmentFrames, &first);
    if (rest != 0 || expected != frames) { std::printf("FAIL flush %lld, returned %lld of %lld\n", (long long)rest, (long long)expected, (long long)frames); ++failures; }
    lg_stems_job_destroy(job);
    return planar;
}

}  // namespace stemstest
#endif
