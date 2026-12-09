# Build 61 architecture: any song, together — stems on the iPhone, a room nearby, live AUv3 instruments, iPad, mastering 2.0

> Architect's design for build 61 («Любая песня и вместе»), 2 December 2026. This is the last build before the final IPA. The owner's goal: «закрыть все наши минусы и слабые стороны и вывести приложение на максимально новый уровень».
>
> **Inputs:**
> - [BUILD60_ANALYST.md](BUILD60_ANALYST.md): §0, §3–§5, §11, §12.2, §13 and §14;
> - [BUILD59_ARCHITECT.md](BUILD59_ARCHITECT.md), for its style and the kernel facts;
> - [BUILD60_DESIGN.md](BUILD60_DESIGN.md), for the shape of audio track 2.0;
> - [BUILD61_DESIGN.md](BUILD61_DESIGN.md), which appeared while this was written. Its ids, sheets and screens are adopted here; where this design differs, the difference is said.
>
> **Line references** are to local commit `e8ff5fd`. The working tree has since gained a few 59-QA commits and a merge in progress. Neither touches the kernel or domain files cited.
>
> **Build 60:** BUILD60_ARCHITECT.md did not exist yet, so every assumption about build 60 is listed in §C3 as a dependency to reconcile.
>
> No app code was changed.

## 0. Decisions at a glance

