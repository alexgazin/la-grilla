# StemsDSP (build 61, group S)

HTDemucs v4 (4 stems) in our own C++17, behind `include/GrillaStems.h` (BUILD61_ARCHITECT §A1.3–§A1.6).

- **What it is.** The forward pass of demucs 4.0.1's `htdemucs` in eval mode, written from the reference Python
  implementation (`LICENSES/demucs-MIT.txt`): `HTDemucs.cpp` (encoders with DConv, the cross-domain transformer,
  decoders), `STFT.cpp` (demucs' `_spec`/`_ispec`), `Model.cpp` (config checks, weight binding by PyTorch name),
  `LGDM.cpp` (the `.lgdm` container, mmap), `Job.cpp` (the C API: apply_model's segments and overlap-add, the
  separate.py normalisation, checkpoints), `Tensor.cpp` (f16, SHA-256, the worker pool, the planning arena),
  `Memory.cpp` (the working-set estimate), `Resample.cpp`, `CAF.cpp`.
- **Matrix products.** `GemmAccelerate.cpp` (`cblas_sgemm`, single-threaded inside) on Apple platforms,
  `GemmPortable.cpp` (packed panels, a register-blocked kernel in GCC/Clang vector types: SSE, AVX or NEON)
  everywhere else and in tests. No CoreML, no Metal, no Eigen, no OpenMP; demucs.cpp was not used.
- **Determinism.** Every layer is split over fixed tiles; results do not depend on the thread count, and a job
  restored from a checkpoint continues bit-identically. Workers run with flush-to-zero (subnormals only appear far
  below audibility and cost ~100 cycles each on x86).
- **Memory.** Segment 1 records every buffer; the arena then packs those lifetimes into one block, so no segment
  after the first allocates. Peak working set of the full model: ≈ 156 MB live / 168 MB planned at 2 threads, plus
  28 MB of job buffers (`stems_memory_test` prints the table). The 84 MB of weights are a read-only mapping.
- **Weights.** `htdemucs-4s.lgdm` (84,046,464 bytes) is the `stems-model` pack (`kind: "model"`), never committed.
  `scripts/stems/README.md` has the export, the pinned downloads and their sha256; tests use the small fixtures in
  `Tests/Fixtures/stems/`.
