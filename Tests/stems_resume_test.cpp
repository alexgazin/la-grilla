// 61 · Stems resume (group S, architect B2 `stems_resume_test`): the app's pipeline with the tiny model — job →
// 44.1 → 48 kHz resampler per stem → Int16 CAF per stem — is killed after segment k with a checkpoint (job file,
// resampler states, CAF frame counts), after the next segment had already been appended, then restored on another
// thread count. The four CAF files are byte-identical (sha256) to an uninterrupted run, and so are the floats the
// job returns after the restore. Damaged checkpoints are refused.
#include "GrillaStems.h"
#include "stems_test_support.hpp"
#include <cstring>
#include <fstream>
#include <iterator>
#include <unistd.h>

using namespace stemstest;

namespace {

const int kSegment = 343980;

struct Sink {
    LGResampler *resampler[4] = {};
    LGCAFWriter *writer[4] = {};
    int64_t frames[4] = {};
    std::vector<float> block, resampled;
};

std::string stemPath(const std::string &dir, int s) { return dir + "/stem" + std::to_string(s) + ".caf"; }

void openSink(Sink &sink, const std::string &dir) {
    for (int s = 0; s < 4; s++) {
        sink.resampler[s] = lg_resampler_create(44100, 48000, 2);
        sink.writer[s] = lg_caf_create(stemPath(dir, s).c_str(), 48000, 2);
        CHECK(sink.resampler[s] && sink.writer[s], "sink %d", s);
    }
}

void feed(Sink &sink, const float *out, int64_t capacity, int64_t count) {
    sink.resampled.resize(size_t(2) * 400000);
    for (int s = 0; s < 4; s++) {
        const int got = lg_resampler_process(sink.resampler[s], out + size_t(s) * size_t(capacity) * 2, int32_t(count), sink.resampled.data(), 400000);
        CHECK(got >= 0, "resample %d", got);
        if (got > 0) CHECK(lg_caf_append(sink.writer[s], sink.resampled.data(), got) == 1, "append");
        sink.frames[s] += got;
    }
}

void finish(Sink &sink, char sha[4][65]) {
    sink.resampled.resize(size_t(2) * 400000);
    for (int s = 0; s < 4; s++) {
        const int got = lg_resampler_process(sink.resampler[s], nullptr, 0, sink.resampled.data(), 400000);
        if (got > 0) lg_caf_append(sink.writer[s], sink.resampled.data(), got);
        sink.frames[s] += got;
        CHECK(lg_caf_close(sink.writer[s], sha[s]) == 1, "close");
        lg_resampler_destroy(sink.resampler[s]);
    }
}

void drop(Sink &sink) {
    for (int s = 0; s < 4; s++) {
        lg_caf_close(sink.writer[s], nullptr);
        lg_resampler_destroy(sink.resampler[s]);
        sink.writer[s] = nullptr;
        sink.resampler[s] = nullptr;
    }
}

std::string temporaryDirectory() {
    const char *base = std::getenv("TMPDIR");
    std::string pattern = std::string(base && *base ? base : "/tmp") + "/stems-resume.XXXXXX";
    std::vector<char> buffer(pattern.begin(), pattern.end());
    buffer.push_back(0);
    return mkdtemp(buffer.data()) ? std::string(buffer.data()) : std::string();
}

}  // namespace

