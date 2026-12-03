# Build 59 architecture: a large sound library (core + full packs), disk streaming, downloads, Voice→MIDI v2

> Architect's design for build 59, 2 December 2026. It covers the owner's asks: (1) a large CC0 library, including complete libraries downloaded on demand («Нужны полные наборы библиотек»), and (2) Voice→MIDI completed and out of beta («у нас уже реалистичный звук, а не MIDI-клавиши как на Денди»). The analyst researches sources, licences and voice models in parallel. This design is source-agnostic: any CC0 SFZ/WAV/FLAC set enters through a recipe. No app code was changed.

## 0. Decisions at a glance

| Topic | Decision |
|---|---|
| Instrument identity | A **domain `InstrumentCatalog`**, keyed by the existing `Track.studioSound` string. The 58 ids `piano-v2` and `steel-guitar` stay as they are. A drum track's `studioSound` names a recorded kit. `nil` = the old sound. No schema bump (stays 15). |
| Two tiers | **Core** (in the IPA): light, RAM-resident LGS3 banks (AAC, 32 kHz, 2–3 layers, zones every 2–3 semitones) for every catalog instrument that has one. **Full** (on-demand packs): complete CC0 sets (every note, every layer, RR and release samples, 44.1/48 kHz) streamed from disk. **One id resolves full → core → fallback** at load time. |
| Core RAM format | Whole-bank **Int16 mono**, decoded on demand **in place into kernel-owned memory** (new `lg_sample_alloc_v3` + `lg_sample_seal`). No Float, no streaming for core. LRU with a device-class budget (160 / 256 / 384 MB). |
| Full on-disk format | Packs **ship FLAC** (smallest download, lossless, per-file sha256). After download they are **decoded once into a page-aligned Int16 PCM cache** (`.lgs3`) that the kernel streams with `pread`. AAC or FLAC streaming is rejected on CPU and seek cost (§A4). |
| Streaming | 200 ms resident head per zone, 48 stream slots with 32,768-frame SPSC rings, one reader thread polling every 2 ms, lock-free epoch handoff. An underrun fades out over 5 ms and retires the voice, never stutters. The offline renderer reads synchronously (bit-exact, never underruns). |
| Downloads | **Apple-hosted Managed Background Assets** (iOS 26, `AssetPackManager`, a `StoreDownloaderExtension`, `onDemand` packs) behind a small **`PackSource`** protocol, with URLSession and local-folder implementations. A pure-Swift state machine lives in the domain and is tested on Linux. |
| Export vs packs | Export never waits silently. It renders with the best tier installed **now**; if a used instrument is light-only, the sheet says so and offers "Download full / Wait / Export anyway". The receipt records the tier of each track. |
| Expression | New optional `NoteEvent.expression` (bend points, vibrato) and kernel **per-note curves** keyed by (track, tick, pitch), adopted with the music revision. A per-track **`lg_track_expression`** adds vibrato LFO, legato/portamento, release samples and choke fades. All-zero = bit-identical. |
| Voice→MIDI v2 | C++ DSP in `AudioDSP` (16 kHz, **pYIN with HMM**, spectral-flux onsets, vibrato and bend extraction, beatbox features, chroma chords), musical post-processing in Swift. Takes up to 120 s, analysed while recording. Basic Pitch C++ port as a gated stretch, no CoreML, no FoundationModels. |
| Compatibility | The build-57 goldens (`Fixtures/Build57Golden/`) stay byte-identical. Every new kernel path is gated (v3 banks, non-zero expression, a non-empty curve table, stream mode). |

## 1. What exists today (verified in code)

| Area | Fact | Where |
|---|---|---|
| LGS2 bank | Zones by (pitch, velocityTop, variant), ≤ 384 zones, 8 M frames, 8 layers, 16 variants. **The PCM is copied** into the bank. | `GrillaKernel.h:18-32`, `GrillaKernel.cpp:20-44`, `:1409-1457` (copy `:1435`) |
| LGS1 limits | ≤ 128 zones, 3,999,000 frames, pitches strictly rising; copies the PCM | `GrillaKernel.cpp:872-893` |
| Zone choice | Each layer has its own `nearest[128]`; variant = seed % n; pads use `v2Zone(pad,…)` | `GrillaKernel.cpp:37-43`, `:636-646` |
| Interpolation | Linear; 256-frame loop crossfade | `GrillaKernel.cpp:124-148` |
| Bank lifetime | Refcounted; snapshots own references; `replaceBanks` on the control thread; voices retired when their route changes at adoption; the old slot is freed by the control thread | `GrillaKernel.cpp:64-75`, `:742-798` (`:760-765`), `:811-833` (`:824`), `:901` |
| Adoption time | During playback a new snapshot is adopted only at a bar boundary | `GrillaKernel.cpp:750` |
| Voices | 64; steal releasing voices first | `GrillaKernel.cpp:18`, `:607-611` |
| Chokes | Closed hat (pad 2) retires the open hat (pad 3) in 3 ms; per-track choke groups | `GrillaKernel.cpp:589-593`, `:557-561` |
| Bends | One live track bend plus 5.5 Hz vibrato; per-channel MPE bend ±48 st, live MIDI only; **no per-note bends for sequenced notes** | `GrillaKernel.h:97-109`, `GrillaKernel.cpp:666-697`, `:1231-1238` |
| Note data | `NoteEvent` = tick, duration, pitch, velocity, confidence, syllable; `LGNote` has no expression | `Model.swift:253-261`, `GrillaKernel.h:35` |
| Studio sound | `Track.studioSound: String?` (reference, v1 fallback in `instrumentSample`); id rule a–z 0–9 `-._`, ≤ 64 | `Model.swift:319-322`, `:435`; `SoundRealism.swift:178-184` |
| Studio enum | Only `piano-v2`, `steel-guitar` | `StudioSound.swift:18-42` |
| Loader | sha256 check → AVAudioFile Int16 → `[Int16]` → per-zone arrays → concatenated → kernel copy: **≈ 4 copies of a bank at peak** | `StudioInstruments.swift:55-107`, `StudioSound.swift:178-187`, `:265-276` |
| Cache | `StudioSoundCache` (NSLock, control side), purged on memory warning | `StudioSound.swift:319-355`, `StudioInstruments.swift:38-43` |
| Routes | 8 track banks + 16 pad banks; pads come from the first drum track | `SampleAssets.swift:224-245` |
| Live submit | Early return when notes and layout are equal; **`AudioTrackLayout` does not include `studioSound` or the routed banks**, so a bank that arrives later (or a v1→v2 "Upgrade") may not reach the kernel until something else changes. **Verify and fix in 59.** | `AudioController.swift:588-591`, `:625-631` |
| Export | Same library and feel as live | `OfflineRenderer.swift:59-84` |
| Release by name | `TrackFeel.release(for:)` guesses from words in the name | `TrackFeel.swift:79-84` |
| Claude vocabulary | No instrument field; the primer lists rhythms, textures, basses and actions | `ClaudeTask.swift:152-201`, `ClaudeBacking.swift:39-61` |
| Sizes | piano-v2: 6,934,016 frames = 13.9 MB RAM vs 2.55 MB AAC (5.4×); steel: 6.3 MB vs 1.21 MB (5.2×). That is ≈ 12 KB/s on disk vs 64 KB/s in RAM. | `Resources/FactoryInstruments/manifest.json` |
| IPA | ≈ 14 MB after 58 (8.19 MB at build 43) | `BUILD58.md §6`, `docs/release/CURRENT.md:155` |
| Voice | 8 kHz YIN, 64 ms window, 10 ms hop, threshold 0.15, median of rounded MIDI, segmentation only on pitch change (repeats merge), linear velocity, 30 s | `VoiceAnalyzer.swift:20-118` |
| Voice baseline | Vocadito dev 1–8: onset+pitch F1 **60.3 % / 55.0 %** (A1/A2); A1↔A2 agreement 72.4 % | `docs/VOICE_HUMAN_BASELINE.md` |
| Take limits | Voice capture 30 s (`VoiceCapturePlan.swift:12`, `VoiceCaptureController.swift:43`, `:165`); audio takes record up to 120 s (`Build54Views.swift:459`, `LiveMicrophone.swift:308`), **but `AudioAssetRecord.validate` caps duration at 30.25 s** (`AudioAssets.swift:13`). Verify: a take over 30 s may fail `Project.validate` (`Model.swift:446`). |

---

# A. Library engine at scale

## A1. Instrument catalog (domain)

New `Packages/MusicDomain/Sources/MusicDomain/InstrumentCatalog.swift` (hand-written types) plus `InstrumentCatalog+Generated.swift` (the table, written by the pipeline and committed; CI checks that it is current, like `generate_project.py`).

```swift
public enum InstrumentFamily: String, CaseIterable, Codable, Sendable {
    case keys, guitar, bass, strings, brass, woodwinds, mallets, plucked, world, voices, synth, drumKit, percussion
}
public enum Articulation: String, Codable, Sendable { case sustain, loop, release, legato, vibratoBaked, roundRobin, pedal }
public enum BendPolicy: String, Codable, Sendable { case full, vibratoOnly, none }   // piano/mallets/kits: none
public struct ExpressionDefaults: Codable, Equatable, Sendable {
    public var releaseSeconds: Double; public var vibratoRateHz: Double; public var vibratoCents: Double
    public var vibratoDelaySeconds: Double; public var legatoSeconds: Double; public var mono: Bool
    public var chokeGroups: [[Int]]?       // kits: [[2, 3]] = closed/open hat
    public var chokeFadeMs: Double?
}
public struct InstrumentEntry: Equatable, Sendable, Identifiable {
    public let id: String                  // StudioSoundID-valid; frozen forever (see "sound freeze")
    public let family: InstrumentFamily
    public let roles: Set<TrackRole>        // harmony / bass / melody / drums
    public let gmProgram: Int?              // 0…127; kits use GM bank 128 + program
    public let range: ClosedRange<Int>      // playable MIDI range
    public let comfortable: ClosedRange<Int>?
    public let articulations: Set<Articulation>
    public let bendPolicy: BendPolicy
    public let expression: ExpressionDefaults
    public let core: CoreAsset?             // in-IPA light bank: file, sha256, bytes, ramBytes, layers, rr, rate
    public let full: PackRef?               // packID + instrument file, layers, rr, installBytes
    public let fallback: String             // FactoryInstrument / FactorySynth / FactoryDrumKit id
    public let source: SourceCredit         // collection, url, version/commit, licence "CC0-1.0", credit line
    public let titleKey: String             // Instruments.strings key; EN title in the table
    public let tags: [String]               // RU + EN search tags (feeds SoundIndex)
    public let genres: [BeatPreset.Genre]   // "good for"
    public let padLabels: [Int: String]?    // kits: Instruments.strings keys per pad
    public let claudeVisible: Bool
    public let tier: BudgetTier             // hero, standard, looped, kit, percussion
}
public enum InstrumentCatalog {
    public static let all: [InstrumentEntry]               // generated
    public static func entry(_ id: String?) -> InstrumentEntry?
    public static func family(_ f: InstrumentFamily) -> [InstrumentEntry]
    public static func search(_ query: String) -> [InstrumentEntry]   // SoundIndex over name + tags
    public static func defaults(for genre: BeatPreset.Genre) -> GenreInstruments   // chords, bass, lead, kit
}
```

