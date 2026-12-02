// 61 · Stems engine, stems_tiny_test (BUILD61_ARCHITECT §B2; group S): the tiny HTDemucs end to end on 20 s, every segment and the overlap-add within 1e-4 of apply_model.
// Placeholder until the port lands: the step-0 C API refuses every model file, so nothing can separate yet.
#include "GrillaStems.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nullptr);
    std::printf("stems_tiny: placeholder (group S)\n");
}
