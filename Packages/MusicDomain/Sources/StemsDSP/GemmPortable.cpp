// 61 · Portable blocked GEMM (group S, architect A1.3): packed panels and a register-blocked micro-kernel
// written with GCC/Clang vector types, so it becomes SSE, AVX or NEON code as the target allows. Edge
// panels are zero-padded, so every element of C goes through the same kernel and the same order of k.
#include "Gemm.hpp"
#include <algorithm>
#include <cstring>

namespace lgstems {
namespace {

#if defined(__AVX__)
typedef float Vector __attribute__((vector_size(32)));
constexpr int kWidth = 8, kRows = 6, kVectors = 2;
#elif defined(__aarch64__)
typedef float Vector __attribute__((vector_size(16)));
constexpr int kWidth = 4, kRows = 8, kVectors = 3;
#else
typedef float Vector __attribute__((vector_size(16)));
constexpr int kWidth = 4, kRows = 6, kVectors = 2;
#endif
constexpr int kCols = kWidth * kVectors;
constexpr int kDepthBlock = 256;
constexpr int kRowBlock = kRows * 20;
constexpr int kColBlock = kCols * 64;

// tile[kRows × kCols] = Σ_k a[k][i] · b[k][j] over the packed panels.
inline void kernel(int depth, const float *__restrict a, const float *__restrict b, float *__restrict tile) {
    Vector sum[kRows][kVectors];
    for (int i = 0; i < kRows; i++)
        for (int v = 0; v < kVectors; v++) sum[i][v] = Vector{};
    for (int k = 0; k < depth; k++) {
        Vector row[kVectors];
        for (int v = 0; v < kVectors; v++) std::memcpy(&row[v], b + v * kWidth, sizeof(Vector));
        for (int i = 0; i < kRows; i++) {
            const float scale = a[i];
            for (int v = 0; v < kVectors; v++) sum[i][v] += scale * row[v];
        }
        a += kRows;
        b += kCols;
    }
    for (int i = 0; i < kRows; i++)
        for (int v = 0; v < kVectors; v++) std::memcpy(tile + i * kCols + v * kWidth, &sum[i][v], sizeof(Vector));
}

// Rows [row, row + rows) of op(A), depth [k0, k0 + depth): panels of kRows rows, k-major inside.
void packA(bool trans, const float *A, int lda, int row, int rows, int k0, int depth, float *out) {
    for (int panel = 0; panel < rows; panel += kRows) {
        float *target = out + size_t(panel) * size_t(depth);
        const int valid = std::min(kRows, rows - panel);
        for (int i = 0; i < kRows; i++) {
            if (i >= valid) {
                for (int k = 0; k < depth; k++) target[k * kRows + i] = 0.f;
                continue;
            }
            const int r = row + panel + i;
            if (trans) {
                for (int k = 0; k < depth; k++) target[k * kRows + i] = A[size_t(k0 + k) * size_t(lda) + size_t(r)];
            } else {
                const float *source = A + size_t(r) * size_t(lda) + size_t(k0);
                for (int k = 0; k < depth; k++) target[k * kRows + i] = source[k];
            }
        }
    }
}

// Columns [col, col + cols) of op(B), depth [k0, k0 + depth): panels of kCols columns, k-major inside.
void packB(bool trans, const float *B, int ldb, int k0, int depth, int col, int cols, float *out) {
    for (int panel = 0; panel < cols; panel += kCols) {
        float *target = out + size_t(panel) * size_t(depth);
        const int valid = std::min(kCols, cols - panel);
        if (!trans) {
            for (int k = 0; k < depth; k++) {
                const float *source = B + size_t(k0 + k) * size_t(ldb) + size_t(col + panel);
                float *line = target + size_t(k) * kCols;
                std::memcpy(line, source, size_t(valid) * sizeof(float));
                for (int j = valid; j < kCols; j++) line[j] = 0.f;
            }
        } else {
            for (int j = 0; j < kCols; j++) {
                if (j >= valid) {
                    for (int k = 0; k < depth; k++) target[k * kCols + j] = 0.f;
                    continue;
                }
                const float *source = B + size_t(col + panel + j) * size_t(ldb) + size_t(k0);
                for (int k = 0; k < depth; k++) target[k * kCols + j] = source[k];
            }
        }
    }
}

void store(const float *tile, float *C, int ldc, int rows, int cols, bool add) {
    for (int i = 0; i < rows; i++) {
        float *line = C + size_t(i) * size_t(ldc);
        const float *source = tile + i * kCols;
        if (add)
            for (int j = 0; j < cols; j++) line[j] += source[j];
        else
            for (int j = 0; j < cols; j++) line[j] = source[j];
    }
}

}  // namespace

size_t gemmScratchFloats() { return size_t(kRowBlock) * kDepthBlock + size_t(kDepthBlock) * kColBlock; }

void gemmPortable(bool transA, bool transB, int M, int N, int K, const float *A, int lda, const float *B, int ldb, float *C, int ldc,
                  bool accumulate, float *scratch) {
    if (M <= 0 || N <= 0) return;
    if (K <= 0) {
        if (!accumulate)
            for (int i = 0; i < M; i++) std::memset(C + size_t(i) * size_t(ldc), 0, size_t(N) * sizeof(float));
        return;
    }
    float *panelA = scratch;
    float *panelB = scratch + size_t(kRowBlock) * kDepthBlock;
    alignas(64) float tile[kRows * kCols];
    for (int n0 = 0; n0 < N; n0 += kColBlock) {
        const int cols = std::min(kColBlock, N - n0);
        for (int k0 = 0; k0 < K; k0 += kDepthBlock) {
            const int depth = std::min(kDepthBlock, K - k0);
            const bool add = accumulate || k0 > 0;
            packB(transB, B, ldb, k0, depth, n0, cols, panelB);
            for (int m0 = 0; m0 < M; m0 += kRowBlock) {
                const int rows = std::min(kRowBlock, M - m0);
                packA(transA, A, lda, m0, rows, k0, depth, panelA);
                for (int j = 0; j < cols; j += kCols) {
                    for (int i = 0; i < rows; i += kRows) {
                        kernel(depth, panelA + size_t(i) * size_t(depth), panelB + size_t(j) * size_t(depth), tile);
                        store(tile, C + size_t(m0 + i) * size_t(ldc) + size_t(n0 + j), ldc, std::min(kRows, rows - i),
                              std::min(kCols, cols - j), add);
                    }
                }
            }
        }
    }
}

}  // namespace lgstems
