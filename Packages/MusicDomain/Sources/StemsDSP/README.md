# StemsDSP (build 61, group S)

HTDemucs v4 (4 stems) in our own C++17, behind `include/GrillaStems.h` (BUILD61_ARCHITECT §A1.3–§A1.6).

- Step 0 ships only the C API and `StemsStub.cpp`, whose functions refuse: the app sees "no model" and never
  starts a job.
- The port replaces the stub with `Tensor.hpp`, `Gemm.hpp` + `GemmAccelerate.cpp` (Apple, `cblas_sgemm`) +
  `GemmPortable.cpp` (Linux), `STFT.cpp`, `HTDemucs.cpp`, `LGDM.cpp`, `Resample.cpp` and `CAF.cpp`.
- No CoreML, no Eigen (MPL-2.0), no OpenMP. The structure follows demucs.cpp (MIT); its licence text and the
  demucs (MIT) licence come in `LICENSES/` with the first ported file, copied from the pinned upstream commits,
  and are listed in `Resources/Acknowledgements`.
- The weights (`htdemucs-4s.lgdm`, about 81 MB) are the `stems-model` pack (`kind: "model"` in `packs.json`,
  `StemsModel.defaultPack`). They are never committed; tests use the small fixtures in `Tests/Fixtures/stems/`.
