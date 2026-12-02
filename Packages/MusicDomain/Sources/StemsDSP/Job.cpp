// 61 · Stems jobs (group S, architect A1.3–A1.4): the C API of GrillaStems.h around the HTDemucs forward pass.
// Segments, cross-fade weights and the padding of the last segment follow demucs 4.0.1 apply_model(shifts = 0,
// split = True) exactly; the normalisation by the mono mix follows separate.py. Finished frames leave the job
// after every segment; only the overlap tail stays, and that tail is what a checkpoint saves.
#include "GrillaStems.h"
#include "HTDemucs.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <memory>
#include <new>
#include <unistd.h>

using namespace lgstems;

struct LGStemsModel {
    std::unique_ptr<LGDMFile> file;
    Spec spec;
    LGStemsModelInfo info{};
    std::unique_ptr<FFT> fft;
    std::vector<double> window;
};

struct LGStemsJob {
    LGStemsModel *model = nullptr;
    LGStemsOptions options{};
    int64_t frames = 0;
    float mean = 0, std = 1;
    int segmentFrames = 0, sources = 0, channels = 2;
    int64_t stride = 0;
    int segments = 0;
    int next = 0;          // segments run
    int64_t emitted = 0;   // frames returned
    int64_t accStart = 0;  // source frame of acc[0]
    std::vector<float> acc;        // [sources × channels][segmentFrames]: Σ weight × output
    std::vector<float> weightSum;  // [segmentFrames]: Σ weight
    std::vector<float> weights;    // the triangular cross-fade
    std::vector<float> mix;        // the normalised segment input, planar
    std::vector<float> output;     // the model's output for a segment, planar
    std::unique_ptr<Pool> pool;
    std::unique_ptr<Arena> arena;
    Work work;
    double lastSeconds = 0;
    int64_t peakBytes = 0;
};

