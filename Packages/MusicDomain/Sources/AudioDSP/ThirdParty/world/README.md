# WORLD (vendored)

WORLD, the speech analysis and synthesis system by Masanori Morise, used in build 60 as the
"studio quality" pitch and formant renderer (CheapTrick, D4C and Synthesis fed with our own pYIN f0).
It sits behind the day-5 gate of `docs/plan/BUILD60_ARCHITECT.md` §A2.1; group T owns this folder.

**Build 60 gate: missed.** It compiles under `-Wall -Wextra -Werror` and renders a 3-minute take in
about 8–9 s of CPU on the Linux box (D4C runs on a 16 kHz copy; 16 s at 48 kHz), but its formant
error at +7 semitones reads 6.03 % against the 6 % limit (F1 alone 8.4 %). So
`lg_tune_available(LG_TUNE_WORLD)` is 0 (`kWorldPassedGate` in `TuneRender.cpp`) and TD-PSOLA renders
every edit; `Tests/tune_render_test.cpp` keeps measuring WORLD on every run, so a later build can
switch it on when it passes.

- Source: <https://github.com/mmorise/World>
- Pinned commit: `c794856b537758a3d300757db2e5e31685a822c2` (9 October 2026, "Update README.md")
- Licence: modified BSD, `LICENSE.txt` (copyright 2010 M. Morise). The notice ships in the app:
  `Resources/Acknowledgements/WORLD-NOTICE.txt` and `Features/ThirdPartyNotices.swift`.
- Copied: `src/*.cpp` and `src/world/*.h`, unchanged except for the local patches below. Examples,
  tests, tools, build files and documentation are left out.

## Local patches

So the files compile cleanly under the repository's `-Wall -Wextra -Werror` (`scripts/test_audio.sh`)
and in Xcode. Neither changes behaviour:

1. Aggregates zero-initialised with `= {0};` or `= { 0 };` use `= {};` (the same zero fill, without
   `-Wmissing-field-initializers`): `cheaptrick.cpp`, `codec.cpp`, `d4c.cpp`, `dio.cpp`, `fft.cpp`,
   `harvest.cpp`, `stonemask.cpp`, `synthesis.cpp`.
2. Parameters a function never reads have their names commented out (`-Wunused-parameter`):
   `d4c.cpp` `D4CLoveTrainSub(f0_length)`, `dio.cpp` `FixF0Contour(fs)`, `harvest.cpp`
   `GetWaveformAndSpectrumSub(actual_fs)`, `DetectOfficialF0CandidatesSub2(vuv)`, `ExtendF0(f0,
   f0_length)`, `MergeF0Sub(f0_length)`, `synthesisrealtime.cpp` `GetPulseLocationsForTimeBase(origin)`,
   `UpdateSynthesizer(current_location)`.

To update: copy `src/` from a newer commit, reapply the two patches, change the commit above and run
`scripts/test_audio.sh` and `swift build`.

The headers are found through `cxxSettings: [.headerSearchPath("ThirdParty/world/src")]` in
`Packages/MusicDomain/Package.swift` (and `-I` in `scripts/test_audio.sh`); they are not part of the
`AudioDSP` module's public headers.
