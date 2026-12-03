# La Grilla development

Native iPhone studio: iOS 26+, Swift 6, SwiftUI, AVAudioEngine and a C++17 render kernel. The [archived product specification](PRODUCT_SPECIFICATION.md) and [DESIGN_PROMPT](../DESIGN_PROMPT.txt) preserve the original requirements; the [README](../README.md) presents the current app, and delivery plans are in [ROADMAP](../ROADMAP.md), with historical source-scoped evidence in [release QA](RELEASE_QA.md). The single current candidate/source/verification summary is [CURRENT](release/CURRENT.md). Signing and publishing are described in [release procedure](release/RELEASE.md).


## Run on your own iPhone

Use **Xcode 26.3 or newer** for the complete feature set and release workflow;
the iPhone must run **iOS 26 or newer** (build 58 raised the minimum from iOS 18).
Local development builds are also checked with Xcode **26.0.1**. The Xcode version
must support the OS installed on the connected phone; source compatibility does not
establish device pairing.

### Xcode compatibility

| Toolchain | Recorded build scope |
| --- | --- |
| Xcode 26.3 | Complete iPhone Debug build and optimized Release archive, including resources and binary audits. This remains the release CI baseline. |
| Xcode 26.0.1 / SDK 26.0 | Complete unsigned iPhone Debug app, including all resources. The oldest Xcode that can build an iOS 26 app. |

The [compatibility workflow](../.github/workflows/xcode-compatibility.yml) builds
complete apps with all resources on **26.0.1 / 26.3**. Its optional manual
`minimum_runtime` input also installs the iOS 26.0 platform and confirms that it is
available. Xcode 16.x can no longer build the app: the deployment target is iOS 26.0,
and the Xcode 16.4 job and the optional Xcode 16.2 / iOS 18.2 path were removed in
build 58. Their historical results stay in the
[implementation log](IMPLEMENTATION_LOG.md).

Compatibility builds publish logs, not installable IPAs, and do not replace
current-SDK distribution checks.

### Install and run

1. Pull the latest `main` and open the committed `LaGrilla.xcodeproj` in Xcode. Select the **LaGrilla** scheme and app target.
2. In **Xcode → Settings → Accounts**, add your Apple ID. In the app target's **Signing & Capabilities**, enable **Automatically manage signing** and select your own **Team**.
3. Connect an iPhone running **iOS 26 or later** by USB. Complete pairing and **Trust** prompts; enable **Settings → Privacy & Security → Developer Mode** on the iPhone if Xcode requests it.
4. Select that iPhone as the run destination and press **Run**. Xcode builds and signs a local development app. If Xcode says the bundle identifier is unavailable for your team, use a unique identifier for your local build.

A free **Personal Team** can support local development installation; its provisioning normally expires after seven days and can be renewed by running from Xcode again. App Store/TestFlight distribution uses the owner's distribution certificate and provisioning profile. The unsigned CI device archive is evidence of compilation, **not an installable IPA**. Actual installed-device results belong in [device acceptance](release/DEVICE_ACCEPTANCE.md); opening the project does not fill those pending fields.

### Local build troubleshooting

- **“Signing requires a development team”:** choose your **Personal Team** in
  the **LaGrilla app target → Signing & Capabilities → Team**, leaving automatic
  signing enabled. Personal Team is a valid development team; paid Apple Developer
  Program membership is not required for this local installation.
- **“Expected type” in the microphone scheduling parameters:** pull current
  `main`, which spells the global-actor closure types with an explicit separator,
  for example `(@MainActor (Double) -> Double?)?`. Check **Xcode → About Xcode**
  against the toolchain requirement above. If old diagnostics remain after the
  update, use **Product → Clean Build Folder** (Shift–Command–K), then Run.
- **“Unable to type-check this expression in reasonable time” in ChordTile:**
  pull current `main`; its note-preview layout computes explicitly typed values
  before building views. Clean Build Folder if the old diagnostic remains.
- **Keep local signing choices:** the checked-in project intentionally has no
  development team. Regenerating it with `scripts/generate_project.py` resets
  that field; select your Personal Team again afterward. A normal source update
  does not require project regeneration. Select Team on the **LaGrilla app target**
  for **All** configurations, not only on the project or test target. The ChordTile
  compatibility patch does not modify the checked-in signing configuration.

On a Mac with Xcode 26.3 (or an App Store-supported newer toolchain) selected:

