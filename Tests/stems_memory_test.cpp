// 61 · Stems working memory (group S, architect B2 `stems_memory_test`, A1.4): with the tiny model, no heap
// allocation at all (operator new hooked, every thread) and no system allocation by the arena after the first
// segment; the arena's measured peak and its planned block within 10 % of the analytic estimate
// (estimatePeakBytes, the A1.4 table's model); a memory limit below the need fails the segment with
// LG_STEMS_ERROR_MEMORY and leaves the job usable. With the full model cached the A1.4 numbers are printed;
// GRILLA_STEMS_FULL=1 or GRILLA_STEMS_REQUIRE=1 also runs the estimate check on it (two full segments).
#include "HTDemucs.hpp"
#include "stems_test_support.hpp"
#include <atomic>
#include <cstring>
#include <new>

static std::atomic<bool> counting{false};
static std::atomic<unsigned> allocations{0};
[[gnu::noinline]] void *operator new(std::size_t size) {
    if (counting.load(std::memory_order_relaxed)) allocations++;
    if (void *p = std::malloc(size ? size : 1)) return p;
    throw std::bad_alloc();
}
[[gnu::noinline]] void *operator new[](std::size_t size) { return ::operator new(size); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

using namespace lgstems;
using namespace stemstest;

namespace {

// Two segments straight through forwardSegment with an arena: measured peak and plan against the estimate.
void checkEstimate(const char *what, const Spec &spec, int threads, int rows) {
    Pool pool(threads);
    Arena arena(0);
    Work work;
    work.pool = &pool;
    work.arena = &arena;
    work.attentionRows = rows;
    FFT fft(spec.config.nfft);
    const std::vector<double> window = hannWindow(spec.config.nfft);
    const int L = spec.config.segmentFrames;
    const std::vector<float> mix = testMix(L, 4);
    std::vector<float> out(spec.config.sources.size() * 2 * size_t(L));
    FlushDenormals flush;
    forwardSegment(spec, fft, window, mix.data(), out.data(), work);
    CHECK(arena.endSegment(), "%s: plan", what);
    const uint64_t system = arena.systemAllocations();
    forwardSegment(spec, fft, window, mix.data(), out.data(), work);
    CHECK(arena.endSegment(), "%s: repeat", what);
    CHECK(arena.systemAllocations() == system && arena.mismatches() == 0, "%s: arena allocated after the first segment (%llu → %llu, %llu misses)",
          what, (unsigned long long)system, (unsigned long long)arena.systemAllocations(), (unsigned long long)arena.mismatches());
    const double estimate = double(estimatePeakBytes(spec, threads, rows));
    const double peak = double(arena.peakLiveBytes()), capacity = double(arena.capacityBytes());
    CHECK(std::fabs(peak - estimate) <= 0.1 * estimate, "%s: peak %.1f MB vs estimate %.1f MB", what, peak / 1e6, estimate / 1e6);
    CHECK(capacity >= peak && capacity <= 1.1 * estimate, "%s: planned block %.1f MB vs estimate %.1f MB", what, capacity / 1e6, estimate / 1e6);
    std::printf("stems_memory: %-6s threads %d rows %4d: peak %.1f MB, planned %.1f MB, estimate %.1f MB\n", what, threads, rows, peak / 1e6,
                capacity / 1e6, estimate / 1e6);
}

}  // namespace

int main() {
    const std::string path = std::string(fixtures()) + "htdemucs-tiny.lgdm";
    std::string error;
    auto file = LGDMFile::open(path.c_str(), false, &error);
    Spec spec;
    CHECK(file && spec.bind(*file, &error), "tiny: %s", error.c_str());
    if (!file) return 1;
    checkEstimate("tiny", spec, 1, 256);
    checkEstimate("tiny", spec, 3, 128);
    // Through the public API: no heap allocation after the first segment, on any thread.
    LGStemsModel *model = lg_stems_open(path.c_str(), 0);
    CHECK(model != nullptr, "open");
    const int64_t frames = 20 * 44100;
    const std::vector<float> mix = testMix(frames, 5);
    LGStemsOptions options{2, 256, 0.25f, 0};
    LGStemsJob *job = lg_stems_job_create(model, frames, 0.f, 0.2f, &options);
    CHECK(job != nullptr, "job");
    std::vector<float> input, out(size_t(8) * 343980);
    for (int index = 0; job && index < lg_stems_job_segments(job); index++) {
        segmentInput(job, index, mix.data(), frames, 343980, input);
        if (index == 1) counting = true;
        int64_t first = 0;
        const int64_t count = lg_stems_job_run(job, index, input.data(), out.data(), 343980, &first);
        CHECK(count > 0, "segment %d: %lld", index, (long long)count);
    }
    counting = false;
    CHECK(allocations.load() == 0, "%u heap allocations after the first segment", allocations.load());
    if (job) {
        LGStemsStats stats{};
        lg_stems_job_stats(job, &stats);
        const double buffers = 4.0 * 343980 * (8 + 1 + 1 + 2 + 8);
        const double expected = double(estimatePeakBytes(spec, 2, 256)) + buffers;
        CHECK(std::fabs(double(stats.peakBytes) - expected) <= 0.1 * expected, "job peak %.1f MB vs %.1f MB", stats.peakBytes / 1e6, expected / 1e6);
        lg_stems_job_destroy(job);
    }
    // A limit below the need fails cleanly; the job still runs once the limit allows it.
    {
        LGStemsOptions tight{2, 256, 0.25f, 1 << 20};
        LGStemsJob *small = lg_stems_job_create(model, frames, 0.f, 0.2f, &tight);
        segmentInput(small, 0, mix.data(), frames, 343980, input);
        int64_t first = 0;
        CHECK(lg_stems_job_run(small, 0, input.data(), out.data(), 343980, &first) == LG_STEMS_ERROR_MEMORY, "1 MB limit did not fail");
        CHECK(lg_stems_job_run(small, 0, input.data(), out.data(), 343980, &first) == LG_STEMS_ERROR_MEMORY, "retry under the same limit");
        lg_stems_job_destroy(small);
        LGStemsOptions enough{2, 256, 0.25f, int64_t(1.2 * double(estimatePeakBytes(spec, 2, 256)))};
        LGStemsJob *fits = lg_stems_job_create(model, frames, 0.f, 0.2f, &enough);
        CHECK(lg_stems_job_run(fits, 0, input.data(), out.data(), 343980, &first) == 257985, "a 1.2 × estimate limit failed");
        lg_stems_job_destroy(fits);
    }
    lg_stems_close(model);
    // The full model, when cached: the estimate holds there too; the A1.4 numbers.
    const std::string full = fullModelPath();
    if (!full.empty()) {
        auto fullFile = LGDMFile::open(full.c_str(), false, &error);
        Spec fullSpec;
        if (fullFile && fullSpec.bind(*fullFile, &error)) {
            const char *wanted = std::getenv("GRILLA_STEMS_FULL");
            if ((wanted && wanted[0] == '1') || fullModelRequired()) checkEstimate("full", fullSpec, 2, 256);
            for (int threads : {1, 2, 4})
                for (int rows : {256, 128})
                    std::printf("stems_memory: full model estimate, %d thread(s), %d attention rows: %.1f MB\n", threads, rows,
                                estimatePeakBytes(fullSpec, threads, rows) / 1e6);
        }
    } else {
        std::printf("stems_memory: full model not cached, its check skipped\n");
    }
    if (failures) { std::printf("stems_memory_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_memory_test: OK\n");
    return 0;
}
