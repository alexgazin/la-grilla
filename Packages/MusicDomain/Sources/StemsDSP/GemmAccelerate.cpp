// 61 · Accelerate GEMM for the stems engine on Apple platforms (group S, architect A1.3). cblas_sgemm runs
// on the AMX units where the chip has them. BLAS is told to stay single-threaded: our two workers split
// the work over fixed tiles, which keeps results independent of scheduling. Elsewhere this file is empty.
#include "Gemm.hpp"
#if defined(__APPLE__)
#ifndef ACCELERATE_NEW_LAPACK
#define ACCELERATE_NEW_LAPACK 1
#endif
#include <Accelerate/Accelerate.h>
#include <mutex>

namespace lgstems {

void gemmAccelerate(bool transA, bool transB, int M, int N, int K, const float *A, int lda, const float *B, int ldb, float *C, int ldc,
                    bool accumulate) {
    static std::once_flag single;
    std::call_once(single, [] {
#if __has_include(<vecLib/thread_api.h>)
        (void)BLASSetThreading(BLAS_THREADING_SINGLE_THREADED);
#endif
    });
    if (M <= 0 || N <= 0) return;
    cblas_sgemm(CblasRowMajor, transA ? CblasTrans : CblasNoTrans, transB ? CblasTrans : CblasNoTrans, M, N, K, 1.0f, A, lda, B, ldb,
                accumulate ? 1.0f : 0.0f, C, ldc);
}

}  // namespace lgstems
#endif
