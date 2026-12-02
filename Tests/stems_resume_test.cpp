// 61 · Stems engine, stems_resume_test (BUILD61_ARCHITECT §B2; group S): a job killed after segment k and restored from its checkpoint writes byte-identical output.
// Placeholder until the port lands: the step-0 C API refuses every model file, so nothing can separate yet.
#include "GrillaStems.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nullptr);
    std::printf("stems_resume: placeholder (group S)\n");
}