**How each consumer refers to instruments**

- **Projects:** `Track.studioSound` holds the id, for melodic tracks and (new in 59) for the drum track's recorded kit. It is a reference only; nothing is copied into the project. `instrumentSample` / `padSamples` keep the small fallback, so older builds and devices without the instrument play something sensible. New field: `Track.studioKitOwnPads: [Int]?`, the pads that keep their own sample over the kit (set when the musician replaces a pad). `nil` = the kit plays every pad it has.
- **Claude:** the primer (`ClaudeTask.swift:152-201`, cached) gains one line, `INSTRUMENTS (id: English name, family)`, for `claudeVisible` entries only (~100 ids, about 450 tokens once, cached). `BackingPlan` gains an optional `instruments: {chords, bass, melody, drums}` of ids (`decodeIfPresent`, so plans from before 59 still read). SONG ACTIONS gain `setInstrument (value "<track id> <instrument id>")` and `setKit (value kit id)`. Values are plain strings in the schema, not 100-value enums, to keep schemas small. Unknown values are repaired by `InstrumentCatalog.search` within the same family and noted in the repairs; otherwise they are dropped.
- **Offline rules:** `RulesBackingComposer` / `SoundDefaults` read `InstrumentCatalog.defaults(for:)`, a genre table with fallbacks to today's `FactorySynth`/`FactoryDrumKit`. `SongEditParser` RU/EN instrument words (`SongEditParser.swift:821`) resolve through catalog tags. Defaults apply **only to new songs** (`SoundDefaults.apply`, `SoundRealism.swift:149-155`) or on an explicit request, never retroactively.
- **Remix links:** the id travels in the existing `T.ss` (`RemixLink.swift:139`, `:193`), for kits too. A receiver without the instrument plays the palette sound (links never carry samples, `RemixLink.swift:14-17`).
- **MIDI export:** a program change from `gmProgram`, emitted **only** for tracks with a catalog `studioSound`, so classic MIDI files stay byte-identical. GM import can map a program to an instrument.
- **Replaced heuristics:** `TrackFeel.release(for:)` (`TrackFeel.swift:79-84`) reads `entry.expression.releaseSeconds`, keeping the name heuristic for `nil`/unknown ids. The 808 detection by name (`Backing.swift:150`) becomes family/tag based. The catalog values for `piano-v2`/`steel-guitar` must equal 0.6 s / 0.25 s exactly.

**Backward compatibility rules**

1. `studioSound == nil` → today's path, untouched. The build-57 goldens (`SoundRealismCompatibilityTests.swift`) must stay byte-identical. Step 0 also freezes **build-58 goldens** (songs with feel, studio mix and an LGS2 studio sound, using a synthetic LGS2 fixture bank) so 59 cannot change 58 songs.
2. Old ids keep working: `piano-v2` and `steel-guitar` are catalog entries with those exact ids. Their files stay in `Resources/FactoryInstruments/`, so the 58 `--verify` keeps passing. They load with flags 0 (linear interpolation, no tune/gain), so they sound bit-identical to 58. The `StudioSound` enum becomes a thin compatibility shim over the catalog (`StudioSound.swift:18-42`, used in `FactoryInstruments.swift:75-94`, `TrackSoundPicker.swift:8`).
3. Unknown ids stay valid (`StudioSoundID.isValid`) and play the fallback, as in 58.
4. **Sound freeze:** an id's sound never changes. A rebuild is allowed only if every zone stays within ±0.5 dB and ±3 cents of the recorded digest; otherwise it gets a new id with `supersedes`.
5. No new top-level keys for classic songs. `NoteEvent.expression` and `studioKitOwnPads` are absent when `nil`. Schema stays 15.

## A2. Two tiers: core in the IPA, full packs on demand

| | Core (IPA) | Full (pack) |
|---|---|---|
| Content | 2–3 velocity layers, zones every 2–3 semitones, 0–2 RR, no release samples (one per instrument at most), loops for sustains | Every note the source has, all layers, all RR, release samples, pedal/noise samples where they exist |
| Rate | 32 kHz (44.1 kHz for cymbal-heavy kits and bright plucks) | Native 44.1/48 kHz |
| Storage | AAC-LC 96–128 kbps mono `.m4a` + zone JSON | FLAC download → Int16 `.lgs3` cache in Application Support (excluded from backup) |
| Memory | Whole bank in RAM (≤ 16 MB per instrument) | Streamed: 200 ms heads + short zones resident (≈ 10–20 MB per instrument); the rest read from disk |
| Size | Library ≤ 130 MB; IPA ≤ 160 MB target, 200 MB ceiling | Per pack ≤ 2 GB download; total several GB |

**Resolution:** `InstrumentResolver.resolve(id, availability:, memory:) → InstrumentResolution { id, tier: .full | .core | .fallback, packID?, packVersion? }`.

1. **Full** if the entry's pack is `installed` and healthy, the kernel can stream (stream engine started), and the memory guard allows the heads.
2. Otherwise **core** if the entry has one.
3. Otherwise **fallback** (`instrumentSample`/`padSamples`, or the palette sound).

The project stores only the id, so it stays portable. A song opened on another device plays the light version and shows `LuzNotice(.info)`: "Full version available: Grand piano (450 MB). [Download] [Not now]". Pack-only instruments (no core) are listed with a "Download to play" badge; songs that use them play the fallback until the pack is installed.

**Live playback:** when a pack finishes installing (or is removed), the resolver re-runs for the open song. The new banks reach the kernel through the normal snapshot swap at the next bar (`GrillaKernel.cpp:750`). The full tier is level-matched to its core version within ±1 dB at velocity 100 (pipeline-measured from the same source), so the switch is not a jump. When a pack is removed during playback, the song is first resubmitted on core banks; only when no snapshot references the streamed bank are the files deleted. POSIX keeps an unlinked open file readable, so even a racing read is safe.

**Export:** export **never silently waits and never silently downgrades.** Before rendering, `OfflineRenderer` callers resolve every used id:

- All tracks resolve to their best tier: render.
- Some tracks are light-only while a full pack exists: the export sheet shows «2 инструмента прозвучат в лёгкой версии» / "2 instruments will use their light versions", with **[Download full · 1.2 GB] [Wait for download]** (enabled only while one is in progress) and **[Export anyway]**, the default.
- A pack is mid-install: offer Wait, which starts export automatically on `installed`.
- `RenderReceipt` gains `tiers: [UUID: InstrumentTier]`. Stems use the same resolution as the master.

A bank that fails to open falls back with a receipt note, never a silent swap.

## A3. Core tier: memory and loading

**Format: Int16, whole bank, no streaming for core.** The kernel already reads Int16 (`GrillaKernel.cpp:135-139`). Float would double RAM with no audible gain: AAC zone error is −29…−45 dB (`manifest.json` `errorDB`), far above Int16's −96 dB floor. A core bank is at most 16 MB (8 M frames = `V2MaxFrames`), so streaming would add a reader and page-fault risk for no benefit.

**Decode in place, one copy.** New kernel API `lg_sample_alloc_v3` returns an unsealed bank and a writable `int16_t*` (§C1). The app decodes AAC straight into it with `ExtAudioFile` (client format Int16 mono, `AudioBufferList` pointing at `pcm + written`), keeping the 2,048-frame gaps, so zone offsets are the manifest `start` values and nothing is sliced. Then `lg_sample_seal` validates and builds the tables. Peak memory falls from ≈ 4× a bank (`StudioSound.swift:178-187`, `:265-276`, `GrillaKernel.cpp:1435`) to 1× plus a 128 KB chunk. `StudioSoundPCM` stays for fixtures and tests.

**Budgets (core)**

| Item | Number |
|---|---|
| RAM rate | 64 KB/s (32 kHz) · 88 KB/s (44.1 kHz) |
| Disk rate (AAC, measured) | ≈ 12 KB/s → RAM ≈ 5.3× disk |
| Per-instrument caps (RAM / disk) | hero 16 / 3.0 MB · standard 8 / 1.5 · looped 4 / 0.75 · drum kit 12 / 2.3 · percussion kit 6 / 1.1 |
| Core library plan (100 entries) | 6 hero 18 MB + 50 standard 70 MB + 22 looped 15 MB + 8 kits 18 MB + 14 percussion 14 MB ≈ **135 MB** (60 entries ≈ 85 MB), previews 3.5 MB |
| Resident budget (pinned + LRU) | **160 MB** on 3–4 GB iPhones (SE 2/3, 11–13) · **256 MB** on 6 GB · **384 MB** on ≥ 8 GB (`ProcessInfo.physicalMemory`) |
| Headroom guard | `os_proc_available_memory()` ≥ 350 MB after a load, else serve the "lite" variant or fall back |
| A song (≤ 7 melodic + 1 kit, `Model.swift:415-417`) | typical ≈ 40 MB (piano 14 + bass 6 + strings 8 + kit 10) · dense ≈ 76 MB · theoretical worst ≈ 116 MB, which fits 160 MB in full core quality |
| In-flight overlap | Up to 3 snapshot generations may hold an old bank until the control thread reuses the slot; the budget counts one extra hero (16 MB) |
| Decode-time target | ≤ 0.6 s standard, ≤ 1.5 s hero on iPhone 11 / SE 2 (to measure). If missed, add a purgeable decoded cache in `Library/Caches` (≤ 256 MB, keyed by sha256). |

**`InstrumentBankCache`** (replaces `StudioSoundCache`, `StudioSound.swift:319-355`)

- Entries: bank, bytes, tier, lastUse, pins. Pins come from the open song's `SampleLibrary`, an export job or the picker's "try" bank.
- On insert over budget: evict unpinned LRU; then build a **lite** variant for the song (drop RR, then the softest layer, ≈ 50 %); then fall back with a notice.
- Memory warning: drop unpinned. Background while not playing: drop unpinned.
- At most 2 concurrent decodes (`TaskGroup`).
- **Progressive song open:** the fallback plays at once, and banks swap in as they finish ("Preparing instruments 2/4"). This needs the `AudioController.submit` fix: add a routes token (the 24 routed bank pointers + tiers) to the early-return comparison (`AudioController.swift:588-591`).
- Export pins and loads synchronously every bank it needs (`SampleLibrary.insertStudioSounds`, `SampleAssets.swift:216-220`).