```sh
python3 scripts/generate_project.py
open LaGrilla.xcodeproj
swift test --package-path Packages/MusicDomain
bash scripts/test_audio.sh
python3 scripts/audit_presentation.py
python3 scripts/release/audit_release.py
xcodebuild -project LaGrilla.xcodeproj -scheme LaGrilla \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO build
bash scripts/release/archive_unsigned.sh
```

The committed project is generated by the repository's Python script; XcodeGen is optional through `project.yml`. Update both version sources together. Local device signing uses your selected development team; distribution requires the owner's certificate/profile. No credentials are checked in. An unsigned simulator app or device archive cannot be installed as a distribution IPA.

On Linux, `scripts/test_domain.sh` supports `GRILLA_SWIFT_BIN` for a locally installed Swift 6 toolchain. `scripts/test_audio.sh` supports `GRILLA_CXX_BIN` and uses no Apple frameworks. Swift frontend parsing can check UI syntax on Linux, but only native SDK compilation and simulator/device execution establish iOS behavior.

| Directory | Responsibility |
| --- | --- |
| `Packages/MusicDomain` | Schema 8, notes/chords/custom formulas/sections, validation/history, compiler, harmony/whole-song proposals, clip operations, local commands, voice analysis, project store, safe portable archives, MIDI/WAV/stems/finite performance exports |
| `Packages/MusicDomain/Sources/AudioDSP` | Bounded render kernel, triple snapshots, synthesized versioned instruments, sample clock, master effects, performance capture/replay and timestamped MIDI queues |
| `AudioRuntime` | AVAudioEngine, microphone recording, Core MIDI/BLE adapters, performance and system transport controllers |
| `App`, `Features` | Shared session, autosave/recovery, Grid/Jam/Mixer/editors, explicit capture ownership and native share/import flows |
| `Tests`, `UITests` | Host DSP/stress tests and actual iOS user-flow/screenshot tests |
| `Resources`, `Design` | EN/RU strings/plurals/purpose strings, adaptive colors, privacy manifest, icon and OpenArt provenance |
| `Screenshots/Design2026`, `Screenshots/C2`, `Screenshots/OriginalVision`, `Screenshots/AppStore` | Historical and current original native PNG evidence and unchanged localized Store copies, with per-source/run/dimensions/SHA-256 records |
| `docs/release`, `docs/store` | Hardware acceptance record, importable P1/P2/P3 projects, signing procedure, privacy/support and localized store metadata |

Up to 8 tracks, 8 sections and 64 bars; PPQ 960. Harmony/Drums are first, with optional root Bass and independent Melody tracks. All music uses the same compiler for live playback, MIDI and offline audio. New preset version 2 uses rate-independent one-shots and bounded retirement tails; migrations preserve preset version 1, including frozen performance sources.

The render callback performs no file/network access, locking, actor work or dynamic allocation. Control data crosses bounded queues or triple-owned snapshots. Musical snapshots adopt notes, track layout/presets, mix and FX together at a musical boundary; controls for that generation wait for its adoption. Same-layout mixer gestures remain responsive at buffer boundaries. Stable UUID routing resolves in the callback, including keyed previews. MIDI input preserves source/channel/timestamps and does not echo to output. The serial output worker uses conditional destination activation; current input Off/output None does not wait for a structural edit. Panic, disconnect and destination changes release notes.

Projects live in `Documents/Projects/<UUID>.grilla` with atomic `manifest.json`, a prior valid backup and optional validated original voice assets. Autosave is debounced; completed takes/lifecycle changes checkpoint immediately. Source originals remain attached to portable exports. Import creates an independent project, validates limits/path/CRC/hash/schema and never extracts arbitrary paths. See [schema](SCHEMA.md).

The Assistant runs exact RU/EN commands on the device (free, offline) and sends requests in words to Claude (build 59): edits go through `BarEditTask`, mix words through `MixWordsTask`, new songs open the Claude composer with the words, and `AssistantRoute` decides which, as a pure domain function. Claude needs the owner's key in the Keychain or a server address and per-kind consent; without them the Assistant shows a "Connect Claude" card and Commands keep working. Section/whole-song proposals are scoped to a project/revision and applied as one Undo transaction. There is no voice dictation (build 59 removed Apple Speech; `scripts/release/audit_release.py` and `audit_binary.py` refuse Speech and FoundationModels), so commands are typed. Voice-to-MIDI is monophonic, preserves original audio and exposes uncertainty/correction. Synthetic fixtures do not establish human-voice or model quality.

