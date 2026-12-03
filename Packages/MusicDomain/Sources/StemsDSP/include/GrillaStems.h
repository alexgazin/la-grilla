#ifndef GRILLA_STEMS_H
#define GRILLA_STEMS_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 61 · HTDemucs v4 (4 stems), worker threads only (group S, architect A1.3–A1.5, C1).
//
// The model is Meta's `htdemucs` (demucs 4.0.1, MIT), ported to portable C++: no CoreML, no Metal;
// on Apple platforms the matrix products go through Accelerate's cblas_sgemm, elsewhere through our
// blocked GEMM. The weights are an `.lgdm` file (scripts/stems/README.md) that is memory-mapped as
// f16 and widened tensor by tensor, so it never counts as dirty memory.
//
// One job separates one stretch of 44.1 kHz stereo audio. It is cut into segments of
// `segmentFrames` (343,980 = 7.8 s) with a stride of (1 − overlap) × segmentFrames, exactly as
// demucs' apply_model(shifts = 0, split = True): triangular cross-fade weights, the last short
// segment padded around its centre. The output is deterministic: the same model, input, options
// and build give the same floats, whatever the thread count, and a job restored from a checkpoint
// continues bit-identically.
//
// Calls on one job must not overlap; different jobs may run on different threads.

typedef struct LGStemsModel LGStemsModel; typedef struct LGStemsJob LGStemsJob;
// architecture "htdemucs"; rate 44100; sources 4 (drums, bass, other, vocals); segmentFrames
// 343980; parameters 41,984,456; sha256 = the payload hash (64 lowercase hex digits), which names
// the model.
typedef struct { char architecture[32]; int32_t rate, sources, segmentFrames; int64_t parameters; char sha256[65]; } LGStemsModelInfo;
// threads: worker threads (1…8; 2 by default, 0 = 2); each adds a few MB of tiles (full model:
// arena ≈ 151 MB with 1, 168 MB with 2, 202 MB with 4, plus ≈ 28 MB of job buffers). attentionRows:
// attention query rows per block (16…4096; 256 by default, 0 = 256); it bounds the attention tiles, but
// the full model's peak is set by its last decoder, so fewer threads is the way to need less memory.
// overlap: 0…0.75 (0.25 by default; a value ≤ 0 means 0.25). memoryLimitBytes: 0 = none, otherwise the
// arena may not grow past it and lg_stems_job_run fails with LG_STEMS_ERROR_MEMORY (the job stays usable).
typedef struct { int32_t threads, attentionRows; float overlap; int64_t memoryLimitBytes; } LGStemsOptions;   // 2, 256, 0.25, 0

// Errors returned (negative) by lg_stems_job_run and lg_stems_job_flush.
enum { LG_STEMS_ERROR_ARGUMENT = -1, LG_STEMS_ERROR_ORDER = -2, LG_STEMS_ERROR_CAPACITY = -3, LG_STEMS_ERROR_MEMORY = -4 };

// Opens an .lgdm file read-only and maps it. The header, the tensor table and every tensor's shape
// are checked against the model configuration on every open; verifyPayload = 1 also checks the
// payload's SHA-256 (once, at install: it reads all 84 MB). NULL for a missing, truncated, damaged
// or unsupported file (the app offers "Download again").
LGStemsModel *lg_stems_open(const char *lgdmPath, int verifyPayload);   // mmap
int lg_stems_info(const LGStemsModel *m, LGStemsModelInfo *info);      // 1, or 0 for NULL arguments
void lg_stems_close(LGStemsModel *m);                                   // after every job on it is destroyed

