#ifndef GRILLA_STEMS_H
#define GRILLA_STEMS_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 61 · Stems: HTDemucs v4 (4 stems) in our own C++ (BUILD61_ARCHITECT §A1.3–§A1.6; group S owns the StemsDSP
// target and this header). Worker threads only: these functions allocate (the job's arena, the mmap of the
// weights) and may take seconds; never call them from the audio thread. No CoreML: Accelerate BLAS on Apple,
// a portable blocked GEMM on Linux, the same code everywhere else.
//
// The weights are our `.lgdm` container (a 4 KiB header with the model's JSON config and payload sha256, a
// tensor table, an f16 payload), memory-mapped read-only and widened layer by layer. A job separates one
// stereo 44.1 kHz source in segments of `segmentFrames` with 25 % overlap and shifts = 0 (deterministic on
// one machine); each finished frame is handed back once, in model order (drums, bass, other, vocals).
//
// Step 0: lg_stems_open refuses every file (no model is ported yet), so no job can be created; the
// resampler and the CAF writer refuse too. Group S replaces the stubs (StemsStub.cpp) with the port.
typedef struct LGStemsModel LGStemsModel;
typedef struct LGStemsJob LGStemsJob;
typedef struct { char architecture[32]; int32_t rate, sources, segmentFrames; int64_t parameters; char sha256[65]; } LGStemsModelInfo;
// threads 2, attentionRows 256, overlap 0.25, memoryLimitBytes 0 (= none) are the defaults.
typedef struct { int32_t threads, attentionRows; float overlap; int64_t memoryLimitBytes; } LGStemsOptions;
// mmap; verifyPayload 1 checks the payload's sha256 (at install, not on every open). NULL when refused.
LGStemsModel *lg_stems_open(const char *lgdmPath, int verifyPayload);
int lg_stems_info(const LGStemsModel *m, LGStemsModelInfo *info);
void lg_stems_close(LGStemsModel *m);
// frames44k: the source's length at 44.1 kHz; mean and std: of its mono mix over the whole source
// (the model's input normalisation, undone at the end).
LGStemsJob *lg_stems_job_create(LGStemsModel *m, int64_t frames44k, float mean, float std, const LGStemsOptions *o);
int lg_stems_job_segments(const LGStemsJob *j);
int64_t lg_stems_job_segment_start(const LGStemsJob *j, int index);
// Input: interleaved stereo [start, start + segmentFrames) (zeros past the end). Output: frames that became
// final, stems in model order (drums, bass, other, vocals), each interleaved stereo; returns their count.
int64_t lg_stems_job_run(LGStemsJob *j, int index, const float *input, float *out, int64_t capacity, int64_t *firstFrame);
int64_t lg_stems_job_flush(LGStemsJob *j, float *out, int64_t capacity, int64_t *firstFrame);
// A checkpoint after any segment (about 3 MB); restore continues exactly where it stopped.
int lg_stems_job_save(const LGStemsJob *j, const char *path);
LGStemsJob *lg_stems_job_restore(LGStemsModel *m, const char *path, const LGStemsOptions *o);
typedef struct { int64_t peakBytes; double lastSegmentSeconds; } LGStemsStats;
int lg_stems_job_stats(const LGStemsJob *j, LGStemsStats *s);
void lg_stems_job_destroy(LGStemsJob *j);

// Utilities shared with tests: a polyphase Kaiser windowed-sinc resampler (48 → 44.1 kHz in, 44.1 → 48 kHz
// out) and an Int16 interleaved CAF writer with TPDF dither (append, fsync per segment) that returns the
// file's sha256 on close.
typedef struct LGResampler LGResampler;
LGResampler *lg_resampler_create(int32_t inRate, int32_t outRate, int32_t channels);
int lg_resampler_process(LGResampler *r, const float *in, int32_t frames, float *out, int32_t capacity);
void lg_resampler_destroy(LGResampler *r);
typedef struct LGCAFWriter LGCAFWriter;
LGCAFWriter *lg_caf_create(const char *path, int32_t rate, int32_t channels);   // Int16 + TPDF
int lg_caf_append(LGCAFWriter *w, const float *interleaved, int32_t frames);
int lg_caf_close(LGCAFWriter *w, char sha256Hex[65]);
#ifdef __cplusplus
}
#endif
#endif