Playback can continue in the background after the user starts it, with system Play/Pause/Stop. Idle background graphs stop and release MIDI/audio resources. One microphone consumer owns the common input/output graph during capture. Physical output-only activation stops that graph before changing category or first accessing its lazy input node. After capture, input-using I/O can be retired and replaced by an input-free graph while retaining the DSP/kernel, music/MIDI state and one active rendering graph. I/O identity is therefore not the persistent musical-state contract. These controlled transitions may interrupt output wall time; zero-gap input activation/retirement and the physical microphone indicator remain device gates. Real hardware/engine formats are validated; the configuration permits HFP input separately from A2DP output. Granted permissions alone do not establish usable input; Settings → Copy audio diagnostics includes sanitized failure details. A bounded SPSC ring moves real PCM to serial CAF/conversion workers. Voice placement is scheduled from a fresh clock after route preparation and bounded to the target section/loop edge. Background/interruption stops capture; returning does not automatically resume recording. A changed project requires explicit draft review while retaining original audio and manual notes.

### Loading screen and native visual previews

The static OS Launch Screen follows the system appearance. The running loading component follows the app appearance, renders the existing grid/cursor motif and an indeterminate scan while actual bootstrap is pending, and respects the real system Reduce Motion preference. No minimum delay or percentage is added. A saved forced app theme may differ from the system launch theme; matching composition is not a claim of a pixel-perfect cross-theme transition.

`--uitesting --splash-preview` holds presentation of the **same component** after real bootstrap for deterministic visual review; it does not suspend loading work. `--splash-reduce-motion` is an explicit QA-preview override passed into the component, not a write to Apple's read-only environment. Receipts record `qaPreview`, actual `bootstrapReady`, system Reduce Motion and the override separately. Preview images are not launch-latency measurements. The native case separately removes the preview flag and verifies actual Welcome Skip / Grid / relaunch behavior. Keep each accepted PNG's own source/hash and review the native image before promotion.

The focused [microphone workflow](../.github/workflows/microphone-recovery.yml) preserves bounded-subprocess stdout, status and result/crash evidence, including failures. Current sources and exact outcomes live in [CURRENT](release/CURRENT.md); a partial source run or queued retry cannot substitute for complete native acceptance.

CI saves both SDK logs, real XCTest screenshots, result bundles, portable/export fixtures, a simulator app and an optimized unsigned device archive. Screenshots are not generated artwork. Host timing, sanitizer and simulator results do not substitute for the final 30-minute physical/audio/MIDI/DAW matrix. [Hardening evidence](HARDENING_QA.md) records what is measured and what remains open.

The default verification run captures the complete native design. A commit message containing `[ui-only]` retains every functional native test class, domain/audio checks, both SDK builds and the Release archive while skipping duplicate bulk captures. Combining `[ui-only] [integration-only]` runs the arrangement, live editing, shared-engine and voice review suites for a focused diagnostic; it never replaces final full acceptance. `[input-diagnostic]`, `[ru-capture]` and `[device-only]` also select partial scopes and cannot authorize distribution. The normal full run captures all ten English/Russian 375-point views; `[ui-only]` skips the bulk capture methods. Capture waits for settled raw pixels where possible and keeps the selected native PNG unchanged. The runner clears only its destination-stage PNGs before collection so a partial run cannot inherit old frames. Use a full capture after a visible interface change; record actual source/run/artifact hashes and inspect individual originals before preparing Store copies. Distribution still requires all three verification jobs to pass for the exact `main` commit.

For the real input-tap acceptance test, hosted macOS CI configures a signed official BlackHole HAL loopback through `scripts/setup_ci_audio.sh` before booting Simulator. This is an ephemeral test-machine dependency, never an iOS app dependency; local Xcode builds do not install it. Reviewed Homebrew package versions, selected duplex UIDs and CoreAudio reload results are saved in `ci-audio.log`. CI requires actual finite microphone PCM and does not accept an unavailable-input skip. Route JSON distinguishes absent host input from an advertised input with an invalid graph format, and checks that output kernel/engine/clock/phase survive failure as well as capture. This fixture does not establish human singing, physical USB/Bluetooth or iPhone latency/thermal performance; those remain in device acceptance.

The optimized archive runs `scripts/release/audit_binary.py` against the actual arm64 Mach-O: deployment/SDK and UUID are checked, and the build fails if the system language-model framework is linked again (build 59: the AI is Claude). This verifies static back-deployment constraints; signed startup on older physical devices is a separate acceptance test.

All instrument audio is synthesized by the app. The icon was generated through OpenArt; provenance is retained. No downloaded sample pack, telemetry SDK, account backend, client API key or repository-wide open-source license is included.
