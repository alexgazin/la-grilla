// 61 · Stems engine, stems_lgdm_test (BUILD61_ARCHITECT §B2; group S): good, truncated, misaligned, wrong-hash and unknown-version .lgdm headers are refused safely and the mmap closes.
// Placeholder until the port lands: the step-0 C API refuses every model file, so nothing can separate yet.
#include "GrillaStems.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nullptr);
    std::printf("stems_lgdm: placeholder (group S)\n");
}