namespace {

const uint32_t kCheckpointVersion = 1;

LGStemsOptions normalise(const LGStemsOptions *o) {
    LGStemsOptions options{2, 256, 0.25f, 0};
    if (o) options = *o;
    if (options.threads <= 0) options.threads = 2;
    options.threads = std::min(8, options.threads);
    if (options.attentionRows <= 0) options.attentionRows = 256;
    options.attentionRows = std::max(16, std::min(4096, options.attentionRows));
    if (!(options.overlap > 0)) options.overlap = 0.25f;
    options.overlap = std::min(0.75f, options.overlap);
    if (options.memoryLimitBytes < 0) options.memoryLimitBytes = 0;
    return options;
}

int64_t segmentOffset(const LGStemsJob *j, int index) { return int64_t(index) * j->stride; }
int64_t chunkLength(const LGStemsJob *j, int index) { return std::min<int64_t>(j->segmentFrames, j->frames - segmentOffset(j, index)); }
// Frames that are final once `ran` segments have run.
int64_t finalFrames(const LGStemsJob *j, int ran) {
    if (ran <= 0) return 0;
    if (ran >= j->segments) return j->frames;
    return segmentOffset(j, ran);
}

LGStemsJob *makeJob(LGStemsModel *m, int64_t frames, float mean, float std, const LGStemsOptions &options) {
    std::unique_ptr<LGStemsJob> job(new (std::nothrow) LGStemsJob());
    if (!job) return nullptr;
    try {
        const Spec &spec = m->spec;
        job->model = m;
        job->options = options;
        job->frames = frames;
        job->mean = std::isfinite(mean) ? mean : 0.f;
        job->std = (std::isfinite(std) && std > 0) ? std : 1.f;
        job->segmentFrames = spec.config.segmentFrames;
        job->sources = int(spec.config.sources.size());
        job->channels = spec.config.audioChannels;
        // demucs: stride = int((1 − overlap) × segment); offsets = range(0, length, stride).
        job->stride = std::max<int64_t>(1, int64_t((1.0 - double(options.overlap)) * job->segmentFrames));
        job->segments = int((frames + job->stride - 1) / job->stride);
        const size_t L = size_t(job->segmentFrames);
        const size_t planes = size_t(job->sources) * size_t(job->channels);
        job->acc.assign(planes * L, 0.f);
        job->weightSum.assign(L, 0.f);
        job->mix.assign(size_t(job->channels) * L, 0.f);
        job->output.assign(planes * L, 0.f);
        // weight = cat(arange(1, L//2 + 1), arange(L − L//2, 0, −1)) / max (float32, as torch).
        job->weights.resize(L);
        const int64_t half = int64_t(L) / 2;
        float largest = 0;
        for (int64_t k = 0; k < int64_t(L); k++) {
            const float value = k < half ? float(k + 1) : float(int64_t(L) - half - (k - half));
            job->weights[size_t(k)] = value;
            largest = std::max(largest, value);
        }
        for (auto &value : job->weights) value = value / largest;
        job->pool.reset(new Pool(options.threads));
        job->arena.reset(new Arena(options.memoryLimitBytes));
        job->work.pool = job->pool.get();
        job->work.arena = job->arena.get();
        job->work.attentionRows = options.attentionRows;
#if defined(__APPLE__)
        const char *portable = std::getenv("GRILLA_STEMS_PORTABLE_GEMM");
        job->work.gemm.accelerate = !(portable && portable[0] == '1');
#endif
    } catch (...) {
        return nullptr;
    }
    return job.release();
}

int64_t jobBufferBytes(const LGStemsJob *j) {
    return int64_t(sizeof(float)) * int64_t(j->acc.size() + j->weightSum.size() + j->weights.size() + j->mix.size() + j->output.size());
}

// Writes acc / weightSum × std + mean for source frames [first, first + count) into the stem blocks of out.
void emit(const LGStemsJob *j, int64_t first, int64_t count, float *out, int64_t capacity) {
    const size_t L = size_t(j->segmentFrames);
    for (int s = 0; s < j->sources; s++) {
        float *block = out + size_t(s) * size_t(capacity) * size_t(j->channels);
        for (int c = 0; c < j->channels; c++) {
            const float *plane = j->acc.data() + (size_t(s) * size_t(j->channels) + size_t(c)) * L;
            for (int64_t n = 0; n < count; n++) {
                const size_t at = size_t(first + n - j->accStart);
                const float value = plane[at] / j->weightSum[at];
                block[size_t(n) * size_t(j->channels) + size_t(c)] = value * j->std + j->mean;
            }
        }
    }
}

bool writeAll(int descriptor, const void *data, size_t bytes) {
    const uint8_t *cursor = static_cast<const uint8_t *>(data);
    while (bytes > 0) {
        const ssize_t wrote = ::write(descriptor, cursor, bytes);
        if (wrote <= 0) return false;
        cursor += wrote;
        bytes -= size_t(wrote);
    }
    return true;
}

bool readAll(int descriptor, void *data, size_t bytes) {
    uint8_t *cursor = static_cast<uint8_t *>(data);
    while (bytes > 0) {
        const ssize_t got = ::read(descriptor, cursor, bytes);
        if (got <= 0) return false;
        cursor += got;
        bytes -= size_t(got);
    }
    return true;
}

struct CheckpointHeader {
    char magic[4];
    uint32_t version;
    char model[64];
    int64_t frames;
    float mean, std, overlap;
    int32_t segmentFrames, sources, channels, next;
    int64_t emitted, accStart, tail;
};

}  // namespace

