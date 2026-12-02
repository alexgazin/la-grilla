// 61 · Stems engine, stems_layers_test (BUILD61_ARCHITECT §B2; group S): the real-weight layer subset (htdemucs-subset.lgdm) matches the PyTorch layer outputs within 1e-5 relative.
// Placeholder until the port lands: the step-0 C API refuses every model file, so nothing can separate yet.
#include "GrillaStems.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nullptr);
    std::printf("stems_layers: placeholder (group S)\n");
}