// A job over frames44k frames (≥ 1) of the source. mean and std are those of the mono mix
// (L + R) / 2 over the whole stretch, std unbiased (n − 1), as demucs' separate.py: the job feeds
// the model (x − mean) / std and returns stems × std + mean. std ≤ 0 or not finite counts as 1.
// o may be NULL (defaults). NULL on bad arguments or when memory runs out. The worker threads start here
// and take the creating thread's QoS on Apple platforms (create the job on a userInitiated thread in the
// foreground, a utility one in the background; save and restore to change it, or the thread count).
LGStemsJob *lg_stems_job_create(LGStemsModel *m, int64_t frames44k, float mean, float std, const LGStemsOptions *o);
int lg_stems_job_segments(const LGStemsJob *j);
// First input frame of segment `index`: index × stride, or earlier for the last segment when it is
// shorter than segmentFrames (demucs pads it around its centre); negative only when the whole
// stretch is shorter than one segment.
int64_t lg_stems_job_segment_start(const LGStemsJob *j, int index);
// Input: interleaved stereo [start, start + segmentFrames) (zeros past the end). Output: frames that became
// final, stems in model order (drums, bass, other, vocals), each interleaved stereo; returns their count.
// Frames outside [0, frames44k) must be zeros. Segments run in order (index = the number already
// run, LG_STEMS_ERROR_ORDER otherwise). `out` holds 4 blocks of `capacity` stereo frames: stem s
// starts at out + s × capacity × 2. capacity ≥ segmentFrames always suffices (LG_STEMS_ERROR_CAPACITY
// otherwise, and nothing changes). *firstFrame receives the source frame of the first returned
// frame. Frames are final once no later segment overlaps them; the last segment returns the rest.
int64_t lg_stems_job_run(LGStemsJob *j, int index, const float *input, float *out, int64_t capacity, int64_t *firstFrame);
// Frames that are final but not yet returned (0 after the last segment ran; never needed by a
// caller that runs every segment, kept for symmetry and for jobs restored mid-way).
int64_t lg_stems_job_flush(LGStemsJob *j, float *out, int64_t capacity, int64_t *firstFrame);
// Checkpoint after a segment (≈ 3 MB: the overlap tail, its weights and the position), written to
// path + ".partial", synced and renamed over path. 1 on success.
int lg_stems_job_save(const LGStemsJob *j, const char *path);
// A job continued from a checkpoint of the same model (its sha256 is checked). o may differ from the saved
// options (another thread count gives the same output); the saved overlap is kept whatever o says. NULL
// when the file is missing, damaged or from another model.
LGStemsJob *lg_stems_job_restore(LGStemsModel *m, const char *path, const LGStemsOptions *o);
// peakBytes: the job's peak working memory (arena, weight scratch, overlap tail, buffers), not the
// mapped weights. lastSegmentSeconds: wall time of the last lg_stems_job_run.
typedef struct { int64_t peakBytes; double lastSegmentSeconds; } LGStemsStats;
int lg_stems_job_stats(const LGStemsJob *j, LGStemsStats *s);
void lg_stems_job_destroy(LGStemsJob *j);

// Utilities shared with tests: resampler and CAF.
// Polyphase Kaiser windowed-sinc resampler (≥ 100 dB stopband, passband ±0.05 dB to 20 kHz for
// 44.1 ↔ 48 kHz). Delay compensated: output frame n is the signal at input time n × inRate / outRate.
// process returns the frames written (≤ capacity; LG_STEMS_ERROR_CAPACITY when they do not fit,
// and nothing is consumed). process(r, NULL, 0, out, capacity) ends the stream: it writes the rest,
// so that a stream of F input frames gives exactly ceil(F × outRate / inRate) output frames.
// Rates 8000…192000, channels 1…2, interleaved.
typedef struct LGResampler LGResampler;
LGResampler *lg_resampler_create(int32_t inRate, int32_t outRate, int32_t channels);
int lg_resampler_process(LGResampler *r, const float *in, int32_t frames, float *out, int32_t capacity);
void lg_resampler_destroy(LGResampler *r);
// Checkpoints (beside lg_stems_job_save): the resampler's position and the input history it still needs, as
// bytes (≈ 1.5 KB for 44.1 → 48 kHz stereo). save returns the bytes written, or with state NULL the bytes
// needed; a restored resampler continues bit-identically.
int32_t lg_resampler_save(const LGResampler *r, void *state, int32_t capacity);
LGResampler *lg_resampler_restore(const void *state, int32_t bytes);
// Int16 LPCM CAF (little-endian, interleaved), the format build 60's take reader streams. TPDF dither
// that depends only on the frame index and channel, so a resumed file is byte-identical to one written
// in one go. Every append patches the data size and syncs the file, so a killed separation leaves a
// valid file. close writes the SHA-256 of the whole file (64 hex digits and a NUL) and returns 1.
typedef struct LGCAFWriter LGCAFWriter;
LGCAFWriter *lg_caf_create(const char *path, int32_t rate, int32_t channels);   // Int16 + TPDF
// Reopens a file lg_caf_create wrote, cut back to `frames` (the count a checkpoint recorded), to
// append after it. NULL when the file is not such a CAF, has a different format or holds fewer frames.
LGCAFWriter *lg_caf_resume(const char *path, int32_t rate, int32_t channels, int64_t frames);
int lg_caf_append(LGCAFWriter *w, const float *interleaved, int32_t frames);
int lg_caf_close(LGCAFWriter *w, char sha256Hex[65]);
#ifdef __cplusplus
}
#endif
#endif
