// 61 · Stems engine, stems_resample_test (BUILD61_ARCHITECT §B2; group S): 44.1 <-> 48 kHz passband within 0.05 dB to 20 kHz, stopband at least 100 dB, delay compensated.
// Placeholder until the port lands: the step-0 C API refuses every model file, so nothing can separate yet.
#include "GrillaStems.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nullptr);
    std::printf("stems_resample: placeholder (group S)\n");
}
