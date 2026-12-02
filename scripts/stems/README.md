# Stems engine tooling (build 61, group S)

Everything here runs **outside the repository tree's app**: the reference environment, the downloads and the big
outputs live in `~/.cache/la-grilla/stems/` (`GRILLA_STEMS_CACHE`). Only the small fixtures in
`Tests/Fixtures/stems/` (3.7 MB) are committed. Python scripts run with `python -I` from the virtualenv.

| File | What it does |
|---|---|
| `fetch.py` | Downloads the pinned htdemucs checkpoint (standard library only), checks its sha256 |
| `lgdm.py` | The `.lgdm` writer and reader (layout: `Packages/MusicDomain/Sources/StemsDSP/LGDM.hpp`) |
| `export_htdemucs.py` | Checkpoint → `htdemucs-4s.lgdm` (f16 weights unchanged, config JSON in the header) |
| `reference.py` | Loads the checkpoint into demucs, the deterministic test signals (bit-identical in `Tests/stems_test_support.hpp`), `separate()` = separate.py with shifts 0 |
| `make_goldens.py` | Writes `Tests/Fixtures/stems/` (tiny model, real-weight subset, layer/STFT/separation goldens) |
| `parity.py` | PyTorch separations of the synthetic clips for the parity gate |
| `build_lab.sh` | Builds `Tools/StemsLab` (synthetic mixes, separation, benchmark) |
| `parity.sh` | The whole Linux gate: fetch, export, mix, reference, `Tests/stems_parity_test.cpp`, benchmark |
| `requirements.txt` | The reference's Python packages (after CPU torch) |

## Downloads (2 December 2026)

| What | Source | Version | sha256 |
|---|---|---|---|
| htdemucs checkpoint (`955717e8`, demucs' `htdemucs`) | https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/955717e8-8726e21a.th | demucs 4.0.1 release, 84,141,911 bytes | `8726e21a993978c7ba086d3872e7608d7d5bfca646ca4aca459ffda844faa8b4` |
| demucs | PyPI `demucs==4.0.1` (sdist used for the licence text) | 4.0.1 | sdist `e45a5a788bae79767c37bbf6e69aae03862ddcca05550fb79b926346a177d713` |
| torch (CPU) | https://download.pytorch.org/whl/cpu | 2.6.0+cpu, cp313 linux x86_64 | `e70ee2e37ad27a90201d101a41c2e10df7cf15a9ebd17c084f54cf2518c57bdf` |
| torchaudio (CPU) | https://download.pytorch.org/whl/cpu | 2.6.0+cpu, cp313 linux x86_64 | `6fae44f4d5b401a048f997d2fedf43566634b45e44950224b2b99ea1db18c68a` |
| Python packages | PyPI | `requirements.txt` (numpy 2.5.5, einops 0.8.2, julius 0.2.8, openunmix 1.3.0, dora-search 0.1.13, …) | pip's own checks |

The environment: `python3 -m venv ~/.cache/la-grilla/stems/venv` (Python 3.13.18), then the two `pip install` lines
at the top of `requirements.txt`. Nothing is installed system-wide.

Two notes on the reference:
- demucs 4.0.1's `load_model` calls `torch.load` with the default `weights_only`, which torch 2.6 turned on, so it
  fails on the pickled package. `reference.load_htdemucs` checks the sha256 first, then loads with
  `weights_only=False` and hands the dict to demucs' own `load_model`.
- torch on this machine is fastest single-threaded (`OMP_NUM_THREADS=1`, ≈ 20 s per segment); `parity.py` runs clips
  in separate processes instead.

## The model file

`export_htdemucs.py` writes the checkpoint's f16 weights byte for byte (533 tensors, 41,984,456 parameters):

| | |
|---|---|
| File | `htdemucs-4s.lgdm` (the `stems-model` pack's file; `StemsModel.file`) |
| Size | 84,046,464 bytes (80.2 MiB) |
| File sha256 (what `ModelPacks.install` checks) | `6d559157107769372dbe73c4626d0d3fe7eb32e29347cc15b16642044e30d156` |
| Payload sha256 (`LGStemsModelInfo.sha256`, the model's name) | `c768b47578b61c61c67009fb49e1b55f0337abb6ae72ee31bc73ac69b24a2850` |

The export is deterministic: the same checkpoint gives the same bytes (`parity.sh` refuses any other sha256). It is
one file: f16 weights barely compress (zlib level 6 saves 7.3 %), and 84 MB needs no splitting.

## Fixtures (`make_goldens.py`, `OMP_NUM_THREADS=1`)

`htdemucs-tiny.lgdm` (340 K seeded parameters, the real flags with channels 8 and two transformer layers),
`tiny-golden.lgdm`, `htdemucs-subset.lgdm` (real weights of the first and last levels and the transformer input
norms), `layers-golden.lgdm`, `stft-golden.lgdm`. A full transformer layer is 6.3 MB of f16, more than the 5 MB
fixture budget, so `stems_layers_test` takes layers 0 and 1 from the cached full model and only their goldens are
committed.

## Gate results on Linux (A1.6, 2 December 2026)

Measured on a 4-vCPU Xeon (Sapphire Rapids class, 2.3 GHz, AVX-512) shared with other builds (load average 25–30),
so CPU time is the meaningful speed number; wall times were 3× the CPU time.

| Check | Threshold | Result |
|---|---|---|
| STFT/iSTFT round trip (interior, no Nyquist content) | ≤ 1e-6 | passes; `_spec` / `_ispec` vs PyTorch 1.5e-7 / 1.9e-7 relative |
| Real-weight layers (enc0+emb, tenc0, dec3, tdec3, token stage, transformer layers 0 and 1) | ≤ 1e-5 relative | ≤ 1.2e-6 (SNR 121–144 dB); 1 and 3 threads bit-identical |
| Tiny model, 20 s, 4 segments + a 3 s clip, vs apply_model(shifts 0, overlap 0.25) | ≤ 1e-4 absolute | 1.7e-6 |
| Full model, one segment forward vs PyTorch | — | 124 dB SNR, max error 4.9e-7 |
| Full model, 10 synthetic songs × 30 s, C++ vs PyTorch | SNR ≥ 50 dB | worst 83.7 dB (median 118.7 dB) |
| Per-stem SDR vs the true stems, C++ vs PyTorch | within 0.1 dB | 0.0000 dB everywhere; mean SDR drums 12.09, bass 8.09, other 1.80, vocals 4.05 dB in both |
| Σ stems vs mix (residual) | architect: ≤ −30 dB | −26.3 … −28.3 dB, identical in PyTorch: a property of the model on these synthetic songs, not of the port |
| Peak memory (job stats: arena block + job buffers) | A13 ≤ 350 MB | 1 thread 179 MB, 2 threads 195 MB, 4 threads 230 MB |
| CPU per 7.8 s segment, -O3 -march=native | — | 6.4 s (4.5 s of it in 336.5 GFLOP of matrix products, 75 GFLOP/s) ≈ 66 s per minute of audio on one core; 2 and 4 threads use the same total CPU (6.7 / 6.2 s) |
| The same, portable -O2 (SSE2, no FMA: what test_audio.sh builds) | — | 20.6 s per segment |