| Topic | Decision |
|---|---|
| Stems engine | HTDemucs v4 with 4 stems, ported from demucs.cpp (MIT) into a new C++ target **`StemsDSP`**. It drops Eigen (MPL-2.0) and OpenMP and keeps its own small tensor code. Matrix multiplication uses `cblas_sgemm` from Accelerate on Apple and a portable blocked GEMM on Linux. **No CoreML.** The weights are memory-mapped as f16 and widened layer by layer, so they never count as dirty memory. Segments are the native 7.8 s with 25 % overlap and `shifts = 0`, so the output is deterministic. |
| Weights | Our own **`.lgdm`** container, written outside the repo by an exporter from the official checkpoint. It ships as a **model pack** (`kind: "model"`, id `stems-model`) from the Railway server through the build-59 pack system. The pack is listed in a separate `models.json`, so builds 59 and 60 never see it. The owner accepted the risk that the training data is undisclosed; it is disclosed in a model card, the pack detail, Settings › About and docs/STEMS.md. |
| Stems storage | A **stem library** outside projects: `Application Support/Stems/<source sha256>/<model>/<range>/`. It holds four (or two, for "Vocals + backing") Int16 stereo 48 kHz CAF files, about 46 MB per minute for four stems. Projects reference stems by source, model and kind. Portable project files leave stems out unless the musician asks. |
| Stems in songs | Stems land on four build-60 stereo audio tracks (D60-1). A song longer than 128 bars or 10 minutes takes a chosen range (owner's question D1). |
| Karaoke and practice | Both run through the **studio transport**, as the design asks. A new **render front** (`RenderFront.cpp`) sits between the audio callback and the kernel. In practice mode it time-stretches the whole studio output with **Signalsmith Stretch (MIT)**: MIDI parts follow the speed, audio keeps its pitch. `GrillaKernel.cpp` does not change for this. Off means bit-identical. Plain files keep the I42 player. |
| Room nearby (jam room) | Network.framework over TCP, Bonjour `_lagrilla-room._tcp`, the host as the authority, at most 4 devices. Encryption sits in the app layer: an X25519 key agreement checked by a **4-digit code both screens show and the host admits**, or by a one-time key in a QR code. Frames are sealed with ChaChaPoly from CryptoKit. Clients send **element-level operations derived by diffing** each transaction's before and after state, at the granularity of `ProjectMerge`. The host validates, orders and broadcasts them. A reconnect replays the host's log or merges through `ProjectMerge`. The shared transport uses an NTP-style clock offset, a sample-exact start at a host time in the render front, and a kernel **tempo trim** against drift. All of the logic is pure state machines, tested on Linux through loopback transports. |
| AUv3 live | Each track can have a **hosted instrument slot** in the kernel. The kernel sequences that track and, every **128 frames counted from the start of the render**, calls a registered C callback. The app's trampoline schedules that sub-block's MIDI and calls the AU's `renderBlock`. **Plug-in delay compensation (PDC)**: while a slot is attached, every other source is delayed by D = 128 + the largest AU latency. D = 0 is bit-identical. Export renders the same graph with offline AU instances. A device gate runs on day 3; the fallback is an engine-level mix with documented parity. |
| iPad | `TARGETED_DEVICE_FAMILY '1,2'`. On an iPad window at least 700 pt wide, a new `TabletStudioView` shows a sidebar or inspector, a wide Grid, a keyboard dock, menu-bar commands and pointer support. **Every iPhone, Pro Max in landscape included, and narrow iPad windows keep today's `StudioView`, which does not change.** |
| Mastering 2.0 | `Project.mastering` (nil = classic). A kernel master stage: 3-band Linkwitz–Riley glue, mid/side width with mono bass, character shelves, and make-up gain taken from an offline loudness analysis. The last stage, live and in export, is a **C++ port of `TruePeakCeiling`**. Targets per platform; live A/B at matched loudness. |
| Schema | Songs that use stems, plug-in instruments or mastering write the schema number after build 60's newest. Every other song stays byte-identical. |

## 1. What exists today (verified in code at `e8ff5fd`)

| Area | Fact | Where |
|---|---|---|
| Kernel buses | 8 mono track buses + master; 64 voices; one stereo render for every track | `GrillaKernel.cpp:20`, `GrillaKernel.h:299-300` |
| Render loop | Commands are adopted at block start; then one per-sample loop: sequencing → voices → `buses[]` → dynamics → performance FX → per-track EQ × gain × pan and the reverb send → audio lanes → room → master EQ → glue → cue → fader → layout fade → limiter → clamp ±0.98 | `GrillaKernel.cpp:1502-1709` (`:1512`, `:1559`, `:1652-1660`, `:1661-1689`, `:1690-1700`) |
| Tempo | `tick = origin + elapsed × ticksPerFrame`, so a tempo change needs re-basing, not a multiply | `GrillaKernel.cpp:1043`, `:1581` |
| Sidechain | Kick trigger sets `scHold`; `dynamics()` reads it per sample | `:916`, `:809-820` |
| MIDI out | Voices emit sample-timed note on/off to hardware; the drum pads map to GM notes | `:872-873`, `:1561` |
| Audio tracks (54) | 4 lanes, 128 clips, **mono** Float32 buffers ≤ 600 s, linear interpolation, gain and pan only, no send; play only while the transport runs | `GrillaKernel.cpp:258-266`, `:1661-1689`, `:1728-1765`; `AudioTracks.swift:67-70` |
| Take records | CAF Float32 mono (`bits == 32` checked), ≤ 32 MB, ≤ 120.25 s, 44.1/48 kHz | `AudioAssets.swift:13-16`, `:39` |
| Song length | 128 bars (`songTickLimit` 491,520 ticks); the kernel clamps seeks and clip ends to it | `Model.swift:7-9`; `GrillaKernel.cpp:1310`, `:1740` |
| Plug-ins (54) | `PluginReference` (component, ≤ 2 MB `fullState`); ≤ 2 master effects live after the kernel's source node; instruments only by **offline bounce** (≤ 160 s, 512-frame blocks, stereo summed to mono, source track muted) | `Plugins.swift:5-107`; `PluginHost.swift:44-128` (`:86`, `:121`); `AudioController.swift:167-176`; `Session.swift:1577-1625` |
| Live engine | One `AVAudioSourceNode` renders the kernel with host timestamps; 5.3 ms I/O buffer requested | `AudioController.swift:112-127`, `:316`, `:337-340` |
| Export | A fresh kernel and the same `apply*` calls as live; drops the limiter's look-ahead; studio songs end in `TruePeakCeiling` (−1 dBTP, Swift, export only) | `OfflineRenderer.swift:49-142` (`:86-92`, `:105-107`, `:117`); `ExportTruePeak.swift:3-24` |
| Merge (I78) | Three-way by UUID; scalars: the side that changed wins, conflicts keep "mine"; patterns, notes, tracks and clips merge by id; **audio tracks, sounds and performance takes are not merged** (they stay "mine") | `ProjectMerge.swift:26-92` |
| Edit funnel | Every edit, undo and merge goes through `withHistoryTransaction` | `Session.swift:370-377`, `:378-383`, `:468-469`, `:1712-1737` |
| Remix links | The music only, no sounds, ≤ 3,000 characters | `RemixLink.swift:14-22` |
| Packs (59) | `packs.json` (`LGPACKS`) → tar → `pack.json` (`LGPACK`) → per-file sha256 → decode. The manifest **requires instruments**; `minAppBuild` refuses newer packs | `SoundPacks.swift:50-225`; `PackInstaller.swift:26-125` (`:95-115`), `:992-1011`; `PackManager.swift:26` |
| Streaming (59) | One reader thread, SPSC rings, `pread`, synchronous offline mode; bank-zone based (zones ≤ 60 s) | `GrillaStream.h:8-49`; `StreamEngine.hpp:20-93`; `GrillaKernel.cpp:26` |
| Voice → MIDI (59) | Melody, beatbox and chords modes; **up to 300 s** per analysis | `GrillaVoice.h:24-26`, `:57-63`; `VoiceTranscriber.swift:26-50` |
| Practice (I42) | A second `AVAudioEngine` with `AVAudioUnitTimePitch` on a file | `PracticePlayerView.swift:8-63` |
| Mastering (I15) | `MasterTarget` −14 / −16 / −9 LUFS; master gain plus the limiter; studio A/B at matched loudness by offline renders | `MasterAndExplain.swift:5-38`; `StudioMix.swift:59`, `:124-183` |
| Memory | Instrument budget 160 / 256 / 384 MB by RAM, 350 MB headroom | `InstrumentResolver.swift:97-121` |
| iPhone only | `TARGETED_DEVICE_FAMILY '1'`; one scene; layout keyed on `verticalSizeClass`; hidden-button key commands; Grid fits ≤ 4 bars | `project.yml:62`; `Info.plist:57`; `StudioView.swift:28`, `:587-611`; `GridView.swift:71`, `:288` |

---

# A. Design per item

## A1. Stems on the iPhone

### A1.1 Flow

```text
Files / Share / video ──► StemSourceReader (AVAudioFile / AudioExtraction, app) ── 44.1 kHz float chunks
      │ pass 1: mean/std of the mono mix + quick tempo (VoiceDSP onsets, ≤ 300 s)
      ▼
StemSeparator (app, BGContinuedProcessingTask) ──► lg_stems_job_run(segment i)  [StemsDSP, 2 worker threads]
      │ overlap-add finished frames → 44.1→48 kHz polyphase → TPDF Int16 → CAF per stem (appended)
      │ checkpoint after every segment (≈ 3 MB) → resume after kill
      ▼
StemLibrary record ──► StemProject: new song, 4 (or 2) stereo audio tracks, tempo/key/chord draft
                     └► Karaoke / Practice (studio transport) · Chords and notes (Voice→MIDI 59)
```

### A1.2 Data model (domain, Linux-tested)

New `StemSeparation.swift`, `StemLibrary.swift`, `StemProject.swift`:

```swift
public enum StemKind: String, Codable, CaseIterable, Sendable { case vocals, drums, bass, other, backing }  // backing = drums+bass+other
public enum StemLayout: String, Codable, Sendable { case four, vocalsAndBacking }
public struct StemRange: Codable, Hashable, Sendable { public var start: Double; public var end: Double }   // seconds of the source
public struct StemFile: Codable, Equatable, Sendable { public var kind: StemKind; public var file: String; public var frames: Int64
                                                       public var sha256: String; public var peakDB: Double; public var rmsDB: Double }
public struct StemSetRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String                 // "<source sha256>/<model>/<range>"
    public var sourceSha256: String, title: String, sourceExtension: String, sourceBytes: Int64, sourceDuration: Double
    public var range: StemRange, layout: StemLayout
    public var model: String, modelVersion: Int     // "htdemucs-4s", pack version
    public var rate: Int                            // 48000
    public var stems: [StemFile]
    public var analysis: StemAnalysis?              // bpm, firstBeat, beats (≤ 4,000), key candidates, loudest 8 bars
    public var state: StemJobState                  // .queued .waitingForModel .separating(done,total) .ready .stopped(at) .failed(reason)
    public var createdAt: Date
}
public struct StemRef: Codable, Hashable, Sendable { public var set: String; public var kind: StemKind }
```

- **Plan math** (`StemSeparation.plan(frames:)`): segment = 343,980 frames at 44.1 kHz; stride = 0.75 × segment; triangular overlap weights as in `demucs.apply_model`. A 3-minute song has **31 segments**, which matches the design's "chunk 12 of 31".
- **Disk:** 192,000 B/s per stem → 4 stems × 3:42 ≈ 170 MB, the design's number. The 10-minute cap is ≈ 460 MB. Space check: stems + the model if missing + 500 MB, the 59 rule (`SoundPacks.swift`, `spareBytes`).
- **Library layout:** `Application Support/Stems/<sourceSha>/` holds:
  - `source.<ext>` (the import, kept so the song can be separated again);
  - `<model>/<rangeStart>-<rangeEnd>/{vocals,drums,bass,other|backing}.caf`;
  - `stemset.json`;
  - `job.checkpoint` while running.

  Everything is excluded from backup: stems can be recreated, and the original is in the musician's Files. "Remove stems" keeps the source; "Remove completely" deletes the folder (design §1.12).
- **Project link:**
  - `AudioAssetRecord` gains `origin: .stem` and `stem: StemRef?`.
  - A `.stem` record's file is resolved by `StemLibrary`, not the project folder, so `ProjectStore` does not copy it.
  - `AudioTrack.stem: StemRef?` marks the lane, so the Grid label opens the stems panel (design §1.6).
  - **Portable files leave `.stem` assets out by default.** A receiver sees the stem tracks silent with "audio on the original device". Importing the same song file re-separates it and links by (source sha, model, kind). Stem sha256 is *not* used for the link: `cblas_sgemm` kernels differ across chips, so Int16 rounding can differ.
  - "Include stems" (an export toggle with a rights notice) copies them in as normal assets.
- **Byte cap:** a `.stem` record may be up to 128 MB (10-minute stereo Int16 = 115 MB). The 32 MB cap (`AudioAssets.swift:16`) must rise for build-60 stereo takes too (D60-1). Int16 CAF has to pass `AssetIntegrity.validate` (`:39` checks 32-bit today).
- **Format choice:** Int16 LPCM CAF at 48 kHz, uncompressed.
  - It streams with `pread` like the 59 caches, needs no decoder on the reader thread, and Linux reads and writes it.
  - 48 kHz because the live engine asks for 48 kHz (`AudioController.swift:315`) and WAV export defaults to it, so the usual path never resamples at playback.
  - FLAC or ALAC would halve the space but bring back decode-while-streaming, which 59 rejected (BUILD59_ARCHITECT §A4).
- **Rights:** `RenderReceipt.source` is "your import «song.mp3», stems made on this iPhone". Remix links never carry audio (`RemixLink.swift:14-17`).

### A1.3 The C++ port (`Packages/MusicDomain/Sources/StemsDSP/`)

**Coverage.** These are the facts of the demucs v4 `htdemucs` model. The exporter writes the configuration into the `.lgdm` header, and the C++ reads it from there instead of hard-coding it.

| Part | Facts |
|---|---|
| Model basics | 44.1 kHz stereo; sources in the order drums, bass, other, vocals |
| Input normalisation | `(x − mean) / std` of the mono mix over the whole track, undone at the end |
| Frequency branch | STFT 4096 / hop 1024 with demucs' reflect padding, complex-as-channels, 2,048 bins |
| Encoders | Encoder levels of 48 → 96 → 192 → 384 channels per branch (kernel 8, stride 4), each with a DConv residual and a 1×1 "rewrite" + GLU, GroupNorm, a frequency embedding after the first level |
| Transformer | Cross-domain, 5 layers, 8 heads, width 512: sinusoidal 1D/2D positions, LayerScale, GELU, norm-first, self-attention alternating with cross-attention |
| Decoders | Mirror the encoders |
| Output | Frequency mask → iSTFT, plus the time branch; no Wiener filtering |

**Build.**

| File | Contents |
|---|---|
| `Tensor.hpp` | Owned or borrowed f32 views, an arena allocator per job: no allocation after the first segment |
| `Gemm.hpp` + `GemmAccelerate.cpp` (Apple, `cblas_sgemm`, `vImageConvert_Planar16FtoPlanarF`) + `GemmPortable.cpp` (Linux: 8×8 blocked, NEON/SSE when present) | Selected by `__APPLE__`. On macOS CI both run and must agree within 1e-5 relative |
| `STFT.cpp` | Real FFT radix-2/4 (own code; `vDSP_DFT` behind the same interface on Apple), demucs padding |
| `HTDemucs.cpp` | Encoder, decoder and transformer layers; attention computed **per head in 256-row query chunks** (bounded memory); conv as im2col + GEMM |
| `LGDM.cpp` | `mmap` loader: header and tensor table checks, optional payload sha256, f16 → f32 widening per layer into a ≤ 8 MB scratch |
| `Resample.cpp` | Polyphase Kaiser windowed-sinc (≥ 100 dB stopband): 48 → 44.1 kHz in, 44.1 → 48 kHz out |
| `CAF.cpp` | Int16 interleaved CAF writer (append, fsync per segment) with TPDF dither; reader for tests |
| `include/GrillaStems.h` | C API (§C1) |

- **Threads:** a pool of 2 by default. iPhones from the A13 to the A18 have 2 performance cores; the 4 efficiency cores add little.
  - The pool runs at QoS `userInitiated` in the foreground and `utility` in the background.
  - Work is split over GEMM column tiles and attention heads with a fixed partition, so results are deterministic.
- **Licences:** demucs.cpp and demucs MIT texts go in `LICENSES/` and in Acknowledgements. Eigen and OpenMP are not used, so no MPL file-level copyleft comes in.

### A1.4 Memory and time budgets (estimates; the gate in §A1.6 measures them)

**Working set per segment** (f32, freed eagerly, arena-reused):

| Part | Size |
|---|---|
| STFT | 11 MB |
| Frequency level-1 GLU input | 2 × 48 × 512 × 336 → 66 MB |
| Skips kept for the decoders | both branches ≈ 93 MB |
| Transformer with chunked attention | ≈ 40 MB |
| Decoder output | 4 × 2 × 2 × 2048 × 336 → 44 MB |
| **Peak** | **≈ 250 MB**, plus 8 MB of weight scratch and a 3 MB overlap tail |

The weights (81 MB f16) are a read-only `mmap`: clean, file-backed pages that do not count in `phys_footprint`. The song is never held whole: input is decoded per segment and output appended per segment.

**Budgets** (time for a 3-minute song; estimates are the analyst's ±2×, scaled from Mac measurements):

| Class | Example | RAM | Estimate | Gate threshold | Peak footprint budget |
|---|---|---|---|---|---|
| A13 | SE 2, 11 | 3–4 GB | 2–4 min | ≤ 6 min (2 × real time) | ≤ 350 MB |
| A14 | 12 | 4 GB | 1.5–3 min | ≤ 5 min | ≤ 350 MB |
| A15–A16 | 13, 14, 15 | 4–6 GB | 1.2–2.5 min | **≤ 3 min** (analyst's metric) | ≤ 450 MB |
| A17–A18 | 15 Pro, 16 | 8 GB | 1–2 min | ≤ 2 min | ≤ 600 MB |

**Before a job:**
- Ask `InstrumentBankCache` to drop unpinned banks.
- Refuse to start when `os_proc_available_memory()` < budget + 350 MB. The design's "Not enough memory" offer then retries with 128-row attention chunks, which is slower but smaller.
- Never run beside an export or a second job.

**While running:**
- `ProcessInfo.thermalState ≥ .serious` → one thread and a 2 s pause between segments (`stems.notice.thermal`).
- `.critical` → pause.
- Low Power Mode → one thread.

**ETA:** class range until 3 segments are done, then the measured mean × the segments left. It is rounded as the design asks.

**Background.**
- The job is submitted as a `BGContinuedProcessingTaskRequest` (iOS 26). The identifier is `com.alexgazin.LaGrilla.stems.<job>` with a wildcard entry in `BGTaskSchedulerPermittedIdentifiers`. *Verify the API names and the wildcard rule in the Xcode 26 SDK.*
- It reports `progress` and title strings so iOS shows system progress, and its expiration handler checkpoints.
- If the system refuses, the job runs in the foreground and resumes from its checkpoint on return (design §1.5).
- An optional notification is sent when the stems are ready.

**Progressive listening.** Segments finish in time order. Once the first 30 s are written, "Open the song" may start playback while the rest separates; the audio tracks extend as frames arrive. This applies to A15 and newer only, where separation is faster than real time.

### A1.5 Weights: export, `.lgdm`, the model pack

1. **Exporter.** `scripts/stems/export_htdemucs.py` runs **outside the repo**, under `~/.cache/la-grilla/stems/`, with `python -I`. It pins demucs 4.0.1, torch and the `htdemucs` checkpoint by sha256. It loads `demucs.pretrained.get_model("htdemucs")`, walks the state dict in a fixed order and writes `.lgdm`. It also writes the goldens of §B2 for the tiny model and the layer subset.
2. **`.lgdm` v1** (little-endian):
   - a 4 KiB header: magic `LGDM`, version, architecture `htdemucs`, the JSON config (sources, rate, segment, nfft, depth, channels, transformer sizes, flags), tensor count, payload sha256;
   - a tensor table: name, dtype f16 or f32, rank, shape, 64-byte-aligned offset;
   - f16 payload.

   The loader refuses unknown versions, misaligned offsets, a shape mismatch against the config, and a wrong payload hash (checked once at install, not on every open).
3. **Pack** `stems-model` v1, `stems-model-v1.tar`:
   - `pack.json` with the new `kind: "model"` and `models: [{id: "htdemucs-4s", file, sha256, bytes, architecture, rate}]`;
   - `htdemucs-4s.lgdm` (≈ 81 MB);
   - `LICENSES/demucs-MIT.txt` and `LICENSES/demucs.cpp-MIT.txt`;
   - `MODEL_CARD.md`.
   - `PackManifest.validate` (`PackInstaller.swift:95-115`) accepts a model pack: instruments empty, models non-empty, `.lgdm` files listed and hashed.
   - Install = verify + rename into `SoundPacks/stems-model/v1/`; no decode.
   - The `PackMachine` and its states are unchanged.
4. **Catalog.** The pack is listed in `/v1/models.json`, same `LGPACKS` format. `PackManager` loads it beside `packs.json`, so builds 59 and 60, which only read `packs.json`, never list it. `SoundPacksView` and Settings › Storage show it with the design's model rows (`packs.row.stems-model`). Upload uses `scripts/instruments/upload_packs.py`, extended to `models.json`, **uploaded last** as the pack server doc requires.
5. **Disclosure** (the owner accepted the risk):
   - the pack detail, model card, Settings › About and docs/STEMS.md say: "HTDemucs v4 by Meta AI researchers, MIT. Trained on MUSDB18-HQ and about 800 further songs that the authors did not disclose."
   - The model never puts sound into an export, so the CC0 rule does not apply to it; the separated audio is the musician's own import.

### A1.6 Go/no-go gate (like Basic Pitch in 59)

| Day | Where | Pass |
|---|---|---|
| 3 | Linux | `.lgdm` export and loader; STFT/iSTFT round trip ≤ 1e-6; **real-weight layer subset** (first frequency and time encoder levels, one cross-transformer layer) matches PyTorch ≤ 1e-5 relative |
| 7 | Linux | **Tiny model** end to end on 20 s, several segments, ≤ 1e-4 absolute against PyTorch `apply_model(shifts=0, overlap=0.25)`. **Full model** on 30 s: C++ against PyTorch output SNR ≥ 50 dB, and per-stem SDR against ground truth within **0.1 dB** of PyTorch's (the analyst's parity metric). Linux speed recorded |
| 10 | Device (owner; `AudioRuntimeQA --stems-bench`) | One 3-minute fixture on iPhone 11 or SE 2 and on a recent iPhone: A13 ≤ 2 × real time and peak footprint ≤ 350 MB; A15+ ≤ 1 × |

**No-go options**, in order:
1. Stems only where a 1-segment speed probe predicts ≤ 8 min. The design's `stems.notice.slow-device` honest time is shown elsewhere.
2. An int8 weight experiment, one more week; it must lose ≤ 0.3 dB SDR.
3. The owner revisits CoreML (D2).

Practice, karaoke on existing stems, the room, AU and iPad do not depend on this gate.

### A1.7 Stems on audio tracks

`StemProject.make(record:layout:analysis:) throws -> Project` builds a new song:
- named after the track;
- tempo and first downbeat from the drums stem (`KeyTempoEstimator.tempo` on drum onsets, 59);
- the key from the chroma of other + bass;
- one section "Song";
- the chord draft on the chord track with confidences, as Voice→MIDI 59 does (`stems.detect.*` toggles);
- 4 stereo audio tracks, or 2 for "Vocals + backing", with clips at 0.

If no steady tempo is found, the grid is off and the stems play as they are (design §1.5). The song carries `remixOf = nil` and `license = nil`.

**Limits:**
- 10 minutes (D60-1).
- **128 bars**: at 120 BPM that is 4:16, so many songs need a range (design §1.3, `stems.range`). Owner's question D1 proposes raising `maximumSongBars` to 256. That change touches `Model.swift:7`, the kernel's 491,520-tick clamps (`GrillaKernel.cpp:1310`, `:1740`), `PerformanceCodec`, MIDI export and the Grid zoom, so it is its own small group task.

### A1.8 Karaoke and practice through the studio transport

**The render front.** New `AudioDSP/RenderFront.cpp` with `include/GrillaFront.h`.

- The live source node closure (`AudioController.swift:115-125`) calls `lg_front_render(front, kernel, hub, host, ticks, l, r, n)` instead of `lg_render_midi`. A null or idle front calls `lg_render_midi` straight through, so the output is bit-identical.
- The front does two things, both outside `GrillaKernel.cpp`:
  1. **Scheduled start or stop** for the room (§A2.6). It splits the block at the exact frame and calls `lg_seek` and `lg_play` between the two `lg_render_midi` calls. The kernel adopts commands at block start (`GrillaKernel.cpp:1512`), so the start is sample-exact without kernel changes.
  2. **Practice stretch.** With rate r ∈ [0.5, 1] or a transpose t ∈ [−6, +6] semitones, the front:
     - pulls ⌈r·n⌉ frames from the kernel, with a fractional accumulator so the long-term rate is exact, into preallocated scratch;
     - runs Signalsmith Stretch, stereo, configured on the control thread (`presetDefault`, or `presetCheaper` on A13);
     - outputs n frames.

     MIDI parts, AU tracks and audio tracks are all stretched together: "MIDI follows the speed, audio keeps its pitch" (design §1.9) with no tempo or lane changes in the kernel.
- **Seek and loop:**
  - a seek pre-rolls the stretcher with Signalsmith's `seek()`;
  - the loop seam is the studio loop, and the stretcher sees the seam as ordinary continuous input;
  - the position shown is the kernel tick minus the stretcher's input latency (`lg_front_position`).
- **Metronome:** the kernel metronome is muted in practice. The front writes its own click at output rate on the beat positions it reads back, so the click is not smeared. "Count-in before each loop" re-arms `lg_countin` at the seam (`practice.count-in`).
- **MIDI clock and MIDI out** are paused in practice, because host-time scheduling would be skewed.
- **Runtime only:** the rate and transpose are never written to the project, history or export (design risk 14).

**Practice overrides.** Karaoke "Vocals: Off · Quiet · As is" and practice "I'm playing: Off · Quiet" are runtime gains.
- `Session.practiceOverlay` is applied to a copy of the project in `sync()`, beside `drumPlayback ?? project` (`Session.swift:362`), before `audio.submit`.
- No kernel change, no undo entry, not saved, not exported.
- The stems panel chips ("Mute vocals") stay ordinary mixer edits with one Undo, as designed.

**Signalsmith:**
- Vendored in `AudioDSP/ThirdParty/signalsmith-stretch/` with its MIT header dependency, unless build 60 already vendored it (D60-3).
- `process()` must not allocate. The render-stress allocation hook proves it (§B1).

**Karaoke lyrics alignment:**
- Voice→MIDI 59 in melody mode on the vocals stem (≤ 300 s, `GrillaVoice.h:26`), plus build 60's "words under notes" (D60-5).
- Lines and syllables are timed by sung-note onsets; no speech recognition.
- The resulting "Vocals as notes" track is muted.

**Plain files** (no separation) keep the I42 `PracticePlayer` (`PracticePlayerView.swift:8-63`), as the design says.

### A1.9 Stem → notes and chords (`StemNotes.swift`)

| Stem | Mode (59) | Notes |
|---|---|---|
| vocals | melody | Bends and vibrato kept; lower confidence where two voices overlap |
| bass | melody | The pYIN floor is 55 Hz (`BUILD59_ARCHITECT` B1), so notes below A1 are found an octave up. A rule drops them back an octave when the octave below stays inside the bass range and matches the chord root. An `LG_VOICE_BASS` mode with a 30 Hz floor is a stretch item |
| other / backing | chords (`ChordTranscriber`, Basic Pitch when built in) | With bass + other summed, so the bass gives the root |
| drums | beatbox classifier → `DrumTake` "Rhythm · draft" | Cut first if time runs short (design §17) |

- **Range:** the whole song, the loop or a section. The analysis reads the stem CAF in 1 s chunks into `VoiceTake.push`; maximum 300 s per run, and longer ranges ask for a part.
- Everything runs on the iPhone. Claude only ever gets chords and form, on request ("Backing", `stems.backing`).

## A2. Room nearby (the jam room)

### A2.1 Topology and roles

- **One host and up to 3 guests (4 devices**, design §2.2; the protocol carries 8).
- The **host is the source of truth**: it holds the authoritative project, assigns revisions and colours, admits guests, closes the room.
- **A guest:**
  - keeps a local *room copy*: a separate local project id named "Summer (Anya's room)", so a guest that already has that song never collides;
  - edits it optimistically;
  - sends operations.
- Nothing goes through a server; nothing leaves the room.

### A2.2 Transport stack

| Layer | Choice |
|---|---|
| Discovery | Network.framework `NWBrowser`/`NWListener`, Bonjour `_lagrilla-room._tcp`, `includePeerToPeer = true` (AWDL: works without a router). The TXT record carries room id, room name, song name, seats, protocol version and app build; **never the device name**. iOS 26's structured-concurrency `NetworkListener`/`NetworkConnection`/`NetworkBrowser` may replace the NW* types inside the adapter; the domain does not care |
| Connection | TCP, `noDelay`, keepalive 5 s; one connection per guest carrying two logical streams. **Control** frames always pre-empt **bulk** chunks (≤ 64 KB each), so an asset transfer delays an operation by ≤ one chunk (≈ 5 ms at 100 Mbit/s) |
| Encryption | App-layer, CryptoKit. X25519 ephemeral keys → HKDF-SHA256 → two ChaChaPoly keys (one per direction) with counter nonces; replays and reordering are refused. **Nearby join:** both screens show a 4-digit code derived from the transcript (design §2.4), and the host admits. An active man-in-the-middle wins 1 in 10,000 per attempt, and every attempt is a visible join request. **QR join:** the code carries `lagrilla://room#<roomID>.<host key fingerprint>.<one-time token>`; the guest checks the host key and presents the token, so no approval is needed |
| Why not TLS-PSK or QUIC | Apple's documented TLS-PSK path needs the secret on both sides beforehand, which fits only the QR join. QUIC needs TLS identities. CryptoKit is Apple's crypto library, not Apple AI |
| Framing | `u32 length · u8 stream · u8 type · payload`, at most 4 MB per frame. Payloads are Codable JSON (`sortedKeys`); bulk chunks are binary |

### A2.3 Messages (`RoomProtocol.swift`, version 1)

| Message | Direction | Content |
|---|---|---|
| `hello` | guest → host | protocol, app build, display name, device class, X25519 key, nonce, optional QR token |
| `admit` / `deny` | host → guest | participant id, colour slot; or a reason (full, version, declined) |
| `welcome` | host → guest | room id, revision, project snapshot (sent on bulk when > 1 MB), asset manifest (sha256, bytes, kind), transport state, participants, settings ("host-only transport", "sound everywhere / host only") |
| `ops` | guest → host | batch id, base revision, `[RoomOp]` (≤ 512) |
| `applied` | host → all | revision, author, batch id, normalised `[RoomOp]` |
| `rejected` | host → author | batch id, reason (validation, deleted target, rate) |
| `resync` | host → guest | revision + snapshot, after a log gap or repeated rejections |
| `rejoin` | guest → host | participant id, last confirmed revision; when asked, the base and current copies |
| `transport` | request: anyone → host · state: host → all | playing, anchor host time (host clock), anchor tick, bpm, loop range, count-in |
| `ping` / `pong` | both | t1, t2, t3 (NTP style) |
| `presence` | anyone → host → all, ≤ 5/s, never stored | focus (track, bars, editor) |
| `asset.want` / `asset.chunk` / `asset.done` | bulk | sha256, offset, bytes; verified by sha256 at the end |
| `bye` | both | leave, close, remove |

### A2.4 Operations (`RoomOps.swift`)

```swift
public enum RoomOp: Codable, Equatable, Sendable {
    case set(RoomField, JSONValue)                 // bpm, keyRoot, minor, master, masterFX, masterEQ, feel, studioMix, scale, name, mastering, …
    case upsert(RoomPath, JSONValue)               // one element by id, its own fields only (children excluded)
    case delete(RoomPath)
    case order(RoomCollection, [UUID])             // tracks, sections, audio tracks
    case replaceChildren(RoomPath, RoomCollection, [JSONValue])   // bulk edits (> 256 children of one parent)
}
public enum RoomPath: Codable, Hashable, Sendable {
    case track(UUID), clip(track: UUID, UUID), pattern(UUID), chord(pattern: UUID, UUID), drum(pattern: UUID, UUID)
    case note(pattern: UUID, UUID), section(UUID), audioTrack(UUID), audioClip(track: UUID, UUID), asset(UUID)
    case marker(UUID), projectNote(UUID), songNote(UUID)          // + build-60 collections (D60-6)
}
```

- **Ops come from diffs, not from every editor.**
  - After each `withHistoryTransaction` (`Session.swift:370`), the room hook calls `RoomDiff.ops(from: before, to: after)`.
  - Elements are compared as encoded JSON, so new optional fields travel automatically.
  - Granularity equals `ProjectMerge`'s: scalars, tracks with their clips by id, patterns with their chords, drums and notes by id, sections, plus audio tracks and assets, which `ProjectMerge` does not merge today.
  - A **completeness test** fails when `Project` gains a coding key that is neither registered nor explicitly excluded, so build-60 and build-61 fields cannot silently stop syncing.
- **Host apply:** `RoomApply.apply(batch, to:)` runs on a copy, then `project.validate()`. A failure rejects the whole batch.
  - Order is host arrival order; the last writer wins per element.
  - An upsert to an element deleted in this room session is rejected (tombstones kept per session) unless it comes from the deleter.
  - The design's soft-conflict toasts ("Vera changed this chord a moment earlier — now Am7 [Bring mine back]") come from the client seeing its pending op superseded. "Bring mine back" is a *new* op.
- **Client:** `confirmed` (host state at revision N) plus `pending` batches. `displayed` = confirmed + pending.
  - On `applied` from others: apply it to `confirmed`, then **rebase**: reapply pending ops and drop those whose target is gone. Dropped edits are saved as a version, as the design asks ("your edits are in Versions").
  - The client's own echo clears its pending batch.
- **Undo is "only your own"** (design §2.8).
  - `RoomUndo` keeps a stack of the participant's own batches with before-images.
  - Undo emits ops that restore before-images only for elements whose current value still equals the after-image. Otherwise it reports "Couldn't undo: Vera has already changed that spot."
  - The global `History` gets one checkpoint when the room starts and one when it ends.
- **Excluded in v1:**
  - Perform mode and performance takes are not available in a room.
  - Live notes travel only as recorded edits (design §2.8, owner question D6).

### A2.5 Join and assets

1. `welcome` carries the snapshot and the asset manifest.
2. The guest asks only for what it lacks by sha256: samples (`SampleAsset.sha256`), takes and frozen plug-in audio.
3. Caps: 512 MB per session, 4 parallel chunks.
4. **Stems are never sent automatically.** The host's `room.stems-offer` sends them with a rights line. Until then the guest's stem tracks are silent with "audio on host's device" (design §2.9).
5. **A track with a plug-in a guest lacks** plays its stand-in or frozen sound (§A3.6).

### A2.6 Shared transport, clock and latency compensation

**Clock offset.**
- Pings every 1 s for 10 s, then every 5 s.
- Offset θ = ((t2 − t1) + (t3 − t4)) / 2, taken from the minimum-RTT sample of the last 8.
- Drift between host clocks comes from a linear regression over 60 s.
- On Wi-Fi the RTT is 2–6 ms, so the expected offset error is ≤ 1.5 ms.
- Pings sent during a bulk transfer are ignored when their RTT is above 3 × the minimum.

**Timeline.** The host broadcasts (anchorHost, anchorTick, bpm). Every device, the host included, maps it to its own render clock:

```text
startLocal = anchorHost − θ − outputLatency − calibration
```

- The usual iOS convention is: presentation time = callback host time + `AVAudioSession.outputLatency`.
- `calibration` is the measured value from build 60's latency lab when there is one (D60-4).
- `RenderFront` starts the kernel at the exact frame (§A1.8).
- Play is scheduled 250 ms ahead. A Play pressed by a guest is a request; with "Only I control the transport" the host refuses it.
- A tempo change is an op; the host re-anchors at the next bar.

**Drift.**
- Once a second each device reads `lg_transport_sample` (host time and tick at the last block start) and compares it with the timeline.
- A PI controller sets `lg_tempo_trim(k, ratio)` within ±0.2 %.
- Audio clips follow, with a pitch change of 3.5 cents at most.
- An error above 20 ms re-anchors with a seek at the next bar.
- Target: **≤ 5 ms** between devices on wired output or the speaker (analyst's metric).
- Bluetooth is compensated by its reported latency. Its live playing still feels late, which the room strip says.

**"Sound: everywhere / host only"** (design §2.9). Host-only mutes the kernel output on guests through a front gain; their transport still follows, so scrubbing and the playhead stay right.

### A2.7 Reconnect, host away, room closed

**Reconnect within the log.**
- The host keeps the last 2,000 batches.
- `rejoin(lastRevision)` within the log: the host replays the batches and the guest rebases its offline pending ops.

**Reconnect outside the log** (up to 10 minutes away, design §2.11):
1. The guest sends `base` (its last confirmed copy) and `current` (its displayed copy).
2. The host runs `ProjectMerge.merge(base: base, mine: room, theirs: current)`. On conflict, "mine" (the room) wins, which is exactly "the room's version stays".
3. The host applies the result as one revision: the diff from room to merged, broadcast as ops.
4. The host returns the report.
5. The guest saves its pre-merge copy in Versions as "Mine before merge".

**`ProjectMerge` grows** to cover audio tracks and clips by id, `instrumentPlugin`, `mastering`, and build-60 types (comp maps, chains). It keeps "sounds stay mine" for files the other side lacks.

**Host and room ends.**
- The host backgrounds without playing: guests see "the room is waiting". iOS keeps networking alive only while audio plays (the app has the `audio` background mode, `Info.plist:100`).
- The host closes the room, or it is gone for more than 10 minutes: everyone keeps their copy (design §2.12). No host migration in v1 (owner question D6).

### A2.8 Permission, Info.plist, privacy

- **Info.plist:**
  - `NSLocalNetworkUsageDescription` with the design's RU/EN text, through `InfoPlist.strings`;
  - `NSBonjourServices = [_lagrilla-room._tcp]`.
- **No multicast entitlement** is needed for Bonjour through NWBrowser, so a free developer account works. Wi-Fi Aware is not used.
- **The prompt** fires on the first browse or listen, after the design's explainer (`room.intro.continue`). "Denied" is detected from the browser's policy-denied DNS error and leads to `room.denied`.
- **Privacy:**
  - display names are typed by the musician; no account; nothing is persisted from others but the song itself;
  - presence is ephemeral;
  - the privacy audit gains one line;
  - App Privacy labels do not change: no data is collected.
- **Export compliance:** encryption with CryptoKit for our own protocol. Re-check `ITSAppUsesNonExemptEncryption = false` (`Info.plist:111`) against App Store Connect's questions (owner question D7).

## A3. AUv3 instruments live

### A3.1 Model

- `Track.instrumentPlugin: PluginReference?`: kind `.instrument`, state ≤ 2 MB. `nil` is classic.
- At most **4** tracks with plug-ins; the UI warns above 2 on A13.
- A drum track may host a drum machine: pads map to GM notes as MIDI out already does (`GrillaKernel.cpp:873`).
- The track keeps its notes, and `studioSound`/`synth` stay as the **stand-in** sound.
- `Track.pluginFreeze: FrozenSound?` holds an audio asset id plus a stamp of the notes and the plug-in state it was rendered from. It is the design's "Keep the plugin's sound in the song" (§3.7); a stale stamp shows "Update".
- The 54 bounce stays as the freeze renderer.
- `ProjectMerge` picks `instrumentPlugin` like a setting. Remix links leave it out, and the receiver plays the stand-in.

### A3.2 Kernel: hosted instrument slots (`HostedInstruments.cpp`, `include/GrillaHosted.h`)

**Events instead of voices.** For a track with a slot, `trigger()` (`GrillaKernel.cpp:891`) creates no voice. It records the events of the current sub-block instead:

- **Note-on:** from the sequencer, arpeggio, previews, pads (as GM) and live MIDI through `midiEvent` (`:1008`).
- **Note-off:** a fixed 256-entry table per slot with absolute off-frames, the same lifecycle as MIDI out (`:872-873`, `:1561`).
- **Pitch bend:** from the track bend, and from note curves on mono tracks, decimated to 1 per 64 frames.
- **CC64 and CC1:** sustain and modulation.
- **All notes off:** on stop, seek, loop seam, panic and detach.

Velocity is the note velocity: the built-in feel curve does not apply, but feel timing is already in the performed notes.

**Sub-blocks** of S = 128 frames, counted from the kernel's rendered-frame counter. When frame `rendered + 1` is a multiple of 128, the kernel calls, for each attached slot:

```c
render(context, slot, &transport, events, count, left, right, 128)
```

- `transport` holds bpm, beat, playing, loop, and a monotonic sample time; the trampoline turns it into the AU's `musicalContextBlock` and `transportStateBlock`.
- The output goes into a 2 × 8,320-frame ring per slot.
- The track bus reads it **128 + (Lmax − L)** frames later. L is the slot's AU latency in frames and Lmax the largest of the attached slots. A slot with a smaller latency waits longer, so all slots line up.
- Blocks of 256 or 4,096 frames cut the stream at the same absolute frames, so **live and export are identical** for a deterministic AU.

**Plug-in delay compensation**, while any slot is attached:
- Every track chain except the hosted tracks accumulates into `internalLeft/Right/Send`; hosted strips go to `hostedLeft/Right/Send`.
- At the room/master stage (`GrillaKernel.cpp:1688`), the internal sum, its reverb send and the metronome cue pass through a D-frame delay, D = 128 + Lmax. Then the hosted strips are added.
- Hosted tracks read the sidechain envelope from a D-delayed copy of the kick trigger.
- With no slot, D = 0 and the old accumulation runs unchanged: **bit-identical**.
- A change of D adopts at once while stopped. During playback it waits for the next seek or loop seam, with a 10 ms crossfade.
- Live instruments sound D frames later while an AU track exists: 2.7 ms at 48 kHz plus the AU's latency, as the design's latency line explains.
- **Recording live play** subtracts D, so the notes land where they were heard.

**Mixing into the track chain:**
- The AU output is stereo. With build 60's stereo strip (D60-1), a hosted track uses it.
- Without one, the mid (L+R)/2 goes through the track's mono chain (dynamics, EQ, gain, pan, automation, send). The side (L−R)/2 is scaled by the same smoothed gain and added after the pan. It is documented, and identical live and in export.

**Idle sleep:** with no held notes, no events and a silent output for the AU's `tailTime`, the slot skips `renderBlock` and outputs zeros. Sample time stays absolute.

**Real-time rules:** no allocation, locks or I/O on the audio thread. The kernel only reads atomics and calls the registered function pointer. Detach is two-phase: `lg_hosted_detach`, then the control thread waits for `lg_hosted_released` before freeing the context.

### A3.3 Host side (app)

New `AudioRuntime/PluginInstrumentHost.swift`:

1. **Instantiate.** `AUAudioUnit.instantiate(with:options:.loadOutOfProcess)` on a background task. Restore `fullState`; set `maximumFramesToRender = 4096` and the stereo float format at the session rate; `allocateRenderResources()`.
2. **Context.** A preallocated `AudioBufferList` with 2 × 4,096 frames, the captured `renderBlock` and `scheduleMIDIEventBlock` (or `scheduleMIDIEventListBlock` when the AU states MIDI 2.0 or MPE), and the transport struct. The context is retained by an `Unmanaged` box.
3. **Trampoline** (`@convention(c)`, on the audio thread):
   1. schedule each event at `AUEventSampleTimeImmediate + frame`, the same scheme the offline bounce uses (`PluginHost.swift:111-115`);
   2. call `renderBlock` with `mSampleTime` = the transport sample time;
   3. copy out; on any error write silence and return 0.

   No Swift allocation and no ARC traffic on objects inside it. The time per call goes into the slot stats.
4. **Session.** `syncInstrumentPlugins()` mirrors `syncMasterPlugins()` (`Session.swift:1581-1597`). It attaches when the song or track changes and detaches on removal or song switch. The stand-in plays until the AU is ready (`sound.plugin.loading`).
5. **UI.** The plug-in screen hosts `requestViewController`. The keyboard sits under it in a `safeAreaBar`, never over it (design §3.3). Closing the screen saves `fullState` as one edit with one Undo.
6. **Latency.** Read `AUAudioUnit.latency` and `tailTime`, observe their changes, re-attach while stopped. They feed the design's latency line: plug-in + iPhone audio + the measured lab value (D60-4).

### A3.4 Export

`OfflineRenderer.render(..., hosted: HostedInstrumentRendering? = nil)`. The protocol lives in the domain; nil is today's path.

**In the app**, `PluginInstrumentOffline`:
- creates *separate* AU instances with `isRenderingOffline = true` from `PluginReference.state`;
- provides the same trampoline;
- the renderer drops D frames at the start (as with the limiter look-ahead, `OfflineRenderer.swift:105-107`) and renders D more at the end.

The 160 s bounce limit no longer applies. A plug-in missing on this iPhone exports with the frozen or stand-in sound and a notice (`export.plugin-missing`). `RenderReceipt.plugins` lists the plug-ins that played.

### A3.5 Failure handling

| Event | Behaviour |
|---|---|
| `renderBlock` error, or the extension crashed | Silent slot, failure counter, notice `studio.plugin-crashed` [Restart]; the song plays on |
| Overload (render time > 50 % of the sub-block for 2 s, or rising `lg_overflows`) | The slot sleeps; `studio.plugin-overload` |
| Plug-in not installed (another iPhone, a room, a removed app) | Frozen sound if it is current, else the stand-in; `studio.plugin-missing` [App Store] |
| State over 2 MB | Not saved; the plug-in keeps it for the session; notice |

### A3.6 Gate and fallback

**Day 3 on a device** (owner), with Apple's AUSampler (in process) and two installed third-party AUv3 instruments (out of process):
- calling `renderBlock` from inside the source node works;
- 128-frame calls;
- p99 per call < 0.5 ms;
- 2 AU tracks + 8 built-in tracks at a 256-frame buffer for 10 minutes on iPhone 11 with 0 overloads.

**Fallback F1, an engine-level mix with documented parity:**
- AU tracks become `AVAudioUnit` nodes on the main mixer.
- The kernel stamps their events with absolute AU sample times one I/O buffer ahead, and the internal mix is delayed by that buffer + Lmax through the same PDC line.
- AU tracks then have gain, pan and mute only: no EQ, sends or automation, and the documentation says so.
- Export uses the same graph in AVAudioEngine manual rendering, so the result is aligned; only the absolute latency differs, and the renderer drops it.

**Fallback F2:** freeze only (the 54 bounce, refreshed automatically after edits).

### A3.7 What cannot be tested on Linux

- AUAudioUnit itself: out-of-process IPC timing, `requestViewController`, the latency observation, plug-in determinism, MPE support, crash recovery, and memory and CPU on a device.

**macOS CI covers part of it:**
- `Tools/AUHostCheck` renders Apple's DLS synth (`aumu`/`dls `/`appl`) through the kernel callback live-style (256-frame blocks) and offline (4,096). They must match within ±0.5 dB envelope (design test 7); in practice they should be bit-equal.
- The UI tests use AUSampler (`--auv3-fixture`).

## A4. iPad layout

### A4.1 Principles

- **iPhone unchanged.**
  - The root of `StudioView.body` (`StudioView.swift:110`) switches once: `TabletLayout.decide(idiom:width:height:)` returns `.phone` on every iPhone and on iPad windows narrower than 700 pt, and then the current view tree renders as it does today.
  - Pro Max landscape is 932–956 pt wide, so a width-only rule (the design's §4.1) would change iPhones. The idiom guard prevents that.
- **iPadOS 26 windows resize freely**, so classes come from the window width (design §4.1): regular 700–1,099 pt, wide ≥ 1,100 pt. The inspector is a column at ≥ 1,000 pt and a sheet below.
- **One scene:** `UIApplicationSupportsMultipleScenes` stays false, because there is one kernel and one session (owner question D8).

### A4.2 Structure (`App/Tablet/`)

```text
┌──────────────── top bar: mark · title · tempo/key · room strip · Undo/Redo · Search/Export (own glass container) ───────────────┐
│ ┌ sidebar (optional, 300) ┐ ┌──────────── workspace: Grid 8/16 bars · Jam 2 columns · Mixer all strips ───┐ ┌ inspector 360/400 ┐ │
│ │ song form, tracks,      │ │                                                                            │ │ luzPanel content: │ │
│ │ stems, room             │ │                                                                            │ │ sound, chord,     │ │
│ └─────────────────────────┘ └────────────────────────────────────────────────────────────────────────────┘ │ mix, stems, room  │ │
│ keyboard dock (InstrumentKeyboard, 3–4 octaves, ⌘⇧K)                                                       └───────────────────┘ │
└──────────────────── console capsule ≤ 720 pt: counter · Play · Rewind/Record/Loop · tabs (own glass container) ────────────────┘
```

| File | Role |
|---|---|
| `TabletStudioView` | The shell, built from the same `Session`, workspaces and bar components (`header`, `transport`, `StudioTabBar`) as the iPhone |
| `TabletPresentation` | Maps each `Session.Sheet` (`Session.swift:104` + the design's new cases) to `.panel`, `.page`, `.form` or `.fullScreen` (design §4.6). `luzPanel(isPresented:)` = `.inspector` at ≥ 1,000 pt, else the iPhone sheet. The workspace shrinks; nothing overlays tracks, pads or faders |
| `TabletKeyboardDock` | `InstrumentKeyboard` full width, playing the selected track. QWERTY musical typing (A–K white keys, W E T Y U black, Z/X octave) through `.onKeyPress` when "Play from the keyboard" is on (`jam.qwerty`) |
| `TabletCommands` | `.commands` in the `WindowGroup` (`LaGrillaApp.swift:14`): File, Edit, Song, Track, Transport, View, Room menus per design §4.7, shown by iPadOS 26's menu bar and the ⌘ overlay. On iPad, `StudioKeyCommands` (`StudioView.swift:587-611`) is disabled to avoid duplicate labels; on iPhone it stays as it is |

**Grid** gets a `GridMetrics` environment value:
- default bars across: 4 on phone (today's `min(4, …)` at `GridView.swift:288`), 8 regular, 16 wide;
- label column 72 / 132 / 148;
- row heights per design §4.3.

The phone values are today's constants, so iPhone pixels do not change.

### A4.3 Pointer and trackpad

- `.hoverEffect(.highlight)` on clips, cells and buttons; none on pads, which are instruments.
- Clip edge resize zones of 8 pt, with a resize pointer shape if iPadOS 26 offers one (design question 9), else highlight only.
- Secondary click = the existing `contextMenu`.
- Pointer drag on the ruler selects bars; ⇧-click extends.
- Two-finger scroll moves through bars; pinch and ⌘-scroll zoom through the existing `TimelineZoom`.
- ⌥-drag on a fader gives ×0.1 fine control; double-click resets.

### A4.4 Glass and accessibility on iPad

The 58 rules (BUILD61_DESIGN rule 4):
- every floating bar has its own `GlassEffectContainer`, at most one per bar, never one for the screen;
- **no `.interactive()` glass around buttons or menus**;
- one accessibility element per segment (`StudioSegments`, speed chips, stem picker, mastering targets);
- bars are `safeAreaBar` only;
- the inspector is matte with the system toolbar.

### A4.5 Project settings (step 0)

- `TARGETED_DEVICE_FAMILY: '1,2'` (`project.yml:62`).
- `UISupportedInterfaceOrientations~ipad` with all four orientations.
- No `UIRequiresFullScreen`, which iPadOS 26 deprecates.
- iPad screenshots for the store, 13″ and 11″ (design §13).
- "Designed for iPad" on Apple-silicon Macs: checked once after the layout lands; availability is owner question D8.

## A5. Mastering 2.0

### A5.1 Model (`Mastering.swift`)

```swift
public struct Mastering: Codable, Equatable, Sendable {
    public enum Target: String, Codable, CaseIterable, Sendable { case streaming, appleMusic, club, podcast, custom }   // −14, −16, −9, −16 LUFS (design §5.2)
    public enum Glue: Int, Codable, Sendable { case off, soft, medium, dense }
    public enum Character: String, Codable, Sendable { case neutral, warm, bright, dense, spacious }
    public var target: Target; public var customLUFS: Double?          // −20…−6
    public var ceilingDBTP: Double                                      // −1.0 (club: owner D9)
    public var glue: Glue; public var width: Double; public var bassMono: Bool   // 0…1.5; mono below 120 Hz
    public var character: Character; public var characterAmount: Double          // 0…1
    public var gainDB: Double                                           // make-up from the analysis; stored, so live = export
    public var measured: MasteringMeasurement?                          // revision, LUFS-I, TP, LRA, correlation, loudest 8 bars, matchDB
}
```

**Old songs:**
- `nil` = classic: the 58 glue, master gain and limiter as they are.
- `MasterTarget` (`MasterAndExplain.swift:5-8`) gains `.podcast` and maps to `Mastering.Target`.
- `MasterTweak` words (`MasterTweaks.swift`) change character and intensity while mastering is on.

**One glue value with two entry points** (design §5.1): while `mastering != nil`, the studio-mix glue toggle edits `mastering.glue` (off ↔ soft) and the kernel runs the multiband. Without mastering it edits `studioMix.glue`, the 58 behaviour.

### A5.2 Kernel master stage (`Master2.cpp`, `include/GrillaMaster2.h`)

The stage sits after the master EQ and **in place of** the 58 glue and the sample-peak limiter when enabled. The call site goes in at `GrillaKernel.cpp:1693-1698` in step 0.

1. **Crossover:** LR4 at 120–400 Hz and 1.5–6 kHz. The bands sum flat (±0.05 dB) and are allpass-matched.
2. **Glue per band:** stereo-linked RMS, attack and release per band, ratios 1.5–3:1, thresholds relative to the band's slow loudness (like the 58 glue, `GrillaKernel.cpp:686-728`). Off → bands summed without gain.
3. **Character:** a low shelf and a high shelf plus a mid bell, scaled by the amount.
4. **Width:** mid/side, side × width on the mid and high bands; the low band is mono when `bassMono` is set.
5. **Make-up gain:** `gainDB`.
6. **True-peak limiter:** a **C++ port of `TruePeakCeiling`**, the same phases (`LoudnessMeter.truePeakPhases`), the same hold 16, look-ahead 8 and attack sr/500, the same 80 ms release, aiming 0.15 dB under the ceiling (`ExportTruePeak.swift:15-24`, `:68-118`).
7. The fader and the clamp come after, as today. The ±0.98 clamp (`GrillaKernel.cpp:1700`) is never reached at −1 dBTP.

**Disabled = bit-identical.**

- `lg_master_latency` = the limiter look-ahead + the true-peak latency (8 + 16 + 96 frames at 48 kHz). `OfflineRenderer` drops it.
- The Swift `TruePeakCeiling` stays at the end of studio exports as a guard. It never engages after the C++ stage, so its gain is exactly 1 and the bytes pass unchanged (`ExportTruePeak.swift:11-13`).
- Stems export leaves mastering off, as with glue.
- **Live meters:** `lg_master2_meter` gives momentary and short-term LUFS (K-weighting in C++), true peak, correlation, and the reduction per band, read at 30 Hz for `LoudnessMeterStack`. Integrated LUFS and LRA come from the offline measurement.

### A5.3 Loudness targets

"Measure the whole song" (`master.measure`):

1. An offline render at 48 kHz with mastering bypassed: integrated LUFS, LRA (EBU 3342, added to `LoudnessMeter`), true peak, correlation, and the loudest 8 bars (short-term maximum).
2. g₀ = target − LUFS; render with mastering at g₀; correct once by the difference. Usually 2 renders, about 8 s each for 4 minutes on A13 (estimate).
3. Store `gainDB` and the measurement, stamped with the revision. An edit after the measurement shows "Measure again".
4. If the limiter needs more than 6 dB, the existing "tooLoud" advice applies (`MasterAndExplain.swift:31-35`).

### A5.4 A/B at matched loudness

- The measurement also yields `matchDB` = LUFS(B) − LUFS(A).
- Live A/B calls `lg_master2_bypass(k, bypass, matchGainDB)` with a 30 ms crossfade, and **only attenuates** the louder side, the rule of `StudioMixAudition` (`StudioMix.swift:118-123`).
- "Loudest bit / This part / Whole song" choose the loop range (design §5.6).
- If matching is not within 0.5 LU, the 58 string `studio-mix.unmatched` appears.
- "As the reference" (design §5.5) is second queue and not designed here.

## A6. Small items

### A6.1 MIDI hardware test plan (adds rows to `docs/release/DEVICE_ACCEPTANCE.md` and `docs/MIDI_QA.md`)

| Device | Checks |
|---|---|
| USB class-compliant keyboard | Hot-plug and unplug, channel filter, velocity curve, sustain CC64, pitch bend, MIDI learn (CC → gain/pan/filter), Panic, background disconnect |
| BLE controller | Pairing through the picker, reconnect after sleep, note-on → sound latency (piezo or microphone method of `scripts/device/pad_latency.py`), jitter p95 |
| MPE controller | Per-note bend ±48 st, pressure, legato on mono tracks; **into an AU track** (`scheduleMIDIEventListBlock`) |
| MIDI out | Notes and clock (24 PPQN) to a DAW on a Mac over USB/network MIDI: drift over 10 min ≤ 1 ms/min, Start/Stop/SPP |
| AU tracks (new) | Controller → AU latency = D + the device's own; recording compensation lands notes on the grid ±5 ms |
| Room (new) | A controller on a guest plays locally; a recorded take appears for everyone |

Each cell records the device, iOS version, route, result and evidence file (`docs/evidence/`).

### A6.2 DAW import validation

The analyst assigned the MuseScore CLI check to build 60. If BUILD60_ARCHITECT does not include it (D60-8), group M adds `scripts/ci/daw_import.sh`:
- MuseScore 4 AppImage headless: `mscore -o out.mid/out.pdf song.musicxml`; compare note counts and measures with our export.
- The DAWproject XML is validated against the official XSD.
- Bitwig (Linux) and Studio One are manual, recorded in the protocol.
- Stems are checked for sample alignment with `scripts/verify_exports.py`.

### A6.3 Profiling plan for old iPhones (SE 2, 11) — `docs/release/PERFORMANCE_PLAN.md`

**Tools:**
- `os_signpost` intervals (`OSSignposter`, subsystem `com.alexgazin.LaGrilla`, category `perf`) around: song open, bank decode, stems segment, hosted render, room apply, export block;
- `xctrace` templates Time Profiler, Allocations, VM Tracker and Energy Log, scripted in `scripts/device/profile.sh`;
- the kernel's `lg_output_timing_read`, `lg_overflows` and `lg_stream_stats`;
- `phys_footprint` through `task_vm_info`;
- XCTest hitch metrics for Grid scrolling.

| Scenario | Budget on A13 |
|---|---|
| Dense song (8 tracks, full packs, studio mix, mastering) playing for 10 min | 0 overloads at 256 frames; render callback p99 ≤ 60 % of the buffer; footprint ≤ 600 MB |
| Stems separation, 3-minute song | ≤ 6 min, ≤ 350 MB peak, thermal not `.critical` |
| 2 AU tracks + 6 built-in | 0 overloads; per-call p99 < 0.5 ms |
| Practice at 0.5× with 4 stems | 0 overloads; the stretcher ≤ 15 % of a core |
| Room, 4 devices, 30 min | Drift ≤ 5 ms; apply ≤ 5 ms per batch; 0 lost edits |
| Grid on a 128-bar song: scroll and zoom | Hitch ratio ≤ 5 ms/s |
| Export of a 4-minute WAV + stems | ≤ 40 s |

**Degradations on A13:** at most 2 AU tracks recommended, the cheaper Signalsmith preset, stems with 2 threads, the 160 MB instrument budget (59).

---

# B. Test plan that runs on Linux

Everything below runs in `scripts/test_audio.sh` (C++) or `scripts/test_domain.sh` (`swift test`) unless marked. The UI-test arguments are the design's (§12): `--stems-fixture`, `--stems-model`, `--room-transport=loopback`, `--room-fixture`, `--auv3-fixture`, `--master-fixture`.

## B1. Kernel and front (C++)

| Test | Proves |
|---|---|
| `hosted_instrument_test` | A C++ fake synth (sine and click) through the callback: note-ons land at the exact frame across sub-block boundaries; note-offs from durations; sustain; stop, seek, loop seam and panic send all notes off; GM mapping for drum pads; event-buffer overflow is counted, never a crash |
| `hosted_pdc_test` | An internal kick and a hosted kick on the same tick sum **sample-aligned** for L = 0, 37 and 1,000; two slots with different latencies align; D = 0 is byte-identical to the build-60 goldens; a D change while stopped and at a loop seam crossfades |
| `hosted_parity_test` | Render with blocks of 64, 256, 1,000 and 4,096 frames → identical output; synchronous (export-like) equals threaded |
| `hosted_rt_test` | The `operator new` hook (`Tests/render_stress_test.cpp:15-16`) proves 0 allocations with 4 slots; detach while playing, then `released` |
| `tempo_trim_test` | Trim 1 is bit-identical; a ±0.2 % trim re-bases without a tick jump; audio clips follow |
| `render_front_test` | A start at host time lands at the exact frame inside a block; a stop likewise; an idle front is bit-identical to `lg_render_midi`; practice r = 0.5 doubles the duration ±1 block; a 440 Hz sine stays within ±2 cents; transpose +3 st gives 523.3 Hz ±3 cents; the seek pre-roll has no click (> 6 kHz burst ≤ +6 dB, the 59 rule); 0 allocations in `process` |
| `master2_test` | Disabled is bit-identical; the crossover sums flat ±0.05 dB from 20 Hz to 20 kHz; width 0 gives mono; bass mono below 120 Hz removes the side; LUFS targets reached within ±0.5 LU on 3 fixtures; true peak ≤ −1.0 dBTP measured 4× oversampled; `lg_master_latency` is exact |
| `render_stress_test` (extended) | 64 voices + 48 streams + 4 slots + master2 + front: 0 allocations, no overflow |

## B2. Stems (C++, `StemsDSP`)

| Test | Data | Threshold |
|---|---|---|
| `stems_lgdm_test` | Fixture headers: good, truncated, misaligned, wrong hash, unknown version | Refused safely; `mmap` closes |
| `stems_stft_test` | Noise and sines | iSTFT(STFT(x)) ≤ 1e-6; equals PyTorch `_spec` / `_ispec` goldens ≤ 1e-5 |
| `stems_layers_test` | **Real-weight subset** `Tests/Fixtures/stems/htdemucs-subset.lgdm` (≈ 3 MB: first frequency and time encoder levels, one cross-transformer layer) with PyTorch layer outputs | ≤ 1e-5 relative |
| `stems_tiny_test` | **Tiny HTDemucs**: the same architecture flags, channels 4, depth 2, 1 transformer layer, seeded random weights made by the reference PyTorch class (≈ 300 KB), 20 s input | Every segment and the overlap-add ≤ 1e-4 absolute against `apply_model(shifts=0, overlap=0.25)` |
| `stems_gemm_test` | Random shapes | Portable GEMM against a naive loop; on macOS CI also against Accelerate ≤ 1e-5 relative |
| `stems_memory_test` | Tiny model with a counting arena | Peak bytes follow the analytic formula (the A1.4 table) within 10 %; zero allocations after segment 1 |
| `stems_resume_test` | Kill after segment k (checkpoint), restore | Output byte-identical to an uninterrupted run |
| `stems_resample_test` | Sweeps | 44.1 ↔ 48 kHz passband ±0.05 dB to 20 kHz, stopband ≥ 100 dB, delay compensated |
| `stems_parity_test` (nightly `stems-parity.yml`; also run once at the gate) | The full `.lgdm` from the pack server, cached by sha256; 10 synthetic clips × 30 s | C++ against PyTorch SNR ≥ 50 dB; per-stem SDR within 0.1 dB of PyTorch's |
| `stems_sdr_test` (same job) | **Synthetic mixes** rendered through our kernel from CC0 instruments: recorded kits, CC0 bass, piano, strings or guitar for "other", and the 59 VoiceCorpus singer for "vocals" | SDR = 10·log10(Σs²/Σ(s−ŝ)²) per stem ≥ PyTorch's value at the gate minus 0.1 dB (tracks the port, not the domain gap); Σ stems ≈ mix residual ≤ −30 dB |

`scripts/stems/make_goldens.py` produces the subset, the tiny model and its outputs. It runs outside the repo with torch; only the small fixtures (≤ 5 MB in total) are committed.

## B3. Domain (`swift test`)

| Suite | Covers |
|---|---|
| `StemSeparationTests` | Segment plan (31 for 3:00), ETA rounding, budgets by class, space formula, job state machine (queued → waiting for model → separating → stopped → resumed → ready / failed) |
| `StemLibraryTests` | Record codec, layout paths, remove stems vs remove all, `.stem` asset resolution, portable export excludes stems by default, re-link by (source, model, kind) |
| `StemProjectTests` | Project from a fixture stem set: tracks, tempo and key from fixture analysis, a range for > 128 bars, 2-track layout, `validate()` passes, schema bump only when stems exist |
| `StemNotesTests` | Bass octave rule; a chord draft from a fixture signal; range clipping to 300 s |
| `ModelPackTests` | A model pack (`kind: "model"`, a tiny `.lgdm`) through `LocalFolderPackSource` → verify → install; a bad hash fails; `models.json` parsed apart from `packs.json`; 59 instrument packs unchanged |
| `RoomCodecTests` | Every message round-trips; frames > 4 MB, unknown types and versions are refused; a fuzz of 10,000 random byte frames never crashes |
| `RoomOpsTests` | Diff → apply = identity on a kitchen-sink project (every optional field set); `replaceChildren` for bulk; tombstones; **completeness** over `Project` coding keys |
| `RoomConvergenceTests` | `RoomLoopback`: a virtual clock with latency, jitter, bandwidth and disconnects; 4 participants run 2,000 random edit scripts (notes, chords, clips, tempo, tracks, deletes) → at quiescence every `displayed` equals the host, `validate()` holds, every op is applied or rejected with a reason, none silently lost |
| `RoomReconnectTests` | Rejoin inside the log (replay) and outside it (merge): conflicts keep the room, pre-merge copy recorded, report counts |
| `RoomUndoTests` | Own-only undo; "already changed" refusal |
| `RoomClockTests` | Offset ≤ 1.5 ms with 2–6 ms RTT and ±2 ms jitter; drift regression ±2 ppm; PI trim converges ≤ 5 ms in 10 s and holds 30 min with ±50 ppm audio-clock error (simulated) |
| `RoomHandshakeTests` | The state machine with an injected `RoomCrypto` (a deterministic test cipher): code derivation, admit/deny, QR token single use, replay refusal. **The CryptoKit adapter is tested on macOS CI** |
| `PluginInstrumentTests` | Limits (4), validation, stand-in choice by role, freeze staleness stamp, merge and remix behaviour |
| `Mastering2Tests` | Targets, glue/studio-mix single value, measurement stamp staleness, two-pass gain math, match-gain rule (attenuate only) |
| `TruePeakParityTests` | The C++ true-peak stage against the Swift `TruePeakCeiling` on the same signals → gains equal ≤ 1e-6 |
| `TabletLayoutTests` | `decide(idiom:width:height:)`: every iPhone size and orientation → `.phone`; iPad 699/700/999/1,000/1,099/1,100 pt; `GridMetrics` phone values equal today's constants |
| `Build61CompatibilityTests` | Build-57/58/59 goldens and build 60's byte-identical; JSON without new keys; old remix links byte-identical |

## B4. Not testable on Linux (device or macOS CI)

| Item | Where tested |
|---|---|
| Accelerate GEMM speed, stems on A13–A18, memory, thermal, `BGContinuedProcessingTask` | Device, the gate in §A1.6 |
| AVAudioFile decode of MP3/AAC/video; protected files | Device and simulator UI tests with fixtures |
| AUAudioUnit, out-of-process IPC, real plug-ins | Device; macOS `AUHostCheck` with DLS; simulator AUSampler |
| Network.framework, Bonjour, AWDL, the local-network prompt, real Wi-Fi drift | Two simulators on macOS (loopback over localhost) for the adapter; devices for drift and the prompt |
| CryptoKit adapter | macOS `swift test` |
| iPad UI, pointer, menu bar | iPad simulators in `ios.yml` (`Build61iPadUITests`, design §12); pointer on a device |
| Output-latency convention for the room start | Device, two iPhones with a microphone and click |

---

# C. Work split

## C1. Step 0 "contract" (one person, before the fork; after build 60 merges)

**1. Goldens.** Run the build-57, 58 and 59 goldens and build 60's own unchanged. If build 60 did not add `Fixtures/Build60Golden/` (audio-track chains, comp, harmonies), add it: songs with every build-60 feature, notes JSON and per-platform WAV sha.

**2. Headers with no-op stubs:**

```c
// GrillaHosted.h — 61 · hosted instruments (AUv3) played by the kernel's sequencer.
enum { LG_HOSTED_SUBBLOCK = 128, LG_HOSTED_SLOTS = 4, LG_HOSTED_EVENTS = 512, LG_HOSTED_MAX_LATENCY = 8192 };
typedef struct { int32_t frame; uint8_t status, data1, data2, cable; } LGHostedEvent;          // frame 0…127 in the sub-block
typedef struct { double bpm, beat, loopStartBeat, loopEndBeat; int64_t sampleTime; int32_t playing, looping, changed; } LGHostedTransport;
// Rendering thread; once per sub-block per attached slot, after the kernel sequenced it. Writes `frames`
// samples (silence on failure) and returns 1, or 0 on failure (counted). No allocation, locks or I/O.
typedef int (*LGHostedRender)(void *context, int32_t slot, const LGHostedTransport *transport,
                              const LGHostedEvent *events, int32_t count, float *left, float *right, int32_t frames);
// Control thread. The slot plays the track with `identity`; latency/tail in frames. While any slot is
// attached every other source is delayed by D = LG_HOSTED_SUBBLOCK + the largest latency (0 = bit-identical).
int lg_hosted_attach(LGKernel *k, int32_t slot, uint64_t identity, int32_t latencyFrames, int32_t tailFrames,
                     LGHostedRender render, void *context);
int lg_hosted_detach(LGKernel *k, int32_t slot);      // sends all-notes-off first
int lg_hosted_released(LGKernel *k, int32_t slot);    // 1 once the render thread no longer uses the context
int lg_hosted_compensation(LGKernel *k);              // D in frames
typedef struct { uint64_t calls, failures, events, dropped, sleeps; uint32_t worstMicroseconds; } LGHostedStats;
int lg_hosted_stats(LGKernel *k, int32_t slot, LGHostedStats *stats);
// Tempo trim for the room (0.998…1.002, re-based without a jump; 1 = bit-identical) and a lock-free sample
// of where the transport was at the last block start.
int lg_tempo_trim(LGKernel *k, double ratio);
typedef struct { uint64_t hostTime; double tick; int32_t playing; } LGTransportSample;
int lg_transport_sample(LGKernel *k, LGTransportSample *sample);

// GrillaFront.h — 61 · between the audio callback and the kernel: scheduled transport and practice stretch.
typedef struct LGFront LGFront;
LGFront *lg_front_create(double sampleRate, int maxFrames);           // control thread
int lg_front_schedule(LGFront *f, uint64_t hostTime, double tick, int play);   // room start/stop at a host time
int lg_front_practice(LGFront *f, float rate, float semitones, int click, int cheaper);   // 1, 0 = off
int lg_front_gain(LGFront *f, float gainDB);                          // "sound on host only" mutes guests
double lg_front_position(LGFront *f, LGKernel *k);                    // tick heard now (stretch latency removed)
void lg_front_render(LGFront *f, LGKernel *k, LGMIDIHub *hub, uint64_t hostTime, double hostTicksPerSecond,
                     float *left, float *right, int frames);          // NULL/idle → lg_render_midi, bit-identical
void lg_front_destroy(LGFront *f);

// GrillaMaster2.h — 61 · mastering 2.0 on the mix bus (in place of glue + limiter when enabled).
typedef struct { float lowHz, highHz; float thresholdDB[3], ratio[3], attackMs[3], releaseMs[3];
                 float lowShelfDB, midDB, highShelfDB, width; int32_t bassMono; float gainDB, ceilingDBTP; int32_t enabled; } LGMaster2;
int lg_master2(LGKernel *k, const LGMaster2 *settings);               // adopted at the next block, 20 ms crossfade
int lg_master2_bypass(LGKernel *k, int bypass, float matchGainDB);    // live A/B, attenuate-only, 30 ms
int lg_master_latency(LGKernel *k);                                   // limiter + true-peak look-ahead frames
typedef struct { float momentaryLUFS, shortTermLUFS, truePeakDBTP, correlation, reductionDB[3]; } LGMaster2Meter;
int lg_master2_meter(LGKernel *k, LGMaster2Meter *meter);

// GrillaStems.h — 61 · HTDemucs v4 (4 stems), worker threads only.
typedef struct LGStemsModel LGStemsModel; typedef struct LGStemsJob LGStemsJob;
typedef struct { char architecture[32]; int32_t rate, sources, segmentFrames; int64_t parameters; char sha256[65]; } LGStemsModelInfo;
typedef struct { int32_t threads, attentionRows; float overlap; int64_t memoryLimitBytes; } LGStemsOptions;   // 2, 256, 0.25, 0
LGStemsModel *lg_stems_open(const char *lgdmPath, int verifyPayload);   // mmap
int lg_stems_info(const LGStemsModel *m, LGStemsModelInfo *info);
void lg_stems_close(LGStemsModel *m);
LGStemsJob *lg_stems_job_create(LGStemsModel *m, int64_t frames44k, float mean, float std, const LGStemsOptions *o);
int lg_stems_job_segments(const LGStemsJob *j);
int64_t lg_stems_job_segment_start(const LGStemsJob *j, int index);
// Input: interleaved stereo [start, start + segmentFrames) (zeros past the end). Output: frames that became
// final, stems in model order (drums, bass, other, vocals), each interleaved stereo; returns their count.
int64_t lg_stems_job_run(LGStemsJob *j, int index, const float *input, float *out, int64_t capacity, int64_t *firstFrame);
int64_t lg_stems_job_flush(LGStemsJob *j, float *out, int64_t capacity, int64_t *firstFrame);
int lg_stems_job_save(const LGStemsJob *j, const char *path);
LGStemsJob *lg_stems_job_restore(LGStemsModel *m, const char *path, const LGStemsOptions *o);
typedef struct { int64_t peakBytes; double lastSegmentSeconds; } LGStemsStats;
int lg_stems_job_stats(const LGStemsJob *j, LGStemsStats *s);
void lg_stems_job_destroy(LGStemsJob *j);
// Utilities shared with tests: resampler and CAF.
typedef struct LGResampler LGResampler;
LGResampler *lg_resampler_create(int32_t inRate, int32_t outRate, int32_t channels);
int lg_resampler_process(LGResampler *r, const float *in, int32_t frames, float *out, int32_t capacity);
void lg_resampler_destroy(LGResampler *r);
typedef struct LGCAFWriter LGCAFWriter;
LGCAFWriter *lg_caf_create(const char *path, int32_t rate, int32_t channels);   // Int16 + TPDF
int lg_caf_append(LGCAFWriter *w, const float *interleaved, int32_t frames);
int lg_caf_close(LGCAFWriter *w, char sha256Hex[65]);
```

**3. Kernel hooks in `GrillaKernel.cpp`,** each a no-op until its group fills it, so the goldens stay byte-identical:
- the hosted branch in `trigger`, `releaseVoice` and `midiEvent`;
- the sub-block call at the end of the per-sample loop;
- the internal/hosted split and the D delay at `:1653-1660` and `:1688`;
- the trim re-base in `ticksPerFrame` and the `:1581` tick math;
- the master2 branch at `:1693-1698`.

**4. Domain types with stubs and fields:**
- `StemSeparation.swift`, `StemLibrary.swift`, `StemProject.swift`;
- `RoomProtocol.swift`, `RoomOps.swift`, `RoomLoopback.swift` (protocol and transport shells);
- `PluginInstruments.swift` (`HostedInstrumentRendering`);
- `Mastering.swift`, `TabletLayout.swift`.
- New fields with `decodeIfPresent` and `validate`:
  - `Track.instrumentPlugin`, `Track.pluginFreeze`;
  - `AudioTrack.stem`;
  - `AudioAssetRecord.origin .stem` + `stem` (adapted to build 60's record);
  - `Project.mastering`;
  - `RenderReceipt.source` and `.plugins`;
  - `PackManifest.kind` and `.models`; `SoundPack.kind`.
- `Project.requiredSchemaVersion` = build 60's newest + 1 when stems, plug-in instruments or mastering are present.

**5. Call sites** (so groups never share these files later):
- `Session.withHistoryTransaction` → `roomObserver?.didCommit(before:after:)`;
- `Session.sync()` → `practiceOverlay` and `syncInstrumentPlugins()`;
- `Session.Sheet` gains `stems`, `stemMix`, `karaoke`, `stemNotes`, `room`, `roomPanel` (`Session.swift:104`);
- `AudioController`: the front in the source closure; `p.applyHosted(to:k)` and `p.applyMastering(to:k)` beside `applyDynamics` (`:621`, `:666`);
- `OfflineRenderer`: the `hosted:` parameter, the hosted and master latency drop, `applyMastering` (`:86-107`);
- `StudioView.body`: the `TabletLayout` switch (`:110`);
- `LaGrillaApp`: audio and video files in `onOpenURL` (`:83-88`), `lagrilla://room#…` and `.commands`.

**6. Build plumbing:**
- `Package.swift`: the `StemsDSP` target (C++17); `MusicDomain` depends on it.
- `scripts/test_audio.sh`: every new test with an `int main(){}` placeholder.
- `project.yml`: device family `1,2`.
- `Info.plist`:
  - `NSLocalNetworkUsageDescription`, `NSBonjourServices`;
  - `CFBundleDocumentTypes` `public.audio` and `public.movie` with `LSHandlerRank = Alternate` (design §1.1: Share without an extension, so no extra App ID);
  - `BGTaskSchedulerPermittedIdentifiers` += the stems id;
  - `UISupportedInterfaceOrientations~ipad`.
- Vendor Signalsmith (D60-3) and the demucs.cpp-derived file skeleton with LICENSES; Acknowledgements entries.

**7. Strings:** every RU/EN key of BUILD61_DESIGN in `Localizable.strings`, plus `InfoPlist.strings` for the local network text.

## C2. Groups (exclusive files)

| Group | Work | Owns |
|---|---|---|
| **A · Kernel: hosted slots and sync** | §A3.2 slots, events, PDC, sub-block calls; tempo trim and transport sample; the take-streaming fallback (D60-2) | `GrillaKernel.cpp`, new `HostedInstruments.hpp/.cpp`, `include/GrillaHosted.h`; `StreamEngine.*` + `GrillaStream.h` only if D60-2 is missing; `HostedKernel.swift` (`applyHosted`); tests `hosted_instrument`, `hosted_pdc`, `hosted_parity`, `hosted_rt`, `tempo_trim`, `render_stress` (extend), `sound_contract` (extend) |
| **S · Stems engine (C++)** | §A1.3–A1.6 port, `.lgdm`, resampler, CAF, the gate, parity CI | `Sources/StemsDSP/**`, `include/GrillaStems.h`, `Tools/StemsLab/**`, `scripts/stems/**`, `Tests/stems_*_test.cpp`, `Tests/Fixtures/stems/**`, `.github/workflows/stems-parity.yml` |
| **T · Stems in the app** | §A1.2, A1.4 runner, A1.5 model pack, A1.7, A1.9 | `StemSeparation.swift`, `StemLibrary.swift`, `StemProject.swift`, `StemNotes.swift`, `PackInstaller.swift`, `SoundPacks.swift`; app `AudioRuntime/StemSeparator.swift`, `StemSourceReader.swift`, `PackManager.swift`, `Features/StemsHomeView.swift`, `StemImportViews.swift`, `StemMixSheet.swift`, `StemNotesView.swift`, `SoundPacksView.swift` (model rows); `scripts/instruments/upload_packs.py` (models.json); docs/STEMS.md; tests `StemSeparation`, `StemLibrary`, `StemProject`, `StemNotes`, `ModelPack`; `UITests/Build61StemsUITests.swift` |
| **P · Practice and karaoke** | §A1.8 front, Signalsmith, overlays, lyrics alignment glue | new `RenderFront.cpp`, `include/GrillaFront.h`, `ThirdParty/signalsmith-stretch/**` (if not from build 60), `Tests/render_front_test.cpp`; `PracticeSession.swift` (domain: loop snapping, overlay); `Features/PracticePlayerView.swift`, new `KaraokeView.swift`; `UITests/Build61PracticeKaraokeUITests.swift` |
| **J · Room nearby** | §A2 | `RoomProtocol.swift`, `RoomOps.swift`, `RoomHost.swift`, `RoomClient.swift`, `RoomClock.swift`, `RoomUndo.swift`, `RoomHandshake.swift`, `RoomLoopback.swift`, `ProjectMerge.swift`; app `AudioRuntime/NetworkRoomTransport.swift`, `RoomCrypto.swift` (CryptoKit), `RoomController.swift`; `Features/RoomView.swift`, `RoomPanel.swift`, `RoomStrip.swift`, `ParticipantBadge.swift`, `PresenceOutline.swift`; tests `Room*`; `UITests/Build61RoomUITests.swift` |
| **U · AU instruments live** | §A3.1, A3.3–A3.6 | `Plugins.swift`, `PluginInstruments.swift`, `OfflineRenderer.swift`; app `AudioRuntime/PluginHost.swift`, new `PluginInstrumentHost.swift`, `PluginInstrumentOffline.swift`; `Features/Build54Views.swift` (`PluginsView` 2.0), `TrackSoundPicker.swift`, new `PluginScreen.swift`; `Tools/AUHostCheck/**`; tests `PluginInstrument`; `UITests/Build61PluginsUITests.swift` |
| **M · Mastering 2.0 and small items** | §A5, §A6 | new `Master2.hpp/.cpp`, `include/GrillaMaster2.h`, `Tests/master2_test.cpp`; `Mastering.swift`, `MasterAndExplain.swift`, `MasterTweaks.swift`, `LoudnessMeter.swift` (LRA, correlation), `ExportTruePeak.swift` (shared constants only); `Features/MasterAssistView.swift`, `LoudnessMeterStack.swift`; tests `Mastering2`, `TruePeakParity`; `UITests/Build61MasterUITests.swift`; docs `MIDI_QA.md`, `release/DEVICE_ACCEPTANCE.md`, new `release/PERFORMANCE_PLAN.md`; `scripts/device/profile.sh`, `scripts/ci/daw_import.sh` (if D60-8 is missing) |
| **I · iPad** | §A4 | `App/Tablet/**`, `TabletLayout.swift` (domain), `Features/GridView.swift` (metrics), `Features/InstrumentKeyboard.swift` (dock, QWERTY), `Features/MixerView.swift` and `Features/JamView.swift` (wide layouts, after build 60 merges); tests `TabletLayout`; `UITests/Build61iPadUITests.swift`; iPad CI destinations in `ios.yml` |

- **Touched only in step 0:** `Session.swift`, `StudioView.swift`, `AudioController.swift`, `LaGrillaApp.swift`, `Model.swift`, `AudioTracks.swift`, `AudioAssets.swift`, `Package.swift`, `test_audio.sh`, `project.yml`, `Info.plist`, `Localizable.strings` × 2.
- Each group's own lines in those files are added by step 0 as named, empty calls.
- **If headcount is short:** merge P into T and M into I. File ownership stays as listed.

## C3. Dependencies on build 60

| # | Build 61 needs | Assumed from build 60 | If build 60 does not deliver |
|---|---|---|---|
| D60-1 | Stereo audio tracks, 8 of them, takes ≤ 600.25 s (BUILD60_DESIGN §1.8); a stereo channel strip in the kernel; a take byte cap above 32 MB; Int16 takes (BUILD60_DESIGN's "10 min stereo ≈ 115 MB" implies 16-bit) | Yes, per the design | T raises the cap only for `.stem` records (≤ 128 MB). Stems need stereo lanes: without them a stem project cannot be built (blocker). Hosted tracks use the mid/side fallback (§A3.2) |
| D60-2 | Long takes not resident as Float32 (8 × 10 min stereo would be ≈ 1.8 GB) | Streamed, or Int16 resident | A adds `lg_audio_create_stream` on `StreamEngine` (a file-only slot, no bank) |
| D60-3 | Signalsmith Stretch vendored (doubles, loops) | Likely | P vendors it |
| D60-4 | Latency lab: measured output and input latency per route | Yes (BUILD60_DESIGN `settings.latency.lab`) | The room uses `outputLatency` only; the plug-in latency line says "not measured" |
| D60-5 | "Words under notes" (syllables on onsets) for karaoke alignment | Yes (`voice.words`) | Karaoke shows lines per section, untimed |
| D60-6 | New model types (chains, comp maps, harmonies, loops, players) registered for room ops and merged by `ProjectMerge` | — | J registers them; the completeness test makes the gap visible |
| D60-7 | Schema number | Build 60 bumps or not | Build 61 = build 60's newest + 1 |
| D60-8 | MuseScore CLI DAW check in CI | Analyst §11 assigns it to build 60 | M adds it (§A6.2) |
| D60-9 | New kernel stages on audio lanes (inserts, sends, tuning) placed so PDC can delay the internal sum after them | — | A places the D delay after build 60's lane strips (they are internal sources) |
| D60-10 | `GrillaKernel.cpp`, `Session.swift`, `MixerView.swift`, `AudioTracksView` ownership | Build 60 merges first | Build 61 step 0 starts only after the build-60 merge, rebasing the hooks |

## C4. Waves

1. **Step 0** (§C1). S starts the exporter and fixtures at once: they live outside the app tree.
2. **In parallel:**
   - S runs the gate on days 3, 7 and 10.
   - A delivers the slot API with a fake synth (day 3–4); U builds the host and UI against the stub and integrates after.
   - T builds the library, runner and UI against `--stems-fixture` and switches to `StemsDSP` once the day-7 gate passes.
   - P builds the front first; the room scheduling part is reused by J.
   - J does domain, loopback and handshake first, Network.framework and UI second.
   - M does the master stage and analysis.
   - I builds the shell, then panels per screen as groups land.
3. **Integration:**
   - import → separate → song → karaoke and practice;
   - AU + PDC + export parity (macOS `AUHostCheck`);
   - a room of 3 devices for 30 minutes with stems offered;
   - an iPad pass over every new screen;
   - mastering A/B.
4. **Release:** QA, one UI run (iPhone + iPad destinations), the `models.json` upload, **IPA 61 = the final IPA**.

## C5. Risks

**Stems**
- **Speed and memory are unmeasured on iPhones** (±2×). The gate decides; fallback by device class.
- **Thermal throttling** on long songs: pausing and one thread are mitigations.
- **Background time:** if `BGContinuedProcessingTask` is refused, the checkpoint makes "Minimize" honest.
- **Weights:** training data undisclosed (owner accepted), and MUSDB18 itself mixes licences. Disclosed.
- **Determinism:** differs across chips, so links use the source and model, never the stem hash.
- **The 128-bar limit:** owner question D1.

**Practice**
- Stretching the whole mix smears transients at 0.5×. Acceptable for practice; it is labelled "for practice only".
- CPU on A13: the cheaper preset.

**Room**
- Venue Wi-Fi with client isolation, AWDL with Bluetooth off, background suspension.
- The 4-digit code's man-in-the-middle odds (1 in 10,000 per attempt).
- Export-compliance wording (D7).
- Diff ops for huge edits (`replaceChildren`).
- Model drift: the completeness test guards it.

**AU**
- Calling `renderBlock` inside our source node is unverified: the day-3 gate, fallback F1.
- Third-party plug-ins crash, hang or report a wrong latency.
- PDC adds 2.7 ms + L to every source while an AU track exists.
- Stereo depends on D60-1.
- MPE support varies by plug-in.

**Kernel**
- Hooks inside the per-sample loop: every path is gated, and the goldens and the stress test hold.
- `GrillaKernel.cpp` is shared with build 60: step 0 starts after the build-60 merge.

**iPad**
- Free window sizes give intermediate widths: screenshots at 700, 1,000 and 1,100 pt.
- Duplicate key commands: hidden buttons are off on iPad.
- The resize pointer shape may not exist in SDK 26.

**Mastering**
- Two offline renders per measurement on long songs (≈ 16 s on A13, estimate).
- The C++ true-peak port must match the Swift stage exactly: `TruePeakParityTests`.

**Schedule**
- Eight groups plus device gates in the final build. The design's "cut first" list (§17) applies, plus F2 (freeze only) for AU and range-only stems.

---

# D. Questions for the owner

1. **Song length:** raise `maximumSongBars` from 128 to 256 in build 61 (kernel clamps, codecs, Grid), or keep "take a range" for longer songs? Proposed: raise; it is a contained change and most stem songs need it.
2. **CoreML stays "no"** for stems (C++ with Accelerate BLAS only, testable on Linux)? And on A13 (SE 2, 11), allow stems with an honest 4–6 minute wait, or hide them below a measured speed?
3. **Stems in shared project files:** leave them out by default (proposed, for rights and size) and include them only on an explicit toggle with a rights notice?
4. **Model pack hosting:** the Railway egress for 81 MB is about $0.004 per download. Upload `stems-model` to the pack server now, and move it to Apple-hosted when the paid account exists?
5. **AU limits:** at most 4 plug-in instrument tracks (2 recommended on A13)? If the day-3 device gate fails, prefer F1 (engine-level mix, gain and pan only) or F2 (freeze only)?
6. **Room:** 4 devices; no host migration (the room closes); live note sharing deferred? Anyone can press Play unless the host turns on "Only I control the transport"?
7. **Export compliance:** the room encrypts with CryptoKit in our own protocol. Please confirm in App Store Connect whether `ITSAppUsesNonExemptEncryption` can stay `false` (OS-provided crypto), or whether we answer the export questions.
8. **iPad:** one window only (no multiple scenes) for build 61? Make the app available on Apple-silicon Macs as "Designed for iPad" after a smoke check, or turn Mac availability off?
9. **Mastering club target:** −9 LUFS at −1 dBTP (proposed), or louder (−8) with −0.5 dBTP? Podcast at −16 LUFS added, as the design proposes?
10. **Device checks for the gates:** an iPhone 11 or SE 2 plus one A15+ iPhone for days 3 (AU) and 10 (stems), and two installed third-party AUv3 instruments of your choice.
