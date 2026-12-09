// 61 · The tiny HTDemucs end to end (group S, architect B2 `stems_tiny_test`, gate day 7): the real architecture
// with channels 8, depth 4 and two transformer layers, seeded random weights made by the reference PyTorch
// class (Tests/Fixtures/stems/htdemucs-tiny.lgdm). Through the public C API a 20 s test mix is separated in 4
// segments and compared with demucs apply_model(shifts = 0, overlap = 0.25) ≤ 1e-4 absolute: every 64th frame
// and dense windows over every segment seam; a 3 s mix (one segment padded around its centre) the same way;
// one raw segment forward. Also: the output does not change with the thread count or the attention block
// size, segments must run in order, a too-small output buffer changes nothing, and bad arguments are refused.
#include "HTDemucs.hpp"
#include "stems_test_support.hpp"
#include <cstring>

using namespace lgstems;
using namespace stemstest;

namespace {

double worstOver(const std::vector<float> &planar, int64_t frames, const std::vector<float> &reference, int64_t step) {
    const int64_t kept = (frames + step - 1) / step;
    double worst = 0;
    for (int p = 0; p < 8; p++)
        for (int64_t k = 0; k < kept; k++)
            worst = std::fmax(worst, std::fabs(double(planar[size_t(p) * size_t(frames) + size_t(k * step)]) - reference[size_t(p) * size_t(kept) + size_t(k)]));
    return worst;
}

}  // namespace