extern "C" {

LGStemsModel *lg_stems_open(const char *lgdmPath, int verifyPayload) {
    try {
        std::unique_ptr<LGStemsModel> model(new LGStemsModel());
        std::string error;
        model->file = LGDMFile::open(lgdmPath, verifyPayload != 0, &error);
        if (!model->file) return nullptr;
        if (!model->spec.bind(*model->file, &error, false)) return nullptr;
        const Config &config = model->spec.config;
        std::snprintf(model->info.architecture, sizeof model->info.architecture, "%s", model->file->architecture().c_str());
        model->info.rate = config.samplerate;
        model->info.sources = int32_t(config.sources.size());
        model->info.segmentFrames = config.segmentFrames;
        model->info.parameters = config.parameters;
        std::memcpy(model->info.sha256, model->file->payloadSha256(), 65);
        model->fft.reset(new FFT(config.nfft));
        model->window = hannWindow(config.nfft);
        return model.release();
    } catch (...) {
        return nullptr;
    }
}

int lg_stems_info(const LGStemsModel *m, LGStemsModelInfo *info) {
    if (!m || !info) return 0;
    *info = m->info;
    return 1;
}

void lg_stems_close(LGStemsModel *m) { delete m; }

LGStemsJob *lg_stems_job_create(LGStemsModel *m, int64_t frames44k, float mean, float std, const LGStemsOptions *o) {
    if (!m || frames44k <= 0 || frames44k > (int64_t(1) << 40)) return nullptr;
    return makeJob(m, frames44k, mean, std, normalise(o));
}

int lg_stems_job_segments(const LGStemsJob *j) { return j ? j->segments : 0; }

int64_t lg_stems_job_segment_start(const LGStemsJob *j, int index) {
    if (!j || index < 0 || index >= j->segments) return 0;
    const int64_t delta = j->segmentFrames - chunkLength(j, index);
    return segmentOffset(j, index) - delta / 2;
}

int64_t lg_stems_job_run(LGStemsJob *j, int index, const float *input, float *out, int64_t capacity, int64_t *firstFrame) {
    if (!j || !input || !out || index < 0) return LG_STEMS_ERROR_ARGUMENT;
    if (index != j->next || index >= j->segments) return LG_STEMS_ERROR_ORDER;
    const int64_t first = j->emitted, last = finalFrames(j, index + 1);
    const int64_t count = last - first;
    if (capacity < count) return LG_STEMS_ERROR_CAPACITY;
    FlushDenormals flush;
    const auto started = std::chrono::steady_clock::now();
    const Spec &spec = j->model->spec;
    const size_t L = size_t(j->segmentFrames);
    const int A = j->channels;
    const int64_t start = lg_stems_job_segment_start(j, index);
    // The normalised input; frames outside the source are zeros after normalisation (TensorChunk.padded).
    for (int c = 0; c < A; c++) {
        float *plane = j->mix.data() + size_t(c) * L;
        for (size_t n = 0; n < L; n++) {
            const int64_t frame = start + int64_t(n);
            plane[n] = (frame >= 0 && frame < j->frames) ? (input[n * size_t(A) + size_t(c)] - j->mean) / j->std : 0.f;
        }
    }
    try {
        forwardSegment(spec, *j->model->fft, j->model->window, j->mix.data(), j->output.data(), j->work);
        if (!j->arena->endSegment()) {
            j->arena->abandon();
            return LG_STEMS_ERROR_MEMORY;
        }
    } catch (const OutOfMemory &) {
        j->arena->abandon();
        return LG_STEMS_ERROR_MEMORY;
    } catch (const std::bad_alloc &) {
        j->arena->abandon();
        return LG_STEMS_ERROR_MEMORY;
    }
    // Overlap-add (apply_model): move the accumulator to this segment's offset, add weight × output over the
    // segment's own frames (the centre of the padded window for a short last segment).
    const int64_t offset = segmentOffset(j, index), length = chunkLength(j, index);
    const int64_t shift = offset - j->accStart;
    const size_t planes = size_t(j->sources) * size_t(A);
    if (shift > 0) {
        const size_t keep = shift < int64_t(L) ? L - size_t(shift) : 0;
        for (size_t p = 0; p < planes; p++) {
            float *plane = j->acc.data() + p * L;
            if (keep) std::memmove(plane, plane + shift, keep * sizeof(float));
            std::fill(plane + keep, plane + L, 0.f);
        }
        if (keep) std::memmove(j->weightSum.data(), j->weightSum.data() + shift, keep * sizeof(float));
        std::fill(j->weightSum.begin() + std::ptrdiff_t(keep), j->weightSum.end(), 0.f);
        j->accStart = offset;
    }
    const size_t trim = size_t((int64_t(L) - length) / 2);
    for (size_t p = 0; p < planes; p++) {
        float *plane = j->acc.data() + p * L;
        const float *source = j->output.data() + p * L + trim;
        for (int64_t n = 0; n < length; n++) plane[n] += j->weights[size_t(n)] * source[n];
    }
    for (int64_t n = 0; n < length; n++) j->weightSum[size_t(n)] += j->weights[size_t(n)];
    emit(j, first, count, out, capacity);
    if (firstFrame) *firstFrame = first;
    j->emitted = last;
    j->next = index + 1;
    j->lastSeconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
    j->peakBytes = std::max(j->peakBytes, j->arena->capacityBytes() + jobBufferBytes(j));
    return count;
}

int64_t lg_stems_job_flush(LGStemsJob *j, float *out, int64_t capacity, int64_t *firstFrame) {
    if (!j || !out) return LG_STEMS_ERROR_ARGUMENT;
    const int64_t first = j->emitted, last = finalFrames(j, j->next);
    const int64_t count = std::max<int64_t>(0, last - first);
    if (capacity < count) return LG_STEMS_ERROR_CAPACITY;
    if (count > 0) emit(j, first, count, out, capacity);
    if (firstFrame) *firstFrame = first;
    j->emitted = std::max(j->emitted, last);
    return count;
}

int lg_stems_job_save(const LGStemsJob *j, const char *path) {
    if (!j || !path || !*path) return 0;
    CheckpointHeader header{};
    std::memcpy(header.magic, "LGSJ", 4);
    header.version = kCheckpointVersion;
    std::memcpy(header.model, j->model->info.sha256, 64);
    header.frames = j->frames;
    header.mean = j->mean;
    header.std = j->std;
    header.overlap = j->options.overlap;
    header.segmentFrames = j->segmentFrames;
    header.sources = j->sources;
    header.channels = j->channels;
    header.next = j->next;
    header.emitted = j->emitted;
    header.accStart = j->accStart;
    // The live tail: frames [emitted, accStart + segmentFrames) of the accumulator.
    const int64_t from = std::max<int64_t>(0, j->emitted - j->accStart);
    header.tail = std::max<int64_t>(0, int64_t(j->segmentFrames) - from);
    std::string partial;
    try { partial = std::string(path) + ".partial"; } catch (...) { return 0; }
    const int descriptor = ::open(partial.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (descriptor < 0) return 0;
    SHA256 hash;
    bool ok = writeAll(descriptor, &header, sizeof header);
    hash.update(&header, sizeof header);
    const size_t L = size_t(j->segmentFrames);
    const size_t planes = size_t(j->sources) * size_t(j->channels);
    for (size_t p = 0; ok && p <= planes; p++) {
        const float *source = (p < planes ? j->acc.data() + p * L : j->weightSum.data()) + from;
        ok = writeAll(descriptor, source, size_t(header.tail) * sizeof(float));
        hash.update(source, size_t(header.tail) * sizeof(float));
    }
    uint8_t digest[32];
    hash.finish(digest);
    ok = ok && writeAll(descriptor, digest, 32) && fsync(descriptor) == 0;
    if (::close(descriptor) != 0) ok = false;
    if (!ok || std::rename(partial.c_str(), path) != 0) {
        ::unlink(partial.c_str());
        return 0;
    }
    return 1;
}

LGStemsJob *lg_stems_job_restore(LGStemsModel *m, const char *path, const LGStemsOptions *o) {
    if (!m || !path) return nullptr;
    const int descriptor = ::open(path, O_RDONLY | O_CLOEXEC);
    if (descriptor < 0) return nullptr;
    CheckpointHeader header{};
    std::unique_ptr<LGStemsJob> job;
    bool ok = readAll(descriptor, &header, sizeof header) && std::memcmp(header.magic, "LGSJ", 4) == 0 && header.version == kCheckpointVersion &&
              std::memcmp(header.model, m->info.sha256, 64) == 0 && header.frames > 0 && header.segmentFrames == m->info.segmentFrames &&
              header.sources == m->info.sources && header.channels == m->spec.config.audioChannels;
    if (ok) {
        LGStemsOptions options = normalise(o);
        options.overlap = header.overlap;
        options = normalise(&options);
        ok = options.overlap == header.overlap;
        if (ok) job.reset(makeJob(m, header.frames, header.mean, header.std, options));
        ok = ok && job && header.next >= 0 && header.next <= job->segments && header.emitted == finalFrames(job.get(), header.next) &&
             header.tail >= 0 && header.tail <= header.segmentFrames && header.accStart >= 0 && header.accStart <= header.emitted &&
             header.emitted - header.accStart + header.tail == header.segmentFrames;
    }
    if (ok) {
        SHA256 hash;
        hash.update(&header, sizeof header);
        const size_t L = size_t(job->segmentFrames);
        const size_t planes = size_t(job->sources) * size_t(job->channels);
        const size_t from = size_t(header.emitted - header.accStart);
        for (size_t p = 0; ok && p <= planes; p++) {
            float *target = (p < planes ? job->acc.data() + p * L : job->weightSum.data()) + from;
            ok = readAll(descriptor, target, size_t(header.tail) * sizeof(float));
            hash.update(target, size_t(header.tail) * sizeof(float));
        }
        uint8_t digest[32], stored[32];
        hash.finish(digest);
        uint8_t extra;
        ok = ok && readAll(descriptor, stored, 32) && std::memcmp(digest, stored, 32) == 0 && ::read(descriptor, &extra, 1) == 0;
        if (ok) {
            job->next = header.next;
            job->emitted = header.emitted;
            job->accStart = header.accStart;
        }
    }
    ::close(descriptor);
    return ok ? job.release() : nullptr;
}

int lg_stems_job_stats(const LGStemsJob *j, LGStemsStats *s) {
    if (!j || !s) return 0;
    s->peakBytes = std::max(j->peakBytes, j->arena->capacityBytes() + jobBufferBytes(j));
    s->lastSegmentSeconds = j->lastSeconds;
    return 1;
}

void lg_stems_job_destroy(LGStemsJob *j) { delete j; }

}  // extern "C"
