// 61 · Stems GEMM (group S, architect B2 `stems_gemm_test`): the portable blocked GEMM against a naive
// double-precision loop on random shapes, every transpose combination, with and without accumulation,
// ≤ 1e-5 relative (max error over max |C|). On Apple platforms it also checks Accelerate against the
// portable kernel ≤ 1e-5 relative. Prints the portable kernel's speed on a transformer-sized product.
#include "Gemm.hpp"
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

static int failures = 0;
#define CHECK(cond, ...)                                                 \
    do {                                                                 \
        if (!(cond)) {                                                   \
            std::printf("FAIL %s:%d: %s — ", __FILE__, __LINE__, #cond); \
            std::printf(__VA_ARGS__);                                    \
            std::printf("\n");                                           \
            ++failures;                                                  \
        }                                                                \
    } while (0)

static uint64_t state = 0x9E3779B97F4A7C15ull;
static float random01() {
    state ^= state << 13; state ^= state >> 7; state ^= state << 17;
    return float((state >> 40) & 0xFFFFFF) / 16777216.f;
}

static double check(bool ta, bool tb, int M, int N, int K, bool accumulate) {
    const int lda = (ta ? M : K) + 3, ldb = (tb ? K : N) + 5, ldc = N + 2;
    std::vector<float> A(size_t((ta ? K : M)) * lda), B(size_t((tb ? N : K)) * ldb), C(size_t(M) * ldc), C0;
    for (auto &x : A) x = random01() * 2 - 1;
    for (auto &x : B) x = random01() * 2 - 1;
    for (auto &x : C) x = random01() * 2 - 1;
    C0 = C;
    std::vector<float> scratch(lgstems::gemmScratchFloats());
    lgstems::gemmPortable(ta, tb, M, N, K, A.data(), lda, B.data(), ldb, C.data(), ldc, accumulate, scratch.data());
    double worst = 0, largest = 1e-30;
    for (int i = 0; i < M; i++)
        for (int j = 0; j < N; j++) {
            double sum = accumulate ? C0[size_t(i) * ldc + j] : 0.0;
            for (int k = 0; k < K; k++) {
                const double a = ta ? A[size_t(k) * lda + i] : A[size_t(i) * lda + k];
                const double b = tb ? B[size_t(j) * ldb + k] : B[size_t(k) * ldb + j];
                sum += a * b;
            }
            worst = std::fmax(worst, std::fabs(sum - C[size_t(i) * ldc + j]));
            largest = std::fmax(largest, std::fabs(sum));
        }
    // The padding columns of C are untouched.
    for (int i = 0; i < M; i++)
        for (int j = N; j < ldc; j++) CHECK(C[size_t(i) * ldc + j] == C0[size_t(i) * ldc + j], "padding written at %d,%d", i, j);
#if defined(__APPLE__)
    std::vector<float> D = C0;
    lgstems::gemmAccelerate(ta, tb, M, N, K, A.data(), lda, B.data(), ldb, D.data(), ldc, accumulate);
    double apple = 0;
    for (int i = 0; i < M; i++)
        for (int j = 0; j < N; j++) apple = std::fmax(apple, std::fabs(double(D[size_t(i) * ldc + j]) - C[size_t(i) * ldc + j]));
    CHECK(apple / largest <= 1e-5, "Accelerate vs portable %g (%dx%dx%d)", apple / largest, M, N, K);
#endif
    return worst / largest;
}

int main() {
    const int shapes[][3] = {{1, 1, 1}, {5, 7, 3}, {6, 8, 256}, {7, 9, 257}, {13, 33, 600}, {48, 336, 32}, {96, 1000, 48},
                             {130, 70, 513}, {64, 64, 1}, {200, 17, 1000}, {3, 2100, 40}, {768, 40, 300}};
    double worst = 0;
    for (const auto &shape : shapes)
        for (int t = 0; t < 4; t++)
            for (int accumulate = 0; accumulate < 2; accumulate++) {
                const double error = check(t & 1, t & 2, shape[0], shape[1], shape[2], accumulate);
                CHECK(error <= 1e-5, "relative error %g for %dx%dx%d ta=%d tb=%d acc=%d", error, shape[0], shape[1], shape[2], t & 1,
                      (t >> 1) & 1, accumulate);
                worst = std::fmax(worst, error);
            }
    // K = 0 clears (or keeps) C.
    {
        std::vector<float> C(12, 5.f), scratch(lgstems::gemmScratchFloats());
        lgstems::gemmPortable(false, false, 3, 4, 0, nullptr, 1, nullptr, 4, C.data(), 4, false, scratch.data());
        CHECK(C[0] == 0 && C[11] == 0, "K = 0 must clear C");
    }
    // Speed on a transformer-sized product (N tokens × 512 · 512 × 2048).
    {
        const int M = 2048, N = 512, K = 512;
        std::vector<float> A(size_t(M) * K), B(size_t(K) * N), C(size_t(M) * N), scratch(lgstems::gemmScratchFloats());
        for (auto &x : A) x = random01();
        for (auto &x : B) x = random01();
        const auto start = std::chrono::steady_clock::now();
        const int reps = 4;
        for (int r = 0; r < reps; r++)
            lgstems::gemmPortable(false, true, M, N, K, A.data(), K, B.data(), K, C.data(), N, false, scratch.data());
        const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
        std::printf("stems_gemm: portable %.1f GFLOP/s single-thread (2048x512x512, B transposed)\n", 2.0 * M * N * K * reps / seconds / 1e9);
    }
    std::printf("stems_gemm: worst relative error %.3g\n", worst);
    if (failures) { std::printf("stems_gemm_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_gemm_test: OK\n");
    return 0;
}