**Real-time-safe bank swap** (no allocation, locks or I/O on the audio thread)

1. Decode and seal on a background task (control side).
2. Swift adds the bank to `SampleLibrary`; the next `submit` passes the pointer in the routes; `submitSnapshot` takes a reference on the control thread (`GrillaKernel.cpp:824`).
3. The audio thread adopts the snapshot at the next bar (or at once when stopped). Voices whose route changed are retired with a 3 ms tail (`:760-764`), so no voice reads a bank its snapshot no longer owns.
4. The old slot is released by the control thread when it reuses the slot (`:765`, `:822-824`). `delete` therefore runs on a control thread or in a Swift `deinit`, never on the audio thread.
5. `lg_sample_seal` must precede submission. `submitSnapshot` refuses unsealed banks. A sealed bank is immutable.

**Live/export parity:** both paths use `SampleLibrary.withRoutes` + `applyFeel` + (new) `applyExpression` + `applyNoteCurves` (`AudioController.swift:600-607`, `OfflineRenderer.swift:63-84`). A parity test renders one project through an offline harness of the live submit and through `OfflineRenderer`, and the outputs must be byte-identical.

**Preview in the picker**

- **Tap:** a bundled 4 s clip (`Resources/Instruments/previews/<id>.m4a`, AAC 64 kbps, ≈ 32 KB, −16 LUFS). It is rendered on Linux **through our kernel** by the pipeline, so it plays instantly, needs no decode and matches the engine.
- **"Hear in my song":** the existing offline audition (`FactoryInstruments.swift:222-238`) with the real bank (spinner while decoding).
- **Full-only instruments:** the preview clip is rendered from the full pack.

## A4. Full tier: disk streaming in the kernel

**On-disk format decision: FLAC in the pack, decoded once to an Int16 PCM cache.**

| Option | Audio-thread / reader CPU (48 streams, A13, estimate) | RAM | Disk (1 h of mono audio) | Note-on latency | Linux-testable |
|---|---|---|---|---|---|
| AAC streaming | ≈ 1–2 % of a core per stream → **50–100 %** of a core; needs 2,048-frame pre-roll and priming per seek | decoder state ×48 | ≈ 45 MB | needs an MDCT pre-roll | needs ffmpeg/AudioToolbox; decoders differ |
| FLAC streaming | ≈ 0.5–1 % per stream → **25–50 %**; a seek decodes from the frame start (≤ 4,096 frames wasted) | ≈ 50 KB × 48 | ≈ 170–200 MB | frame-start decode | yes (dr_flac) |
| **Int16 cache (chosen)** | memcpy only: reader ≈ **1–2 %** of a core (≈ 560 × 16 KB `pread`/s worst case) | rings 3 MB | ≈ 345 MB at 48 kHz (download is FLAC ≈ 50 %) | exact `pread` at any offset | yes (`pread` + temp files) |

Install cost: FLAC decode ≈ 100–200 MB/s of PCM output on two cores (estimate) → a 1 GB pack ≈ 5–10 s, plus sha256 ≈ 2–3 s. Disk peaks at 1.5× PCM (FLAC archive + cache) and drops to 1.0× after the pack archive is removed (`remove(assetPackWithID:)`; our cache stays, see A8). The decoder is dr_flac (public domain / MIT-0, single header, vendored in `AudioDSP`). Because FLAC is lossless, **the decoded PCM sha256 must equal the manifest's `pcmSha256` exactly**: a strong install check with the same value on Linux and iPhone.

**`.lgs3` cache layout** (`Application Support/SoundPacks/<pack>/v<version>/<instrument>.lgs3`, `isExcludedFromBackup`):

- Header: magic `LGS3`, version, rate, channels = 1, zone count, `headFrames`, flags.
- Zone table: pitch, velocityTop, variant, kind (note / release), file offset (4 KiB aligned), frames, loopStart, loopEnd, tuneCents, gainDB.
- Int16 LE PCM, each zone page-aligned.

Full packs are mono in 59 because track buses are mono (`GrillaKernel.cpp:1229-1272`); the header reserves a channel count for stereo buses later (C3 in 58).

**Streaming numbers**

| Parameter | Value | Why |
|---|---|---|
| Resident head | **200 ms** per streamed zone (17.6 KB at 44.1 kHz, 19.2 KB at 48 kHz) | Covers the first fill: 2 ms cadence + `pread` p99.9 ≈ 50 ms (cold, thermal) even at 2× speed (+12 st bend), when 200 ms of data lasts 100 ms |
| Fully resident zones | Zones ≤ 1.0 s (most drum hits, release samples, short plucks) and loop bodies ≤ 1.0 s | No stream slot needed; loop crossfade keeps random access |
| Stream slots | **48** (of the 64 voices) | 48 × worst consumption stays far under NVMe limits; a 49th stream steals a streamed voice (releasing and quietest first) |
| Ring per slot | **32,768 frames** Int16 (64 KB; 0.68 s at 48 kHz, 0.34 s at 2×) → 3.1 MB total, preallocated at `lg_stream_config` | Runway ≫ reader cadence + I/O jitter |
| Refill chunk | 8,192 frames (16 KB `pread`) when free space ≥ one chunk | Few large reads |
| Reader | One thread, QoS user-interactive, polls every **2 ms** while any stream is active, else sleeps 10 ms | No syscalls or signals from the audio thread |
| Worst bandwidth | 48 × 96 KB/s × 2 ≈ **9.2 MB/s**, ≈ 560 reads/s | Trivial for iPhone NVMe |
| Streamed full piano (88 keys × 4 layers × 2 RR + 88 × 4 releases) | heads 704 × 17.6 KB ≈ 12.4 MB + releases ≈ 4 MB → **≈ 16 MB resident** vs ≈ 450 MB on disk | Counts against the A3 budget like a hero |

**Lock-free handoff**

