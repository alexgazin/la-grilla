# WORLD (vendored)

WORLD, the speech analysis and synthesis system by Masanori Morise, used in build 60 as the
"studio quality" pitch and formant renderer (CheapTrick, D4C and Synthesis fed with our own pYIN f0).
It sits behind the day-5 gate of `docs/plan/BUILD60_ARCHITECT.md` §A2.1; group T owns this folder.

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
