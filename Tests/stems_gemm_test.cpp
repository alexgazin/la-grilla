// 61 · Stems engine, stems_gemm_test (BUILD61_ARCHITECT §B2; group S): the portable GEMM against a naive loop (and Accelerate on macOS CI) within 1e-5 relative.
// Placeholder until the port lands: the step-0 C API refuses every model file, so nothing can separate yet.
#include "GrillaStems.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nullptr);
    std::printf("stems_gemm: placeholder (group S)\n");
}
