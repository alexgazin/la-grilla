// 61 · Stems engine, stems_memory_test (BUILD61_ARCHITECT §B2; group S): peak bytes follow the analytic formula within 10 %; zero allocations after segment 1.
// Placeholder until the port lands: the step-0 C API refuses every model file, so nothing can separate yet.
#include "GrillaStems.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nullptr);
    std::printf("stems_memory: placeholder (group S)\n");
}
