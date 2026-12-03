# Vendored speech code (build 60, group G)

| Code | Licence | Pinned |
|---|---|---|
| whisper.cpp (`whisper.cpp/include/whisper.h`, `whisper.cpp/src/whisper.cpp`, `whisper.cpp/src/whisper-arch.h`, `whisper.cpp/examples/grammar-parser.*`) | MIT, `whisper.cpp/LICENSE` | tag `v1.9.4`, commit `927cfce34f31707e17f2bff35c349632fb9e2c3a` (2026-09-10) |
| ggml (`ggml/include`, `ggml/src`: core, CPU backend, `ggml-cpu/arch/{arm,x86}`, `llamafile`, `amx`) | MIT, `ggml/LICENSE` | the copy inside whisper.cpp `v1.9.4` (ggml 0.23.0) |

Source: `https://github.com/ggml-org/whisper.cpp`, tag `v1.9.4`. Only the files listed above are copied, unchanged.
No local patches.

Rules (architect A11.2, BUILD60 §3):
- CPU only. `WHISPER_USE_COREML` (CMake `WHISPER_COREML`) is never defined and no `.mlmodelc` is built;
  `scripts/release/audit_release.py` checks it. No Metal backend in 60.
- Accelerate (a math library, not Apple AI) is used by ggml's CPU backend on Apple platforms (`GGML_USE_ACCELERATE`).
- ggml compiles one architecture folder per target: SwiftPM excludes `ggml/src/ggml-cpu/arch` and
  `../GgmlArchQuants.c` / `../GgmlArchRepack.cpp` include the file for arm64 or x86_64.
- `scripts/test_speech.sh` builds this code with its own flags (not under `-Werror`).
- The weights (OpenAI Whisper, MIT) are model packs from our server (`kind: model`); no model file is ever in the
  repository or the IPA (`audit_release.py` refuses `ggml-*.bin`).
