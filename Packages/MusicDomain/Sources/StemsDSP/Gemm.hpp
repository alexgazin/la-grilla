#ifndef GRILLA_STEMS_GEMM_HPP
#define GRILLA_STEMS_GEMM_HPP
// 61 · Matrix products for the stems engine (group S, architect A1.3). Row-major:
//   C[M×N] (leading dimension ldc) = op(A)[M×K] · op(B)[K×N] (+ C when accumulate),
// where op(X) is X or its transpose and lda/ldb are the leading dimensions of the stored A and B.
// Single-threaded: callers split work over fixed tiles, so a result never depends on the thread count.
// Each element is summed over k in the same order wherever it sits in a tile.
#include <cstddef>

namespace lgstems {

// Floats of scratch the portable GEMM needs per calling thread (packed panels).
size_t gemmScratchFloats();

void gemmPortable(bool transA, bool transB, int M, int N, int K, const float *A, int lda, const float *B, int ldb, float *C, int ldc,
                  bool accumulate, float *scratch);
#if defined(__APPLE__)
// Accelerate's cblas_sgemm, single-threaded inside (our workers own the parallelism).
void gemmAccelerate(bool transA, bool transB, int M, int N, int K, const float *A, int lda, const float *B, int ldb, float *C, int ldc,
                    bool accumulate);
#endif

// The engine's choice: Accelerate on Apple platforms unless the portable path was asked for (tests,
// GRILLA_STEMS_PORTABLE_GEMM=1 at job creation), the portable GEMM elsewhere.
struct Gemm {
    bool accelerate = false;
    void operator()(bool transA, bool transB, int M, int N, int K, const float *A, int lda, const float *B, int ldb, float *C, int ldc,
                    bool accumulate, float *scratch) const {
#if defined(__APPLE__)
        if (accelerate) { gemmAccelerate(transA, transB, M, N, K, A, lda, B, ldb, C, ldc, accumulate); return; }
#endif
        gemmPortable(transA, transB, M, N, K, A, lda, B, ldb, C, ldc, accumulate, scratch);
    }
};

}  // namespace lgstems
#endif
