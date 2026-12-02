# Signalsmith Stretch (vendored)

Signalsmith Stretch, the pitch and time-stretching library by Geraint Luff / Signalsmith Audio, used in
build 60 for note start and end edits and for stretching unvoiced and polyphonic material
(`docs/plan/BUILD60_ARCHITECT.md` §A2.1). Group T owns this folder.

| Library | Source | Pinned commit | Licence |
|---|---|---|---|
| Signalsmith Stretch | <https://github.com/Signalsmith-Audio/signalsmith-stretch> | `88061fd4eda56a2353c5d65c74aa3f4ccf76f9da` (22 October 2026, "Bump Linear version") | MIT, `LICENSE.txt` (copyright 2022 Geraint Luff / Signalsmith Audio Ltd.) |
| signalsmith-linear 0.6.6 | <https://github.com/Signalsmith-Audio/linear> | `7bb1c8f36794d6980080ce817c91f8da8fe56a66` (tag `0.6.6`, the version Stretch's CMake file pins) | MIT, `signalsmith-linear/LICENSE.txt` (copyright 2025 Signalsmith Audio) |

The architect's plan named `signalsmith-dsp` as the dependency: Stretch releases before 2025 used it,
but the pinned Stretch includes `signalsmith-linear/stft.h` instead, so that is what is vendored.

- Copied unchanged: `signalsmith-stretch.h` and, from signalsmith-linear, `linear.h`, `fft.h`,
  `stft.h` and `approx.h`. The optional platform back ends (`platform/`: Accelerate, IPP, CMSIS-DSP,
  pffft, xsimd) are left out: none of `SIGNALSMITH_USE_*` is defined, so the portable code runs and
  renders are the same on every platform.
- `signalsmith-stretch.cpp` is ours: it instantiates `SignalsmithStretch<float>` once so the library is
  compiled and warning-checked with `AudioDSP`.
- The notices ship in the app: `Resources/Acknowledgements/SignalsmithStretch-NOTICE.txt` and
  `Features/ThirdPartyNotices.swift`.

To update: copy the files from newer commits (Stretch's `CMakeLists.txt` names the linear tag it
needs), change the commits above and run `scripts/test_audio.sh` and `swift build`.
