// 61 · Stems engine, stems_stft_test (BUILD61_ARCHITECT §B2; group S): iSTFT(STFT(x)) within 1e-6; equal to the PyTorch _spec/_ispec goldens within 1e-5.
// Placeholder until the port lands: the step-0 C API refuses every model file, so nothing can separate yet.
#include "GrillaStems.h"
#include <cassert>
#include <cstdio>
int main() {
    assert(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nullptr);
    std::printf("stems_stft: placeholder (group S)\n");
}