- Each slot holds `std::atomic<uint32_t> epoch` and monotonic frame counters `std::atomic<uint64_t> write, read`. The request (file, offset, frames, loop) is written by the audio thread before it publishes a new epoch (release).
- At trigger, slot = voice index (static mapping, no free list). The voice plays its resident head while the reader fills the ring from `offset + headFrames`, then reads from the ring.
- The reader scans the slots, checks the epoch before and after each `pread` (seqlock pattern), and discards stale data.
- The audio thread only does atomic loads and stores and a memcpy-free indexed read. Pitch and bends just change the consumption rate. Hermite interpolation reads a 4-frame window across ring wrap.
- **Bank and file lifetime:** a streamed bank owns an `LGStreamFile` (dup'd read-only fd, refcounted). The audio thread takes an extra bank reference at trigger (atomic increment, RT-safe). **Only the reader** releases it when it sees the slot's epoch change, so a `delete` never happens on the audio thread.

**Underrun:** if a voice needs frames the ring does not have, it fades over 5 ms from its last sample and retires. It never blocks, never pads silence mid-note and never resumes (a resumed note sounds like a stutter). `lg_stream_stats` counts underruns, requests, bytes and the worst fill margin. QA gate: **0 underruns** in `render_stress` with streaming at a simulated 20 ms I/O delay. Diagnostics show "Disk busy — some notes were cut" only in a debug overlay.

**Offline renderer:** `lg_stream_start(k, 0)` = synchronous mode. The same `fill(slot)` runs inline on the render thread before samples are consumed. It is deterministic and never underruns. Live and export output are identical whenever live had no underruns (tested by comparing threaded and sync renders).

**Linux testability:** the stream engine is plain C++17 (`std::thread`, `pread`) and runs in `scripts/test_audio.sh`:

- `stream_test.cpp`: temp `.lgs3` files; threaded vs sync byte-identity; epoch/stale-discard; unlink while playing.
- `stream_underrun_test.cpp`: `-DGRILLA_STREAM_DEBUG` delay/failure injection; 5 ms fade; counters.
- `render_stress_test.cpp`: the existing `operator new` hook (`Tests/render_stress_test.cpp:15-16`) proves zero allocation in render with 48 streams.

## A5. Recorded drum and percussion kits

- **Fit with the pad model:** a kit is **one** LGS3 bank whose zones use pitch = pad 0…15 (`Compiler.padNames`, `Compiler.swift:9`; GM map `:8`), with velocity layers and RR. `v2Zone(pad, …)` already picks a zone by pad (`GrillaKernel.cpp:638`). `SampleLibrary.withRoutes` puts the kit pointer into each of the 16 pad routes **only for pads the kit has** and not in `studioKitOwnPads`. Other pads keep `padSamples` (`SampleAssets.swift:238-239`). One drum track per project is already enforced (`Model.swift:417`).
- **Seal rule for kits** (flag `kit`): a (pad, layer) never falls back to a neighbouring *pad*; a missing layer uses the nearest layer of the same pad. For melodic banks with uneven layers per register, the seal step searches adjacent layers when the nearest zone in a layer is more than 3 semitones away. This fixes a latent LGS2 issue (`GrillaKernel.cpp:1442-1451`) where a layer missing a pitch picks a far zone.
- **Multi-velocity:** 3–5 layers. Beat-machine velocities (ghost 54, normal 100, accent 122, `BeatMachine.swift:420-427`) land in distinct layers (tops are chosen at build time, e.g. 64/104/127).
- **Round robin:** 2–4 variants per (pad, layer), chosen by the per-hit seed (`GrillaKernel.cpp:308-313`), deterministic for live and export. With ≥ 3 variants and the A3 spread (±5 cents, ±1.5 dB) there is no "machine gun". No stateful round robin, which would break seek parity.
- **Choke groups:** the catalog default `[[2, 3]]` (hats) goes to `TrackDynamics.choke` (`GrillaKernel.h:173`). The hard-wired closed→open-hat choke (`GrillaKernel.cpp:589`) stays. Through `LGTrackExpression.chokeFadeMs` (25 ms) a recorded open hat closes like a real pedal instead of a 3 ms cut (`retire`, `:557-561`); 0 keeps the old behaviour.
- **Beat machine:** `BeatPreset` gains `recordedKit: String?` per preset. Rock, funk, jazz, pop, R&B and acoustic presets get acoustic/brush kits; electronic presets keep the synthesized machines. Applying a beat (`BeatMachine.swift:693`) also sets `tracks[1].studioSound = kitID`, with the genre's synthesized kit as the `padSamples` fallback.
- **Percussion kits** (cajón, congas, shakers, frame drums) map onto the same 16 pads with `padLabels` ("Cajón bass" instead of "Kick") for the pad grid and drum lanes.
- **Full kits:** 5 layers × 4–8 RR, long cymbals, streamed (A4); ≈ 50–150 MB each.

## A6. Articulations and keyswitch-free expression (kernel feasibility)

| Feature | Kernel change | Effort | Gate (else bit-identical) |
|---|---|---|---|
| **Release samples** (`kind = 1` zones) | At note-off (`releaseVoice`, `GrillaKernel.cpp:287`, or `age ≥ noteOff` in `shapedSample`, `:346`), push {pitch, velocity, gain} to a fixed 64-entry queue. After the voice loop, trigger a one-shot from the release table, with gain × min(1, held / 0.3 s). Never trigger from inside the voice iteration. | M | bank has release zones |
| **Legato** (mono tracks) | A note starting < 30 ms before the previous one ends: the new voice starts at `attackSkip` (30–80 ms into the zone) with a 40 ms equal-power crossfade, or with `portamentoSeconds` it glides the old voice (reuses `glide`, `:578-587`). Overlapping notes = slur, the convention the 808 glide already uses. | S–M | `mono = 1` |
| **Vibrato LFO** | Per voice: phase, rate (±3 % seeded), depth ramping in after the delay, optional tremolo 0.5 dB, multiplied into `voiceBend` (`:1237`) | S | `vibratoCents > 0` or a note curve |
| **Per-note bend curves** | `lg_note_curves` (B4) | M | curve count > 0 |
| **Sustain pedal (sequenced)** | Domain extends durations (as 58 A8); live CC64 exists (`:693-695`) | S | — |
| **Soft pedal** | Domain: velocity × 0.8 → softer layer and darker A2 tone | S | — |
| **Hermite interpolation** | 4-point read in `sampleFrame` (`:135-139`) for v3 banks | S | v3 flag |
| **Per-zone tune / gain** | Applied at trigger (`tuneCents`, `gainDB` in `LGSampleZone3`) | S | v3 |
| **Choke fade** | `retire` → `fadeOut(chokeFadeMs)` for kit pads | S | expression |
| **Sympathetic resonance / pedal noise** | Only if a source has pedal-down samples (a full pack can carry them as a `pedal` layer); no synthetic model in 59 | — | unknown per source |
| **Stereo samples** | Out of scope (mono buses) | L | defer |

The voice cap stays at 64: release samples and legato add voices, so the 58 steal order (releasing first) and the stress test decide. Raising it would risk changing goldens that steal.

## A7. Build pipeline on Linux

**Layout**

| Path | Contents |
|---|---|
| `scripts/instruments/build.py` | CLI: `fetch`, `core`, `pack`, `catalog`, `verify`, `report` (Python 3.11+ stdlib only, like `prepare_factory_instruments.py`) |
| `scripts/instruments/{sources,sfz,folder,zones,loudness,encode,manifest,packs}.py` | Library modules |
| `scripts/instruments/recipes/<id>.toml` | One recipe per instrument (`tomllib`) |
| `scripts/instruments/sources.lock.json` | Per collection: url, version/commit, archive sha256 and size, licence URL and licence-text sha256, per-file sha256 written on the first fetch |
| `Tools/InstrumentLab/lgs_lab.cpp` | C++ DSP, links `GrillaKernel.cpp` (built by the script with the `test_audio.sh` flags): K-weighted loudness, f0/tune, loop search, seam metrics, preview and contract renders through the kernel |
| `Resources/Instruments/` | Core `<id>.m4a`, `<id>.json`, `previews/<id>.m4a`, `LICENSES/<collection>.txt`; folder reference in `project.yml` (as `FactoryInstruments`, `project.yml:25-29`) |
| `Resources/{en,ru}.lproj/Instruments.strings` | Generated instrument and pad names (its own table, so it never conflicts with `Localizable.strings`) |
| `Packs/<packID>/` (staging, outside the app bundle) | `pack.json`, `<id>.flac`, `<id>.json`, `LICENSES/`, `Manifest.json` for `ba-package` |

**Steps per instrument** (recipe → artefacts)

1. **Fetch and cache** (`fetch`): downloads into `${XDG_CACHE_HOME:-~/.cache}/la-grilla/instrument-sources/<collection>/<version>/`. Paths inside any git worktree are refused (reuse `external_path` from `scripts/benchmark_human_voice.py`). Archives are verified against `sources.lock.json` before extraction, extracted into a fresh empty folder with path-traversal checks, never executed, and processed by Python with `-I`.
2. **Licence gate:** `CC0-1.0` (or verified public domain) per collection **and** per file where the source mixes licences. CC BY / NC / SA / GPL is refused (BUILD58 §2). The decision and evidence go into the manifest.
3. **Parse:**
   - SFZ: `<control> <global> <master> <group> <region>`, `#define`/`#include`; `sample`, `key`, `lokey`/`hikey`, `pitch_keycenter`, `lovel`/`hivel`, `seq_length`/`seq_position` and `lorand`/`hirand` (→ variants), `trigger=release` (→ `kind = 1`), `loop_mode`/`loop_start`/`loop_end`, `offset`/`end`, `tune`/`transpose`/`volume`, `group`/`off_by` (→ choke groups), `ampeg_release` (→ `releaseSeconds`). Unsupported opcodes appear in the report.
   - Folders: a recipe regex maps file names to (pitch, layer, rr, kind).
4. **Pick zones:**
   - Core: `zoneStep` 2 (hero) or 3 semitones; `layers` = source dynamics → tops; `rr` ≤ 2.
   - Full: every note, every layer, every RR, release zones.
   - Guitars take the lowest-fret string per note (as 58 does).
5. **Trim, loop, tune:**
   - Start at the −50 dBFS onset minus 2 ms; 30 ms end fade; per-register length policy (core only).
   - Loops: use source loop points, or search on the stable sustain (normalized cross-correlation of 1,024-frame windows, length ≥ 0.5 s, ≥ 1,024 frames from both ends, the kernel rule `GrillaKernel.cpp:879`) and bake an 80 ms equal-power crossfade. **The seam is re-validated on the AAC-decoded PCM.**
   - f0 per zone (YIN on the sustain); |error| > 3 cents → `tuneCents`.
6. **Normalize loudness:** one gain per instrument preserves layer dynamics. The middle layer's centre note at velocity 100, rendered through the kernel, hits the catalog reference (piano-v2 C4 at velocity 100) within **±1.0 dB** (kits ±1.5 dB on a reference beat). Zone-to-zone unevenness is smoothed with `gainDB` ≤ ±3 dB. Peak ≤ −0.3 dBFS in PCM.
7. **Encode:**
   - Core: one AAC-LC stream per instrument, `ffmpeg -c:a aac -b:a 128k` (96k for looped and percussion), with `+bitexact` and the 2,048-frame gaps (as `prepare_factory_instruments.py:241-260`). Priming is read by ffprobe; the round trip is checked per zone (error ≤ −20 dB, as 58).
   - Full: `ffmpeg -c:a flac -compression_level 8 -bitexact`, one FLAC per instrument (concatenated zones; no gaps needed, lossless).
8. **Manifest per instrument** (`<id>.json`, format `LGS3`): id, file, codec, encoder version, rate, priming, frames, bytes, `sha256` (file), `pcmSha256` (pre-encode PCM; for FLAC also the exact decoded PCM), source {collection, url, version, licence, credit}, `files` [{path, sha256}] of every source file used, recipe hash, level {referenceLUFS, measuredLUFS, offsetDB}, digest per zone {peakDB, rmsDB, tuneCents, seamDB, errorDB}, zones [{pitch, top, variant, kind, start, frames, loopStart, loopEnd, tuneCents, gainDB, file, sha256}].
9. **Catalog and strings:** `build.py catalog` writes `InstrumentCatalog+Generated.swift` and `Instruments.strings`.
10. **Packs:** `build.py pack <packID>` writes `pack.json` {id, version, minAppBuild, instruments, files [{path, bytes, sha256, pcmSha256}], licences, downloadBytes, installBytes} and the `ba-package` `Manifest.json` (`assetPackID`, `downloadPolicy: {"onDemand": {}}`, `fileSelectors: [{"directory": "packs/<packID>"}]`, `platforms`). Paths are prefixed `packs/<packID>/` because Background Assets merges all packs into one namespace. The `.aar` is produced by `xcrun ba-package Manifest.json -o <packID>.aar` on the macOS CI runner, or with Apple's "Managed Background Assets Developer Tools for Linux" if they are confirmed available (App Store Connect Help mentions them; not verified).

**Deterministic rebuild check:** `build.py verify --rebuild <id|all> --cache <dir>` rebuilds from the cache.

- `pcmSha256` must match **exactly** (it depends only on sources, the recipe and the pinned ffmpeg/swr).
- File `sha256` must match exactly when `encoder` equals the recorded version (pin the Linux image/ffmpeg build). Otherwise the check reports "encoder drift" and compares decoded digests within ±0.2 dB.
- FLAC packs: decoded PCM must be byte-exact.

**Size report** (`build.py report`): per instrument and family, disk/RAM/download/install, against the per-tier caps and the totals (core ≤ 130 MB, IPA estimate ≤ 160/200 MB, pack ≤ 2 GB); top 10 largest; delta against `origin/HEAD`. It fails on any cap.

**CI without re-downloading:** `build.py verify` (default) needs no sources:

- file sha256 and bytes against the manifests;
- generated catalog current;
- licences present;
- zone rules (the `StudioSoundPCM.validate` rules in Python);
- budgets;
- range coverage;
- if `ffmpeg` exists, decode each core `.m4a` and recompute digests; with `--render`, contract renders through `lgs_lab`.

It runs on the Linux job and on macOS (`ios.yml`). Full source rebuilds run in a manual `instruments-rebuild.yml` with `actions/cache` keyed on `sources.lock.json`.

**Repository size:** the repo is 324 MB and already commits IPAs (`Builds/`, 120 MB). Core audio (≤ 135 MB) is committed **without LFS**: CI checks out on every push and LFS bandwidth quotas would be exhausted. Churn stays bounded by the sound-freeze rule and a CI churn gate (≤ 40 MB of changed instrument files per PR unless labelled). **Full packs are never committed**: they live in the cache, App Store Connect and CI artefacts.

## A8. Downloads: packs, transport, state machine

**Pack catalog (domain, `SoundPacks.swift`)**

```swift
public struct SoundPack: Codable, Equatable, Sendable, Identifiable {
    public let id: String            // "keys-full", "drums-full", "orchestra-full", …
    public let version: Int          // = AssetPack.version
    public let titleKey: String
    public let instruments: [String] // catalog ids
    public let downloadBytes: Int64, installBytes: Int64
    public let manifestSha256: String     // sha256 of pack.json for the versions this build knows
    public let minAppBuild: Int
}
public enum PackState: Equatable, Sendable {
    case available, waitingForNetwork(reason: NetworkWait), needsStorage(bytes: Int64), queued
    case downloading(fraction: Double), paused, verifying(fraction: Double), installing(fraction: Double)
    case installed(version: Int), updateAvailable(installed: Int, latest: Int), damaged
    case failed(PackFailure, retryable: Bool), removing
}
public protocol PackSource: Sendable {
    var supportsPause: Bool { get }              // URLSession yes, Apple no (cancel + restart)
    var controlsCellular: Bool { get }           // URLSession yes, Apple: system-managed
    func remotePacks() async throws -> [RemotePack]                       // id, version, downloadBytes
    func localVersion(_ id: String) async -> Int?
    func download(_ id: String) -> AsyncThrowingStream<PackTransfer, Error> // .began .progress(Double) .paused .finished(PackFiles)
    func pause(_ id: String) async; func cancel(_ id: String) async
    func remove(_ id: String) async throws
    func files(_ id: String) throws -> PackFiles                           // relative path → URL / FileDescriptor
}
public struct PackMachine { … }  // pure state machine: (state, event) → (state, effects); tested on Linux
```

**Implementations**

- **`AppleAssetPackSource`** (app target; BackgroundAssets, iOS 26):
  - `remotePacks` → `AssetPackManager.shared.allAssetPacks` / `assetPack(withID:)` (`downloadSize`, `version`, `userInfo`);
  - `download` → `ensureLocalAvailability(of:)` plus `statusUpdates(forAssetPackWithID:)` (`.began`, `.paused`, `.downloading(_, Progress)`, `.finished`, `.failed`);
  - `cancel` → `Progress.cancel()`;
  - `remove` → `remove(assetPackWithID:)`;
  - updates → `checkForUpdates()` and `status(relativeTo:)` (`.updateAvailable`, `.outOfDate`, `.obsolete`), `localVersion(ofAssetPackWithID:)`;
  - files → `descriptor(for:searchingInAssetPackWithID:)` / `url(for:)`.
  - The downloader extension target adopts **`StoreDownloaderExtension`** (StoreKit), which Apple requires when using `AssetPackManager` ("a programmer error" otherwise). Info.plist: `BAAppGroupID`, `BAHasManagedAssetPacks = YES`, `BAUsesAppleHosting = YES`; one App Group shared by the app and the extension. All packs use the `onDemand` policy.
- **`URLSessionPackSource`** (self-hosting option the analyst is comparing): background `URLSession`, resume data for real pause, `allowsExpensiveNetworkAccess`/`allowsConstrainedNetworkAccess` for cellular, HTTPS + per-file sha256.
- **`LocalFolderPackSource`** (tests and DEBUG `--pack-source=fixture`): serves a generated fixture pack (2 instruments, ≈ 2 MB FLAC) from disk with scripted progress, delays, failures, pauses and "purges".

**State machine** (`PackMachine`, the single owner of `PackState`)

| From | Event | To | Effect |
|---|---|---|---|
| available / failed(retryable) / damaged / updateAvailable | user Download | needsStorage *or* waitingForNetwork *or* queued | storage check: `volumeAvailableCapacityForImportantUsage` ≥ download + install + 500 MB; network check (`NWPathMonitor`): cellular or constrained + pack > 200 MB or setting "cellular off" → ask |
| needsStorage | space freed / user retry | queued | — |
| waitingForNetwork | Wi-Fi / user "Use cellular" | queued | — |
| queued | slot free (1 active download at a time) | downloading(0) | `source.download` |
| downloading | progress p | downloading(p) | UI |
| downloading | `.paused` (system) or user Pause | paused | URLSession: pause with resume data; Apple: user Pause = cancel, then queued on resume (no pause API) |
| paused | resume | queued | — |
| downloading | `.finished` | verifying(0) | sha256 of every FLAC against `pack.json`; `pack.json` sha256 against the catalog (known versions) or transport trust + internal hashes (newer versions with `minAppBuild ≤ build`) |
| verifying | all ok | installing(0) | `PackInstaller`: decode FLAC → `.lgs3` (`lg_pack_decode`), per instrument, resumable with done-markers; `pcmSha256` exact |
| verifying / installing | mismatch | failed(.integrity, retryable) | delete partial files; remove the pack |
| installing | done | installed(v) | write `installed.json`; remove the transport archive (Apple `remove(assetPackWithID:)`; we keep the cache); resolver re-runs |
| any active | `.failed(e)` | failed(e, retryable: network/timeout yes, storage → needsStorage) | exponential backoff 30 s → 10 min for automatic retries in the foreground |
| any active | user Cancel | available | `source.cancel`; delete partials |
| installed | server version > installed | updateAvailable | badge; the old version keeps playing until the new one installs |
| installed | launch reconcile: files missing / header bad / size mismatch | damaged | songs fall back to core; "Repair" |
| installed | user Remove | removing → available | resubmit open song on core; wait for zero kernel references; delete the cache |

**Integrity:**

- Catalog-known `pack.json` sha256;
- per-file sha256 before decode;
- exact `pcmSha256` after decode;
- at launch, a cheap check (sizes, headers, `installed.json`);
- at bank load, header plus zone-table bounds checks (refuse rather than read out of bounds).

**Pause and cancel:** Apple exposes cancel (`Progress.cancel()`) and system pauses, but no explicit pause call, so `supportsPause = false` and the UI shows Cancel. Forum reports say repeated cancellations fail on iOS 26.0–26.3; the machine therefore treats a cancel that does not land as "still downloading" and offers Cancel again.

**Cellular vs Wi-Fi:** the app asks before starting a large pack on cellular. With Apple hosting the transfer itself is system-managed (whether it honours a Wi-Fi-only preference is **unknown**; verify). URLSession enforces it.

**Delete / offload:** the per-pack Remove action frees the cache. "Storage" in Settings shows packs and the core decoded cache. Removing a pack never touches projects.

**When iOS purges a pack:** Apple states the system does not remove asset packs while the app is installed, and our installed copy is our own `.lgs3` cache anyway. Device restore (excluded from backup) or app offload/reinstall can still leave it missing, so launch reconcile marks it `damaged` / `available`. Songs fall back to core with the "Full version available" notice, and nothing breaks.

**Background completion:**

- Apple-managed downloads continue in the background through the extension.
- On launch or foreground, the reconciler finds `downloaded` packs not yet installed and runs the installer.
- A `BGProcessingTask` (`com.lagrilla.pack-install`) decodes while backgrounded when the system allows.
- Decoding is resumable per instrument.
- A local notification "Grand piano is ready" (if the user allowed notifications) is optional.

**CI without App Store Connect**

- Unit tests (Linux, `swift test`): `PackMachineTests` cover every transition; `PackInstallerTests` use `LocalFolderPackSource` with a fixture FLAC pack (`lg_pack_decode` through AudioDSP) for sha mismatch, resume after kill, purge and remove-while-playing.
- UI tests: `--pack-source=fixture` for download → progress → install → tier badge → export notice → remove.
- macOS CI runs `xcrun ba-package` on the fixture manifest to validate the format.
- `xcrun ba-serve --host … <pack>.aar` (local mock server with your own TLS CA, plus **Settings → Developer → Background Assets Testing → Development Overrides → URL Override**) is a **manual device check**: it needs a trusted certificate profile and a device in Developer Mode.

**Owner's App Store Connect steps**

1. Register an App Group (e.g. `group.<bundle-id>.packs`) and enable it for the app and the new downloader extension; regenerate provisioning profiles. Step 0 adds the target to `project.yml`.
2. Confirm the Info.plist keys (`BAAppGroupID`, `BAHasManagedAssetPacks`, `BAUsesAppleHosting`) and that no other BA keys are present (Apple's rule for Apple hosting).
3. In App Store Connect → the app → asset packs: upload each `.aar` with Transporter, `altool`, iTMSTransporter (also on Linux) or the App Store Connect API. Wait for processing.
4. Test in TestFlight. Apple-hosted packs only download in TestFlight or App Store builds; Xcode runs use `ba-serve`.
5. Submit the packs for review with build 59.
6. Watch the limits: **200 GB total, 200 packs per app**.
7. For local testing on a device: create a root CA, install and trust the profile, enable Developer Mode, run `xcrun ba-serve`, set the URL override.
8. App Privacy: no new data collected (downloads from Apple). Update the privacy audit line.

## A9. Library tests

**Kernel** (`scripts/test_audio.sh`):

- `sampler_v3_test` (alloc/seal, in-place PCM, layer fallback, kit exact-pad rule, tune/gain, Hermite only with the flag);
- `release_samples_test`;
- `expression_test` (vibrato depth/rate ±3 %, legato crossfade without a click, portamento);
- `kit_choke_test` (25 ms fade);
- `note_curves_test`;
- `stream_test`, `stream_underrun_test`;
- extended `render_stress_test` (0 allocations; ≤ 64 voices; 48 streams);
- `sound_contract_test` (all-zero new API = bit-identical).

**Per-instrument contract** (`build.py verify --render` with `lgs_lab`; `Tests/instrument_contract_test.cpp` tests the metric code on a synthetic bank):

1. **Range coverage:** every pitch in `range` has a zone ≤ ⌈zoneStep/2⌉ + 1 semitones away in every layer (static).
2. **No clipping:** a velocity-127 triad (kits: each pad at 127) peaks ≤ −1 dBFS at fader 0.
3. **Level:** centre note at velocity 100 within ±1.0 dB of the reference (kits ±1.5 dB); full vs core ±1.0 dB.
4. **Layers:** RMS rises ≥ 2 dB per layer; spectral centroid rises.
5. **Tuning:** f0 within ±5 cents after `tuneCents` (as `sampler_pitch_test`).
6. **Loop clicks:** in a 6 s hold, the >6 kHz burst at the seam ≤ +6 dB over the median and |Δx| at the seam ≤ 3× the local median.
7. **Tails** end below −60 dB; |DC| < 1e-3; noise before the attack ≤ −60 dBFS.
8. **RR variants:** correlation < 0.98, loudness within ±1 dB.
9. **Kits:** mapped pads complete, hats choke-grouped.
10. **Determinism:** two renders identical.

**Domain** (`swift test`):

- `InstrumentCatalogTests`: generated table ≡ manifests; ids valid and unique; strings present; budgets; legacy values for `piano-v2`/`steel-guitar`.
- `InstrumentResolverTests`: full/core/fallback, memory guard, pack removed.
- `KitRoutingTests`: own pads, missing pads.
- `InstrumentClaudeTests`: primer line, repairs, offline genre table.
- `Build59CompatibilityTests`: 57 and 58 goldens, JSON without new keys, remix link v1 byte-identical without expression.
- `ExportTierTests`: receipt tiers, notice decisions.

**App QA:** `AudioRuntimeQA --audio-runtime-studio-sounds` extended. Every core bank decodes on device to its manifest frames and digests within ±0.2 dB (AudioToolbox vs ffmpeg). A streamed fixture pack plays with 0 underruns.

## A10. UI data for the designer

| Screen | Data per item |
|---|---|
| **Browser** (replaces the flat list in `SoundBankView.swift`/`TrackSoundPicker.swift`) | Families with counts (`InstrumentFamily`); per instrument: localized name, family, artwork (family icon fallback), tags; badges: "Recording · 3 layers · RR · 1.4 MB", "Light" / "Full" / "Full · downloading 42 %" / "Download to play"; range (note names); articulations (release, legato, vibrato); good-for genres; favourite (`Favorites`, `SoundIndex.swift:68-78`); recent; preview clip; loading state ("Preparing…", "On next bar"); licence credit ("VCSL · CC0"). Search: `SoundIndex` RU/EN over the generated tags. Sort: family, A–Z, "for this genre". |
| **Kits** | Kit list (recorded vs synth), pad labels per kit, layers × RR, choke info, "own pad" marks |
| **Packs** (new `SoundPacksView`, reachable from the browser and Settings › Storage) | Pack title, instrument count and list, download size, installed size, version, state (A8 table) with progress fraction, paused, failed reason + Retry, update available, Remove; storage used (packs + core cache), free space; cellular setting |
| **Song** | "N instruments use the light version — Download full (X MB)"; per-track tier chip in the mixer/track header |
| **Export sheet** | Light-tier notice, [Download full] [Wait] [Export anyway] |

Accessibility IDs: `sound-bank.family.<family>`, `sound-bank.row.<id>`, `sound-bank.preview.<id>`, `sound-bank.tier.<id>`, `packs.row.<packID>`, `packs.download.<packID>`, `packs.cancel.<packID>`, `packs.remove.<packID>`, `export.tier-notice`, `export.wait`, `export.anyway`.

---

# B. Voice→MIDI v2

## B1. Pipeline

```text
mic (LiveMicrophone tap, 48 kHz) ──► VoicePCMSink (CAF, as today) ──► project source asset
          │
          └─► lg_voice_push (worker) ─ resample 48→16 kHz (exact ÷3; 44.1→16 polyphase)
                 ├─ YIN difference (1,024-sample window, hop 160 = 10 ms) → pYIN candidate probabilities
                 ├─ STFT 512 / hop 80 (5 ms) → log spectral flux + energy → onsets
                 ├─ features per frame: RMS, centroid, low (<150 Hz) / high (>5 kHz) ratios, flatness, ZCR
                 └─ CQT chroma (instrument mode)
             lg_voice_finish → fixed-lag HMM Viterbi (pitch track + voicing)
                 ▼
Swift (domain): segmentation → notes + NoteExpression (bend points, vibrato) → velocity → key/tempo
               → snapping → NoteEvents | DrumTake ("Beatbox") | ChordEvents
```

**Split:** frame-level DSP in C++ (`AudioDSP/VoiceDSP.cpp`, header `GrillaVoice.h`) for speed and reuse by the live mode; musical decisions in Swift. Both run on Linux. No FoundationModels. **CoreML is not used.** A CoreML Basic Pitch path would be iOS-only and untestable on Linux, so it is rejected for 59 (flagged as a possible later fast path, parity-tested on macOS only).

**f0: pYIN with HMM smoothing (portable, no NN).**

- YIN thresholds are drawn from a Beta prior (mean 0.15) to give multiple candidates with probabilities.
- The HMM has 315 pitch states (20-cent bins, 55 Hz–2.09 kHz) × voiced/unvoiced, a triangular pitch-jump prior of ±25 bins per 10 ms, and a voicing switch of 0.01.
- Viterbi uses banded transitions: ≈ 3.2 M ops per audio-second (≈ 0.4 s for 120 s on A13).
- **Fixed-lag decoding (1 s)** keeps memory bounded (backpointer ring 100 × 630 × int16) and lets analysis run while recording, so the result is ready ≤ 0.5 s after Stop.
- Whistle path: very low flatness and a single peak above 800 Hz → f0 from the interpolated FFT peak (YIN lag resolution is poor at 16 kHz there).

**Onsets:** SuperFlux-style log-filtered spectral flux plus an energy rise, adaptive median threshold, ≥ 60 ms apart. An energy dip ≥ 6 dB inside a voiced run also splits it ("ta-ta-ta", repeated notes; the current analyzer merges them, `VoiceAnalyzer.swift:74-86`).

**Segmentation:** a note boundary is (a) an onset, (b) an unvoiced gap > 40 ms, or (c) a pitch departure > 70 cents from the running median for > 50 ms that is not a slide (slope test). A note's pitch is the median of its stable middle, excluding a 30–50 ms scoop and the last 30 ms. Slurred transitions with no onset become **overlapping notes**, which the kernel plays legato (A6). Consonant-separated notes get gaps and re-attack.

**Expression:**

- Residual cents relative to the note pitch are computed on the stable part; vibrato is detected in the 4–8 Hz band (prominence, extent 20–150 cents) and stored as parameters (rate, depth, delay), then subtracted.
- The rest is simplified with Douglas–Peucker (8-cent tolerance, ≤ 16 points per note) into bend points.
- Velocity: peak of the 50 ms RMS in the first 150 ms (dB), mapped from the take's 10th–95th percentile to velocity 36–118; the kernel's γ curve does the rest.

**Long takes:** 60–120 s analysed incrementally. This needs `VoiceCapturePlan.maximumDuration` 30 → 120 (`VoiceCapturePlan.swift:12`), the controller (`VoiceCaptureController.swift:43`, `:165`) and the analyzer limit (`VoiceAnalyzer.swift:23`), and **`AudioAssetRecord.validate` 30.25 s → 120.25 s** (`AudioAssets.swift:13`; the 120 s audio takes need this too). A 120 s source is 23 MB as Float32 CAF (≤ 32 MB cap).

## B2. Note expression data and kernel curves

- **Domain:** `NoteEvent.expression: NoteExpression?` (new `NoteExpression.swift`): `bend: [BendPoint]?` (tick offset from note start, cents ±2,400, ≤ 16), `vibrato: Vibrato?` (rate 3–9 Hz, depth 0–200 cents, delay ticks). `nil` = absent key, so goldens are unchanged.
  - `CompiledNote.expression` carries it through `PlaybackFeel` (structs copy fields, `PlaybackFeel.swift:166-168`). `CompiledNote` equality then triggers a resubmit on a bend edit.
  - Edits: transpose and humanize keep the expression; trimming crops points; "Clear expression" action.
  - Bend policy: from the catalog `bendPolicy`, so humming onto a piano keeps the data but does not wobble.
- **Kernel:** `lg_note_curves(k, curves, count, points, n, revision)` is staged like `lg_mix_snapshot_for_revision` (triple slot, CAS, adopted when the revision equals the adopted music revision). Curves are keyed by **(track, tick, pitch)** of the final performed notes, built *after* `PlaybackFeel` (`AudioController.swift:588-594`, `OfflineRenderer.swift:59-60`), and found at trigger by binary search (RT-safe).
  - A note started mid-way (`resetCursor`, `GrillaKernel.cpp:710`) offsets its curve time.
  - Limits: 4,096 curves, 65,536 points per slot (≈ 1 MB × 3).
  - Count 0 = bit-identical. The `LGNote` ABI is unchanged.
- **MIDI export:** monophonic tracks get channel pitch bend (RPN range ±12); polyphonic tracks with expression get MPE. Classic files are unchanged.
- **Remix links:** a note row stays 4 ints unless it has expression, in which case the row is longer and the link `version` becomes 2. Classic links stay v1 byte-identical. If the link would exceed 3,000 characters, expression is dropped with a notice (`RemixLink.swift:20-22`).

## B3. Key, tempo, snapping

- **Key:** Krumhansl–Kessler / Albrecht profiles on a duration-weighted pitch-class histogram (plus chroma in instrument mode), with `ScaleCatalog` modes; top 3 with a margin. "Set song key" is offered only for a song without chords; otherwise the project key and scale are used (including handpan `PitchSet`).
- **Tempo:** captures over the song use its tempo (the plan is tempo-locked). A **free take** (no beat) estimates tempo from an onset-strength tempogram (60–180 BPM, octave preference 80–140) plus DP beat tracking, and offers to set the project tempo ("Hum a song from scratch").
- **Snapping options:**
  - Rhythm: Original / Soft 50 % / 1/16 / 1/8 / 1/8 triplet / song swing.
  - Pitch: Semitone / Key or scale / Chord tones (long notes onto chords that exist).
  - Expression: Keep bends & vibrato / Vibrato only / Flat.
  - Timing offset stays. This replaces `VoiceToMIDIView.swift:99`.

## B4. Modes

| Mode | Output | Method |
|---|---|---|
| **Melody** (sing / hum / whistle) | Notes + expression on any melodic instrument | B1 |
| **Beatbox** | `DrumTake(label: "Beatbox")` on the drum track (55 take model, `Model.swift:272-284`; timing via `TakeTiming`) | Onsets (lower threshold) + 40–60 ms features (low ratio, centroid, flatness, high ratio, ZCR, decay) → kick (pad 0), snare (1), closed hat (2), open hat (3, long decay); optional rim (5). Rule-based default plus **per-user calibration** (3 hits each → nearest centroid on z-scored features, stored in `UserDefaults`). Velocity from onset loudness. |
| **Chords / instrument** (guitar, piano into the mic) | `ChordEvent`s on the chord track (+ bass note → slash chord); a lower-confidence note draft | Non-NN fallback, **always shipped**: beat-synchronous CQT chroma (tempo-locked), templates maj/min/7/maj7/m7/sus/dim/N, HMM self-transition 0.9, Viterbi; bass = lowest strong CQT peak; note draft via Klapuri-style iterative harmonic subtraction (≤ 4 voices) |

**Basic Pitch (Apache-2.0) C++ port: feasible, effort L (≈ 2–3 engineer-weeks), gated.**

- **Model:** <20 k parameters, harmonic-stacked CQT front end (3 bins/semitone, 22.05 kHz, hop 256 ≈ 86 fps), a few Conv2D + BN + ReLU layers, three heads (onset 88, note 88, contour 264).
- **Port plan:** an offline script (`scripts/voice/export_basic_pitch.py`, run outside the repo with the reference package) exports **the CQT kernels and downsampling filter as arrays**, plus conv/BN weights, into `BasicPitchWeights.inc` (≈ 0.5–1 MB). The C++ side then never re-derives the TF CQT, which removes the main numeric risk.
- **Goldens:** reference posteriorgrams for 10 CC0/synthetic clips quantized to uint8 (`Tests/Fixtures/basic_pitch/`). C++ must match within 2/255 on 99.9 % of cells, with identical note lists after post-processing (onset 0.5, frame 0.3, min 11 frames).
- **CPU:** tens of MFLOPs per audio-second, well under 1 % of real time on A13.
- **Gate:** go/no-go on day 5 (CQT + first conv layer matching). If no-go, the non-NN path ships alone. Licence: Apache-2.0 text and NOTICE in Acknowledgements; not a sound, so the CC0 rule does not apply.

## B5. Live voice → instrument (beta toggle "Hear the instrument while I sing")

- **Path:** mic tap → `lg_input_push` (callback-safe ring, `GrillaInput.h:63-74`) → worker at a 4 ms cadence → **causal** YIN at 16 kHz (512 window, hop 64) + hysteresis onsets → note on/off + MPE bend → `lg_midi_push` (`GrillaMIDI.h:22`) on a virtual connection bound to the target track (`lg_mpe` on, ±48 st member channels, `GrillaKernel.cpp:673-677`).
- **Pitch-follow:** start the note at the first confident estimate, then bend to the stable pitch.
- **Latency budget (p95, 256-frame I/O at 48 kHz):** input 5–10 ms + worker ≤ 4 + half window 16 + confirmation 8–12 + next render block ≤ 5.3 + output 5–10 → **≈ 45–60 ms**. Good for sustained sounds (strings, pads, winds, leads), late-feeling for plucks.
- **Bluetooth** adds 150–250 ms: disabled with a hint, reusing `AudioRouteAdvice`. Wired or built-in headphones are required (bleed).
- **The recorded result is still made by the offline v2 analysis** of the source audio. The live events are only for monitoring.

## B6. Accuracy tests on Linux

- **Corpus generator:** a test-only C++ target `Packages/MusicDomain/Sources/VoiceCorpus/` (`GrillaVoiceCorpus.h`, not a product, so it never ships). It is used by the C++ tests and, as a test dependency, by Swift tests. Clips are deterministic per seed.
  - **Sung:** LF glottal source with jitter/shimmer → formant filters (a/o/i/u, transitions), vibrato 5–6.5 Hz / 20–100 cents with delayed onset, aspiration noise −25 dB, consonant onsets (/t/ burst, /m/ murmur, /s/), repeated notes split by consonants, slides 100–300 ms, scoops −50…−150 cents.
  - **Hum:** low-passed. **Whistle:** near-sine 0.8–3 kHz.
  - **Beatbox:** kick 150→50 Hz sweep + click; snare band-passed noise + 200 Hz tone; hats >6 kHz noise 30–60 ms; open hat 250 ms.
  - **Polyphonic:** chord progressions and voicings (`HarmonyLab`) rendered **through our kernel** with `Resources/FactoryInstruments/piano.lgpcm` and `nylon-guitar.lgpcm` (LGS1, decodable on Linux), truth = compiled notes.
  - **Conditions:** SNR 30/20/10 dB pink noise, room reverb (our convolution IRs), −30…−6 dBFS, 100 Hz high-pass, **beat bleed** (the song's beat at −20 dB).
- **Metrics:** mir_eval-equivalent, in C++ (`voice_metrics.hpp`), one-to-one maximum matching as in `VOICE_HUMAN_BASELINE.md`:
  - note F1 (onset ±50 ms, pitch ±50 cents), with offsets (max(50 ms, 20 %)), onset-only F1;
  - raw pitch accuracy, voicing recall and false alarm, octave errors;
  - vibrato detection F1 with rate/depth error; slide RMS cents;
  - beatbox class accuracy (confusion matrix) and onset F1;
  - chord accuracy (majmin, per beat); polyphonic note F1.
  - Results are written to `GRILLA_VOICE_METRICS` (already wired in `ios.yml:47`).
- **CI thresholds:**

| Set | Threshold |
|---|---|
| Melody clean | note F1 ≥ 0.95, RPA ≥ 0.98, octave errors ≤ 0.5 % |
| Repeated notes | split recall ≥ 0.95 |
| Vibrato / slides | note F1 ≥ 0.90; vibrato found ≥ 0.90 when depth ≥ 30 cents; rate error ≤ 0.5 Hz; depth error ≤ 15 cents; slide RMS ≤ 25 cents |
| 20 dB SNR + reverb + bleed | note F1 ≥ 0.85 (10 dB: ≥ 0.70) |
| Beatbox | class accuracy ≥ 0.95 clean, ≥ 0.90 at 20 dB; onset F1 ≥ 0.95 |
| Chords (piano/guitar renders) | majmin ≥ 0.85 |
| Basic Pitch (if go) | onset F1 ≥ 0.80 on our renders; posteriorgram parity as above |
| Regression | v2 ≥ v1 on every metric of the same corpus |
| Speed | 120 s analysed in ≤ 2 s on Linux CI; on iPhone 11 result ≤ 0.5 s after Stop (device check) |

- **Human benchmark (manual, not CI):** Vocadito dev 1–8 onset+pitch F1 **≥ 0.68** vs A1 (baseline 0.60, annotators 0.72). Then **one** declared run on the reserved holdout 9–16 at the end.
- **Out of beta when:** CI thresholds pass, the human benchmark is ≥ 0.68, and the owner's device checks pass (latency, bleed, AirPods refusal). Then remove `CapsuleLabel("BETA · MONO")` (`VoiceToMIDIView.swift:58`).

---

# C. Work split

## C1. Step 0 "contract" (one person, before the fork)

1. **Goldens first:** run the build-57 goldens unchanged. Add **`Fixtures/Build58Golden/`**: 58 songs with feel, studio mix and a synthetic LGS2 studio sound plus a strummed song; notes JSON and per-platform WAV sha (same harness as `SoundRealismCompatibilityTests.swift`).
2. **Kernel headers with no-op stubs** (`GrillaKernel.h`, new `GrillaStream.h`, `GrillaVoice.h`, `GrillaPack.h`):

```c
// 59 · LGS3: allocated by the kernel, filled in place, sealed before use. kind 0 note, 1 release.
typedef struct { int32_t pitch, velocityTop, variant, kind, offset, frames, residentFrames, loopStart, loopEnd;
                 float tuneCents, gainDB; int64_t fileOffset; } LGSampleZone3;
enum { LG_V3_RINGS_OUT = 1, LG_V3_HERMITE = 2, LG_V3_KIT = 4, LG_V3_STREAMED = 8 };
LGSampleBank *lg_sample_alloc_v3(int32_t rate, const LGSampleZone3 *zones, int32_t count, int32_t residentFrames,
                                 int32_t flags, int16_t **pcm);
int lg_sample_seal(LGSampleBank *bank);                 // validates and builds tables; submit refuses unsealed banks
int64_t lg_sample_bytes(const LGSampleBank *bank);
// Per-track expression; all-zero = bit-identical.
typedef struct { float vibratoRateHz, vibratoCents, vibratoDelaySeconds, tremoloDB, legatoSeconds,
                 attackSkipSeconds, portamentoSeconds, releaseGainDB, chokeFadeMs; int32_t mono; } LGTrackExpression;
int lg_track_expression(LGKernel *k, const LGTrackExpression *tracks, int count);
// Per-note curves keyed by (track, tick, pitch), adopted with music revision `revision`; count 0 clears.
typedef struct { int32_t track, tick, pitch, first, count; float vibratoRateHz, vibratoCents, vibratoDelaySeconds; } LGNoteCurve;
typedef struct { float seconds, cents, gainDB; } LGCurvePoint;
int lg_note_curves(LGKernel *k, const LGNoteCurve *curves, int count, const LGCurvePoint *points, int pointCount, int revision);
// GrillaStream.h
typedef struct LGStreamFile LGStreamFile;
LGStreamFile *lg_stream_open(const char *path); void lg_stream_close(LGStreamFile *file);
int lg_sample_attach_stream(LGSampleBank *bank, LGStreamFile *file);   // before seal; needs LG_V3_STREAMED
int lg_stream_config(LGKernel *k, int maxStreams, int ringFrames, int chunkFrames);  // 48, 32768, 8192
int lg_stream_start(LGKernel *k, int threaded);         // 1 live reader thread, 0 synchronous (offline)
typedef struct { uint64_t underruns, requests, bytesRead; uint32_t active, peak; float worstMarginMs; } LGStreamStats;
int lg_stream_stats(LGKernel *k, LGStreamStats *stats);
// GrillaPack.h — install-time FLAC → .lgs3 (control/background thread)
int lg_pack_decode(const char *flacPath, const char *zoneJSONPath, const char *outPath, int headMs, char pcmSha256Hex[65]);
// GrillaVoice.h — analyzer (worker thread) and live follower
typedef struct LGVoiceAnalyzer LGVoiceAnalyzer;
typedef struct { float time, f0, voicedProb, rms, flux, centroid, lowRatio, highRatio, flatness; } LGVoiceFrame;
LGVoiceAnalyzer *lg_voice_create(double inputRate, int mode, int maxSeconds);
int lg_voice_push(LGVoiceAnalyzer *a, const float *mono, int frames);
int lg_voice_finish(LGVoiceAnalyzer *a);
int lg_voice_frames(LGVoiceAnalyzer *a, LGVoiceFrame *out, int capacity);
int lg_voice_onsets(LGVoiceAnalyzer *a, float *times, float *strengths, int capacity);
int lg_voice_chroma(LGVoiceAnalyzer *a, float *out12, int capacity);
void lg_voice_destroy(LGVoiceAnalyzer *a);
```

3. **Domain types** (new files with stubs):
   - `InstrumentCatalog.swift` (types + the two legacy entries; empty generated table), `InstrumentResolver.swift` (`InstrumentTier`, `InstrumentResolution`, `InstrumentAvailability`);
   - `SoundPacks.swift` (`SoundPack`, `PackState`, `PackSource`, `PackTransfer`, `PackMachine` signature), `NoteExpression.swift`;
   - `VoiceTranscription.swift` (`VoiceMode`, `TranscriptionOptions`, `TranscribedNote`, `BeatboxClass`);
   - fields `NoteEvent.expression`, `CompiledNote.expression`, `Track.studioKitOwnPads`, `RenderReceipt.tiers`, `BackingPlan.instruments`, with `validate` + `decodeIfPresent`.
4. **Call sites** (so groups never share these files later):
   - `p.applyExpression(to:k)` and `p.applyNoteCurves(to:k, notes:compiled, revision:next)` next to `applyFeel` (`AudioController.swift:607`, `:650`; `OfflineRenderer.swift:82`);
   - the routes token in the early return (`AudioController.swift:589`);
   - `MIDIExtras.events(project, notes, range)` hook in `Compiler.data` (`Compiler.swift:100-108`) with empty `MIDIProgramExport.swift` (C) and `MIDIBendExport.swift` (F).
5. **Build plumbing:**
   - `Package.swift`: `VoiceCorpus` test-only target;
   - `scripts/test_audio.sh`: every new test name with `int main(){}` placeholders;
   - `project.yml`: `Resources/Instruments` folder reference, the downloader extension target skeleton, App Group placeholder, Info.plist BA keys behind a build setting until the owner registers the group;
   - BGTask identifier.
6. **Strings:** all RU/EN keys from the designer for the browser, families, badges, tiers, pack states, export notice, voice modes and snapping in `Localizable.strings`; empty `Instruments.strings` tables.

## C2. Groups (exclusive files)

| Group | Work | Owns |
|---|---|---|
| **A Kernel sampler & expression** | A3 v3 alloc/seal, A5 kit seal rule, A6, B2 curves | `GrillaKernel.cpp`, `GrillaKernel.h`, new `InstrumentKernel.swift` (Swift wrappers); `Tests/sampler_v3_test.cpp`, `release_samples_test.cpp`, `expression_test.cpp`, `kit_choke_test.cpp`, `note_curves_test.cpp`, `render_stress_test.cpp`, `sound_contract_test.cpp`, `velocity_layers_test.cpp` |
| **S Streaming & pack decode** | A4, `lg_pack_decode` | new `AudioDSP/StreamEngine.hpp/.cpp`, `include/GrillaStream.h`, `include/GrillaPack.h`, `PackDecode.cpp`, `ThirdParty/dr_flac.h`; `Tests/stream_test.cpp`, `stream_underrun_test.cpp`, `pack_decode_test.cpp`. The kernel hooks it needs (voice ↔ slot) are specified by S and **implemented by A** in `GrillaKernel.cpp`. |
| **B Pipeline & assets** | A7, previews, packs content | `scripts/instruments/**`, `Tools/InstrumentLab/**`, `Resources/Instruments/**`, `Resources/{en,ru}.lproj/Instruments.strings`, `InstrumentCatalog+Generated.swift`, `Tests/instrument_contract_test.cpp`, `.github/workflows/instruments*.yml`, `docs/SOUND_LIBRARY.md`. `scripts/prepare_factory_instruments.py` and `Resources/FactoryInstruments/*` stay untouched. |
| **C Catalog, resolver, Claude (domain)** | A1, A2 resolution, kits routing, Claude/offline/remix/MIDI program | `InstrumentCatalog.swift`, `InstrumentResolver.swift`, `InstrumentExpression.swift` (`applyExpression`), `StudioSound.swift`, `SampleAssets.swift`, `TrackFeel.swift`, `SoundIndex.swift`, `SoundRealism.swift`, `RemixLink.swift`, `ProjectMerge.swift`, `ClaudeTask.swift`, `ClaudeBacking.swift`, `BackingHints.swift`, `SongActions.swift`, `SongEditParser.swift`, `BeatMachine.swift`, `Backing.swift` (line 150 only), `MIDIProgramExport.swift`; tests `InstrumentCatalog`, `InstrumentResolver`, `KitRouting`, `InstrumentClaude`, `Build59Compatibility`, `ExportTier` |
| **D Library runtime & UI (app)** | A3 loader/LRU/progressive load, browser, kits UI, export notice | `AudioRuntime/StudioInstruments.swift`, new `InstrumentMemory.swift`, `FactoryInstruments.swift`, `AudioRuntimeQA.swift`, `App/Session.swift`, `App/LaGrillaApp.swift`, `Features/SoundBankView.swift`, `TrackSoundPicker.swift`, new `InstrumentBrowser.swift`, `BeatMachineView.swift`, `FactoryDrumKitPanel.swift`, `DrumLanesView.swift`, `ExportView.swift`; `UITests/Build59LibraryUITests.swift` |
| **P Packs & downloads** | A8 | new `Packages/.../SoundPacks.swift` (machine) and `PackInstaller.swift` (domain, uses `GrillaPack.h`); `AudioRuntime/PackManager.swift`, `AppleAssetPackSource.swift`, `URLSessionPackSource.swift`, `LocalFolderPackSource.swift`; `Extensions/SoundPackDownloader/**` (`StoreDownloaderExtension`); `Features/SoundPacksView.swift`; Settings › Storage rows (in `SoundPacksView`, linked from Settings by D); `scripts/instruments/stage_aar.sh` (macOS archiving, coordinated with B); tests `PackMachine`, `PackInstaller`; `UITests/Build59PacksUITests.swift` |
| **E Voice DSP (C++)** | B1 DSP, B4 Basic Pitch (gated), B5 causal follower, B6 corpus + metrics | `AudioDSP/VoiceDSP.hpp/.cpp`, `include/GrillaVoice.h`, `BasicPitch.hpp/.cpp`, `BasicPitchWeights.inc`, `Sources/VoiceCorpus/**`, `Tests/voice_dsp_test.cpp`, `voice_accuracy_test.cpp`, `voice_live_test.cpp`, `basic_pitch_test.cpp`, `Tests/Fixtures/basic_pitch/**`, `scripts/voice/**` |
| **F Voice domain & app** | B1 segmentation/expression, B2 domain + MIDI bends, B3, B4 modes, B5 app, out-of-beta UI | `VoiceAnalyzer.swift` (v1 kept), new `VoiceTranscriber.swift`, `VoiceNotes.swift`, `BeatboxTranscriber.swift`, `ChordTranscriber.swift`, `KeyTempoEstimator.swift`, `NoteExpression.swift`, `NoteCurves.swift` (`applyNoteCurves`), `MIDIBendExport.swift`, `VoiceCapturePlan.swift`, `VoicePlacement.swift`, `AudioAssets.swift`; `Features/VoiceToMIDIView.swift`, `PianoRollView.swift` (bend/vibrato drawing); `AudioRuntime/VoiceCaptureController.swift`, `LiveMicrophone.swift`, new `VoiceLive.swift`, `VoiceCaptureRuntimeQA.swift`; tests `VoiceTranscription`, `NoteExpression`, `Beatbox`, `ChordTranscription`, `KeyTempo`; `UITests/Build59VoiceUITests.swift` |

If headcount is short, merge S into A and E into F; the file ownership stays as listed.

## C3. Dependencies and waves

1. **Step 0** (contract, goldens, call sites, plumbing).
2. **In parallel:**
   - B starts at once (recipes, core assets) and C at once (catalog, Claude).
   - A first delivers alloc/seal (D needs it for in-place decode; D builds UI and LRU on `lg_sample_create_v2` until then), then expression and curves (F hears bends after that).
   - S delivers the engine against temp files; A wires the voice↔slot hooks.
   - P builds the machine and fake source at once, the installer after S's `lg_pack_decode`, and the Apple source once the owner registers the App Group.
   - E delivers the corpus and metrics first (F needs them), then pYIN and onsets; Basic Pitch go/no-go on day 5.
3. **Integration:** full packs end-to-end with the fixture pack, tier switch at the bar, export notice, and level matching core↔full (B + D + P). Listening sessions; the Vocadito run; device checks.
4. **One** `ios.yml` → `distribution.yml` run → IPA 59; pack upload to App Store Connect (owner) → TestFlight pack test.

## C4. Risks and unknowns

**Sources and quality**
- Enough truly-CC0 multisamples for 60–100 instruments and *complete* sets (analyst). Mixed-licence collections need per-file provenance. A shortfall is filled with "modeled" instruments, labelled honestly.
- Quality varies across sources (noise, room, tuning, levels). Contract tests, `tuneCents`/`gainDB` and level matching mitigate it.

**Size and repository**
- IPA size: core ≤ 135 MB keeps the IPA ≈ 160 MB.
- The repository grows by ≈ 135 MB (no LFS, by design).
- Pinned ffmpeg is needed for byte-exact AAC rebuilds.

**Memory and performance**
- RAM on 3 GB devices (SE 2/3): the 160 MB budget, lite variants and the headroom guard mitigate it.
- Decode time on old iPhones is unmeasured.
- Streaming underruns under thermal or I/O load (audio takes write to disk while streams read). 200 ms heads; QA gate 0 underruns at 20 ms simulated delay; device stress test on the owner's oldest iPhone.
- Polyphony: release samples, legato and pedal raise voice use against the fixed 64.

**Background Assets**
- API maturity: forum reports of iOS 26.4–26.6 download failures (decoding errors, "available" packs missing files), cancellation failures on 26.0–26.3, and TestFlight-only availability. Hence `PackSource` stays swappable (URLSession needs hosting, which the analyst is costing), installs verify everything, and `damaged` is a normal state.
- Unknown: whether Apple-managed transfers honour a Wi-Fi-only preference; whether `remove(assetPackWithID:)` after install interacts with system updates; behaviour on app offload and restore.
- `ba-package` on Linux is unconfirmed (archive on macOS CI); `ba-serve` testing needs a TLS CA and Developer Mode.
- Disk: complete packs reach several GB; the 1.5× peak during install; the storage check and remove-after-install mitigate it.

**Voice**
- Synthetic voices ≠ real singers: thresholds are necessary, not sufficient (Vocadito + owner's device test).
- The Basic Pitch port may slip past its gate; the non-NN chords ship regardless.
- Live voice latency feels late for plucks; Bluetooth is refused.
- 120 s Float32 sources (23 MB each) grow projects.

**Existing defects** (verify, then fix in step 0 / D / F)
- `AudioController` early return ignores routed banks and `studioSound`.
- `AudioAssetRecord` 30.25 s vs 120 s takes.
- The LGS2 layer-without-pitch fallback picks a far zone.

## C5. Questions for the owner

1. Register the App Group and accept the Apple-hosted packs plan (A8 steps). Or should we wait for the analyst's self-hosting comparison?
2. The default cellular policy for packs larger than 200 MB: ask every time, or Wi-Fi only?
3. Export default when light-only: "Export anyway" (proposed) or "Wait for download"?
4. Live "Hear the instrument while I sing": ship as beta in 59, or hold it for 60?
5. Which 5–8 instruments get full packs first? Proposed: grand piano, steel and nylon guitars, acoustic kit, brush kit, upright/electric bass, strings section.

### Sources (Apple, checked 2 December 2026)
- [AssetPackManager](https://developer.apple.com/documentation/backgroundassets/assetpackmanager.md) · [AssetPack](https://developer.apple.com/documentation/backgroundassets/assetpack.md) · [AssetPack.Status](https://developer.apple.com/documentation/backgroundassets/assetpack/status.md)
- [Downloading Apple-hosted asset packs](https://developer.apple.com/documentation/backgroundassets/downloading-apple-hosted-asset-packs.md) · [Creating managed asset packs](https://developer.apple.com/documentation/backgroundassets/creating-managed-asset-packs.md) · [Testing asset packs locally](https://developer.apple.com/documentation/backgroundassets/testing-asset-packs-locally.md)
- [Overview of Apple-hosted asset packs](https://developer.apple.com/help/app-store-connect/manage-asset-packs/overview-of-apple-hosted-asset-packs) · [Size limits](https://developer.apple.com/help/app-store-connect/reference/apple-hosted-asset-pack-size-limits)
- Forum reports (unofficial): [thread 845723](https://developer.apple.com/forums/thread/845723), [thread 814877](https://developer.apple.com/forums/thread/814877), [thread 803976](https://developer.apple.com/forums/thread/803976)