int main() {
    LGStemsModel *model = lg_stems_open((std::string(fixtures()) + "htdemucs-tiny.lgdm").c_str(), 0);
    CHECK(model != nullptr, "open");
    const std::string dirA = temporaryDirectory(), dirB = temporaryDirectory();
    if (!model || dirA.empty() || dirB.empty()) return 1;
    const int64_t frames = 20 * 44100;
    const std::vector<float> mix = testMix(frames, 5);
    const float mean = 0.0021f, std = 0.21f;
    std::vector<float> input, out(size_t(8) * kSegment);
    // Uninterrupted.
    char shaA[4][65];
    std::vector<float> floatsA;
    int segments = 0;
    {
        LGStemsOptions options{2, 256, 0.25f, 0};
        LGStemsJob *job = lg_stems_job_create(model, frames, mean, std, &options);
        segments = lg_stems_job_segments(job);
        Sink sink;
        openSink(sink, dirA);
        for (int index = 0; index < segments; index++) {
            segmentInput(job, index, mix.data(), frames, kSegment, input);
            int64_t first = 0;
            const int64_t count = lg_stems_job_run(job, index, input.data(), out.data(), kSegment, &first);
            CHECK(count > 0, "segment %d", index);
            if (index >= 2) floatsA.insert(floatsA.end(), out.begin(), out.begin() + std::ptrdiff_t(count * 2));  // drums block
            feed(sink, out.data(), kSegment, count);
        }
        finish(sink, shaA);
        CHECK(sink.frames[0] == 960000, "48 kHz frames %lld", (long long)sink.frames[0]);
        lg_stems_job_destroy(job);
    }
    // Killed after segment 1 (checkpoint), segment 2 already appended, restored with one thread.
    char shaB[4][65];
    std::vector<float> floatsB;
    {
        const int k = 1;
        const std::string checkpoint = dirB + "/job.checkpoint";
        std::vector<uint8_t> states[4];
        int64_t cafFrames[4] = {};
        {
            LGStemsOptions options{2, 256, 0.25f, 0};
            LGStemsJob *job = lg_stems_job_create(model, frames, mean, std, &options);
            Sink sink;
            openSink(sink, dirB);
            for (int index = 0; index <= k + 1; index++) {
                segmentInput(job, index, mix.data(), frames, kSegment, input);
                int64_t first = 0;
                const int64_t count = lg_stems_job_run(job, index, input.data(), out.data(), kSegment, &first);
                feed(sink, out.data(), kSegment, count);
                if (index == k) {
                    CHECK(lg_stems_job_save(job, checkpoint.c_str()) == 1, "save");
                    for (int s = 0; s < 4; s++) {
                        const int32_t size = lg_resampler_save(sink.resampler[s], nullptr, 0);
                        states[s].resize(size_t(size));
                        CHECK(lg_resampler_save(sink.resampler[s], states[s].data(), size) == size, "resampler save");
                        cafFrames[s] = sink.frames[s];
                    }
                }
            }
            drop(sink);  // the kill: no flush, no final close of the stream
            lg_stems_job_destroy(job);
        }
        // The checkpoint is about 3 MB.
        std::ifstream sizeCheck(checkpoint, std::ios::binary | std::ios::ate);
        const long long bytes = (long long)sizeCheck.tellg();
        CHECK(bytes > 2500000 && bytes < 3500000, "checkpoint %lld bytes", bytes);
        // Damaged checkpoints are refused.
        {
            std::ifstream in(checkpoint, std::ios::binary);
            std::vector<char> blob((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
            const std::string damaged = dirB + "/damaged.checkpoint";
            blob[blob.size() / 2] ^= 1;
            std::ofstream(damaged, std::ios::binary).write(blob.data(), std::streamsize(blob.size()));
            CHECK(lg_stems_job_restore(model, damaged.c_str(), nullptr) == nullptr, "damaged checkpoint accepted");
            std::ofstream(damaged, std::ios::binary).write(blob.data(), std::streamsize(blob.size() - 100));
            CHECK(lg_stems_job_restore(model, damaged.c_str(), nullptr) == nullptr, "truncated checkpoint accepted");
            unlink(damaged.c_str());
        }
        LGStemsOptions other{1, 128, 0.25f, 0};
        LGStemsJob *job = lg_stems_job_restore(model, checkpoint.c_str(), &other);
        CHECK(job != nullptr, "restore");
        if (job) {
            Sink sink;
            for (int s = 0; s < 4; s++) {
                sink.resampler[s] = lg_resampler_restore(states[s].data(), int32_t(states[s].size()));
                sink.writer[s] = lg_caf_resume(stemPath(dirB, s).c_str(), 48000, 2, cafFrames[s]);
                sink.frames[s] = cafFrames[s];
                CHECK(sink.resampler[s] && sink.writer[s], "resume sink %d", s);
            }
            for (int index = k + 1; index < segments; index++) {
                segmentInput(job, index, mix.data(), frames, kSegment, input);
                int64_t first = 0;
                const int64_t count = lg_stems_job_run(job, index, input.data(), out.data(), kSegment, &first);
                CHECK(count > 0, "resumed segment %d: %lld", index, (long long)count);
                if (index >= 2) floatsB.insert(floatsB.end(), out.begin(), out.begin() + std::ptrdiff_t(count * 2));
                feed(sink, out.data(), kSegment, count);
            }
            finish(sink, shaB);
            lg_stems_job_destroy(job);
            for (int s = 0; s < 4; s++) CHECK(std::strcmp(shaA[s], shaB[s]) == 0, "stem %d differs after resume: %s vs %s", s, shaA[s], shaB[s]);
            CHECK(floatsA == floatsB, "returned floats differ after resume");
        }
    }
    for (const std::string &dir : {dirA, dirB}) {
        for (int s = 0; s < 4; s++) unlink(stemPath(dir, s).c_str());
        unlink((dir + "/job.checkpoint").c_str());
        rmdir(dir.c_str());
    }
    lg_stems_close(model);
    if (failures) { std::printf("stems_resume_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_resume_test: OK\n");
    return 0;
}
