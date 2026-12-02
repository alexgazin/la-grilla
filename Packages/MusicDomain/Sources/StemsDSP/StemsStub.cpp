// 61 · Step 0 stubs of GrillaStems.h (group S replaces this file with the HTDemucs v4 port: Tensor.hpp,
// Gemm*.cpp, STFT.cpp, HTDemucs.cpp, LGDM.cpp, Resample.cpp, CAF.cpp). Every entry point refuses, so the app
// sees "no model" and never starts a job; nothing here allocates.
#include "GrillaStems.h"
#include <cstring>

extern "C" {

LGStemsModel *lg_stems_open(const char *, int) { return nullptr; }
int lg_stems_info(const LGStemsModel *, LGStemsModelInfo *info) { if (info) std::memset(info, 0, sizeof(*info)); return 0; }
void lg_stems_close(LGStemsModel *) {}

LGStemsJob *lg_stems_job_create(LGStemsModel *, int64_t, float, float, const LGStemsOptions *) { return nullptr; }
int lg_stems_job_segments(const LGStemsJob *) { return 0; }
int64_t lg_stems_job_segment_start(const LGStemsJob *, int) { return -1; }
int64_t lg_stems_job_run(LGStemsJob *, int, const float *, float *, int64_t, int64_t *firstFrame) { if (firstFrame) *firstFrame = 0; return 0; }
int64_t lg_stems_job_flush(LGStemsJob *, float *, int64_t, int64_t *firstFrame) { if (firstFrame) *firstFrame = 0; return 0; }
int lg_stems_job_save(const LGStemsJob *, const char *) { return 0; }
LGStemsJob *lg_stems_job_restore(LGStemsModel *, const char *, const LGStemsOptions *) { return nullptr; }
int lg_stems_job_stats(const LGStemsJob *, LGStemsStats *s) { if (s) std::memset(s, 0, sizeof(*s)); return 0; }
void lg_stems_job_destroy(LGStemsJob *) {}

LGResampler *lg_resampler_create(int32_t, int32_t, int32_t) { return nullptr; }
int lg_resampler_process(LGResampler *, const float *, int32_t, float *, int32_t) { return 0; }
void lg_resampler_destroy(LGResampler *) {}

LGCAFWriter *lg_caf_create(const char *, int32_t, int32_t) { return nullptr; }
int lg_caf_append(LGCAFWriter *, const float *, int32_t) { return 0; }
int lg_caf_close(LGCAFWriter *, char sha256Hex[65]) { if (sha256Hex) sha256Hex[0] = 0; return 0; }

}