int main() {
    const std::string path = std::string(fixtures()) + "htdemucs-tiny.lgdm";
    LGStemsModel *model = lg_stems_open(path.c_str(), 1);
    CHECK(model != nullptr, "cannot open %s", path.c_str());
    std::string error;
    auto goldens = LGDMFile::open((std::string(fixtures()) + "tiny-golden.lgdm").c_str(), true, &error);
    CHECK(goldens != nullptr, "tiny-golden.lgdm: %s", error.c_str());
    if (!model || !goldens) { std::printf("stems_tiny_test: %d failure(s)\n", failures); return 1; }
    LGStemsModelInfo info{};
    CHECK(lg_stems_info(model, &info) == 1, "info");
    CHECK(std::strcmp(info.architecture, "htdemucs") == 0 && info.rate == 44100 && info.sources == 4 && info.segmentFrames == 343980 &&
              info.parameters == 339936 && std::strlen(info.sha256) == 64,
          "info: %s %d %d %d %lld", info.architecture, info.rate, info.sources, info.segmentFrames, (long long)info.parameters);

    const int64_t frames = 20 * 44100;
    const std::vector<float> mix = testMix(frames, 5);
    const float mean = golden(*goldens, "mean", 1)[0], std = golden(*goldens, "std", 1)[0];
    LGStemsOptions options{2, 256, 0.25f, 0};
    const std::vector<float> stems = separate(model, mix, frames, mean, std, options);
    if (!stems.empty()) {
        // Every 64th frame.
        const std::vector<float> decimated = golden(*goldens, "decimated", 0);
        const double worst = worstOver(stems, frames, decimated, 64);
        CHECK(worst <= 1e-4, "20 s separation vs apply_model: max error %g", worst);
        // Dense windows over the seams.
        const std::vector<float> starts = golden(*goldens, "window_starts", 0), windows = golden(*goldens, "windows", 0);
        double seams = 0;
        const size_t count = starts.size(), width = 256;
        for (int p = 0; p < 8; p++)
            for (size_t w = 0; w < count; w++)
                for (size_t n = 0; n < width; n++) {
                    const size_t frame = size_t(starts[w]) + n;
                    seams = std::fmax(seams, std::fabs(double(stems[size_t(p) * size_t(frames) + frame]) - windows[(size_t(p) * count + w) * width + n]));
                }
        CHECK(seams <= 1e-4, "segment seams vs apply_model: max error %g", seams);
        std::printf("stems_tiny: 20 s, 4 segments: max error %.2g (decimated), %.2g (seams)\n", worst, seams);
        // The same output with another thread count and attention block size.
        LGStemsOptions other{1, 64, 0.25f, 0};
        const std::vector<float> again = separate(model, mix, frames, mean, std, other);
        CHECK(again.size() == stems.size() && std::memcmp(again.data(), stems.data(), stems.size() * sizeof(float)) == 0,
              "output changed with threads/attention rows");
    }
    // A 3 s mix: one segment, padded around its centre.
    {
        const int64_t shortFrames = 3 * 44100;
        const std::vector<float> shortMix = testMix(shortFrames, 6);
        const float shortMean = golden(*goldens, "short_mean", 1)[0], shortStd = golden(*goldens, "short_std", 1)[0];
        LGStemsJob *job = lg_stems_job_create(model, shortFrames, shortMean, shortStd, &options);
        CHECK(job && lg_stems_job_segments(job) == 1 && lg_stems_job_segment_start(job, 0) == -(343980 - shortFrames) / 2,
              "short job plan (start %lld)", job ? (long long)lg_stems_job_segment_start(job, 0) : 0LL);
        lg_stems_job_destroy(job);
        const std::vector<float> shortStems = separate(model, shortMix, shortFrames, shortMean, shortStd, options);
        if (!shortStems.empty()) {
            const double worst = worstOver(shortStems, shortFrames, golden(*goldens, "short", 0), 32);
            CHECK(worst <= 1e-4, "3 s separation vs apply_model: max error %g", worst);
            std::printf("stems_tiny: 3 s, 1 segment: max error %.2g\n", worst);
        }
    }
    // One raw forward of the model (no overlap-add, no normalisation by the job).
    {
        auto file = LGDMFile::open(path.c_str(), false, &error);
        Spec spec;
        CHECK(file && spec.bind(*file, &error), "bind: %s", error.c_str());
        if (file) {
            Pool pool(2);
            Arena arena(0);
            Work work;
            work.pool = &pool;
            work.arena = &arena;
            FFT fft(spec.config.nfft);
            const std::vector<double> window = hannWindow(spec.config.nfft);
            const std::vector<float> segment = testMix(343980, 9);
            std::vector<float> out(size_t(8) * 343980);
            FlushDenormals flush;
            forwardSegment(spec, fft, window, segment.data(), out.data(), work);
            const double worst = worstOver(out, 343980, golden(*goldens, "raw", 0), 64);
            CHECK(worst <= 1e-4, "raw forward vs PyTorch: max error %g", worst);
            std::printf("stems_tiny: raw forward max error %.2g, %.2f GFLOP\n", worst, work.flops / 1e9);
        }
    }
    // API edges.
    {
        CHECK(lg_stems_job_create(nullptr, 1000, 0, 1, nullptr) == nullptr, "NULL model");
        CHECK(lg_stems_job_create(model, 0, 0, 1, nullptr) == nullptr, "zero frames");
        LGStemsJob *job = lg_stems_job_create(model, frames, mean, std, nullptr);
        CHECK(job != nullptr, "default options");
        std::vector<float> input(size_t(2) * 343980, 0.f), out(size_t(8) * 343980);
        int64_t first = 0;
        CHECK(lg_stems_job_run(job, 1, input.data(), out.data(), 343980, &first) == LG_STEMS_ERROR_ORDER, "out of order");
        CHECK(lg_stems_job_run(job, 0, input.data(), out.data(), 1000, &first) == LG_STEMS_ERROR_CAPACITY, "capacity");
        CHECK(lg_stems_job_run(job, 0, nullptr, out.data(), 343980, &first) == LG_STEMS_ERROR_ARGUMENT, "NULL input");
        CHECK(lg_stems_job_run(job, 0, input.data(), out.data(), 343980, &first) == 257985 && first == 0, "first segment after refusals");
        CHECK(lg_stems_job_flush(job, out.data(), 343980, &first) == 0, "nothing to flush mid-way");
        LGStemsStats stats{};
        CHECK(lg_stems_job_stats(job, &stats) == 1 && stats.peakBytes > 0 && stats.lastSegmentSeconds > 0, "stats");
        lg_stems_job_destroy(job);
    }
    lg_stems_close(model);
    if (failures) { std::printf("stems_tiny_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_tiny_test: OK\n");
    return 0;
}
