# Build 60 architecture: voice and the whole song

> Architect's design for build 60, 2 December 2026, read from local commit `e8ff5fd` (branch `qa59`, the whole of build 59). Owner's goal: «закрыть все наши минусы и слабые стороны и вывести приложение на максимально новый уровень». Scope and ranking come from [the analyst](BUILD60_ANALYST.md) §12.1. The style and kernel facts follow [the build-59 architect](BUILD59_ARCHITECT.md). No app code was changed; this document is the only file written.

## 0. Decisions at a glance

| Topic | Decision |
|---|---|
| Audio lane | The kernel's 54 audio lane becomes a **stereo strip**: clips → [live tune] → high-pass → 4-band EQ → de-esser → compressor → saturation → fader and pan → **post-fader sends** to the shared room (`lg_space`) and a new tempo delay. **8 lanes, 1,024 clips.** A lane with an all-zero strip plays the 54 code path, bit-identical. |
| Takes on disk | New takes are **CAF, Int24 PCM, mono or stereo, up to 600 s**, and **stream from disk** through a float-ring extension of the 59 `StreamEngine`. Nothing new is held in RAM. The 54/59 mono Float32 takes (≤ 120 s) keep their in-memory path, so old songs stay byte-identical. |
| Schema | **17** only when a song uses an audio-2.0 feature (strip, comp, harmonies, stereo or long takes, voice-take data, more than 4 audio tracks). Otherwise it stays 15 or 16, with no new keys. A 59 app therefore refuses a 60 vocal song safely, as 54 did. |
| Live input | An **`AVAudioSinkNode`** replaces the 1,024-frame tap. It feeds the record ring (`LGInput`, now stereo and 600 s) and a new kernel **monitor ring**, so the armed lane's chain and live tune run inside the render callback. Punch-in is a sample-exact crossfade at a tick. |
| Comping | Non-destructive **take groups**: every loop pass or punch pass is a take, and the comp is a list of tick ranges mapped to takes, with **10 ms equal-power crossfades**. Punch-in is a comp (old material, then the punched pass, then old material). Everything is one undo. |
| Pitch engines | **Own TD-PSOLA in C++** for live tune, harmonies, doubles and graph edits up to ±5 semitones. **WORLD** (modified BSD; CheapTrick, D4C and Synthesis fed with our pYIN f0) is the "studio quality" renderer for big shifts and formant edits, behind a **day-5 go/no-go gate**. **Signalsmith Stretch** (MIT) handles note-length edits and polyphonic takes. No Rubber Band (GPL), no SoundTouch (LGPL), no CoreML. |
| Live tune | A **kernel insert per lane** that runs on the monitor and on playback. It snaps to a 12-bit pitch-class mask (the song's key and `PitchSet`, which covers the 9 handpan scales) or to chord tones from the chord track. Its look-ahead is constant at 1/minHz (6.7–14.3 ms by voice range), reported, and compensated on playback. |
| Graph mode | Swift builds a 100 fps target-pitch curve from note edits stored in the project. C++ renders a cached take file, keyed by the dry take's sha and the edits. Live and export play the same file. |
| Harmonies | **Editable notes** (`HarmonyLine`) written from the chord track by rules. They are rendered offline from the lead's comped voice through PSOLA, with formant and timing spread, and play as clips on the parent's stereo lane. |
| Doubling | **Artificial:** a kernel ADT per clip: a position-addressable, seeded delay wander (15–30 ms) whose slope gives ±8–15 cents of detune; live equals export, even after a seek. **Real:** a second take from the comp, panned opposite. |
| Latency lab | The kernel plays a known chirp and **stamps its host time**. The input ring stamps capture host time. A C++ **GCC-PHAT** matched filter finds the lag, and the result is written to the existing per-route calibration (`Session.swift:33-37`). Touch→sound uses the acoustic tap method plus `lg_pad_at` stamps. A **64/128-frame mode** has a render-load monitor and automatic fallback. |
| Whole song | **Three heavy Claude calls** (song plan, guide melodies, lyrics draft) plus rules for sound, mix and master, through the existing relay. The estimate is ≈ $0.10–0.20 a song from our measured costs, and Claude never receives audio. An offline rules version is free. Everything lands as one undo and opens the vocal studio to sing. |
| Lyrics | **Monotonic DP alignment** of written syllables to sung notes, using onsets and consonant features from the 59 voice DSP. No speech recognition: Apple Speech has been gone since 59 (`822b1ed`). Lyrics export as MIDI lyric events and MusicXML (fixing `syllabic`). |
| Session players | `SectionBacking.players` (nil = classic): complexity and intensity per role, fills, kit pieces, ghost notes, bass locked to the kick, and **vocal space** from the vocal's activity. One deterministic pass in `Compiler.notes`, which can be frozen to notes. |
| Loops | About **2,000 note loops** generated in CI by a `LoopForge` executable target from our own engines and the CC0 catalog. They ship as compact JSON (≈ 2 MB), are inserted as patterns transposed to the song, and are released as CC0. |
| Conflicts | Each feature gets its own `.strings` table (`Vocal`, `Latency`, `WholeSong`, `Players`, `Loops`), as `Instruments.strings` did in 59. Step 0 edits every shared file once, and owners are exclusive after that. |

## 1. What exists today (verified in code)

| Area | Fact | Where |
|---|---|---|
| Audio lanes | 4 lanes, 128 clips, mono Float32 buffers copied into RAM, linear interpolation, clip gain and fades, lane gain, pan, mute | `GrillaKernel.cpp:258-266`, `:1661-1687`, `:1728-1765`; `GrillaKernel.h:319-328` |
| **Lanes are dry** | Lanes are summed into L/R **after** the track loop that builds `send` (`:1654-1660`), so the room never hears them. No EQ, dynamics or inserts. They still pass the master FX, EQ, glue and limiter (`:1688-1698`). | `GrillaKernel.cpp:1654-1698` |
| Track strips | EQ, drive, crush, sidechain and `reverbSend` exist only for the 8 MIDI buses | `GrillaKernel.cpp:809-820`, `:1654-1660`; `GrillaKernel.h:204-212` |
| Voice chain | EQ → compressor → de-esser, **offline on the control thread**, presets Podcast/Vocal/Warm | `VoiceChain.hpp:36-88`; `GrillaKernel.h:291-296` |
| Its users | Pad one-shots and the melodic sampler only. "Soft correction" resamples the whole sound, which changes its length. | `OneShotEditing.swift:14`, `:96`; `VoiceTreatment.swift:20-32`; `MelodicSamplerView.swift:163` |
| Domain limits | 4 tracks, 64 clips a track, 24 recordings a song | `AudioTracks.swift:67-70` |
| Take format | Mono Float32 CAF at 48 kHz, ≤ 120.25 s, ≤ 32 MB. sha256 reads the whole file, capped at 40 MB. | `AudioAssets.swift:11-21`, `:39-40`; `AudioTakeController.swift:107-118`; `VoiceCaptureController.swift:127-136` |
| Budget | Samples plus audio ≤ 116 MB a song | `Model.swift:458-461` |
| RAM | Every take is held **twice**: domain `[Float]` plus the kernel copy | `AudioController.swift:131-138`; `GrillaKernel.cpp:1731-1732` |
| Microphone | `installTap` with 1,024 frames (not real time), downmix to mono, ring ≤ 120.25 s, `.playAndRecord` / `.measurement` | `LiveMicrophone.swift:158-163`, `:308`, `:323`, `:353`; `LiveInputBuffer.cpp:26`, `:56-59` |
| Latency compensation | A per-output-port value from 8+ taps; otherwise `inputLatency + outputLatency` | `Session.swift:33-37`, `:1536-1540`; `PlayingTools.swift:107-140`; `Editors.swift:749-772` |
| I/O buffer | 5.3 ms preferred (`setPreferredIOBufferDuration(0.0053)`) | `AudioController.swift:316` |
| Route advice | Typical latencies (Bluetooth 160 ms) and recording warnings | `AudioRouteAdvice.swift:35-58` |
| Studio room | The role table covers MIDI tracks only | `StudioMix.swift:20-32`, `:85-92`; `StudioDynamics.swift:69-84` |
| Voice DSP (59) | pYIN at 16 kHz in 10 ms frames, reference notes, onsets with features, a causal follower for a worker thread, ≤ 300 s | `GrillaVoice.h:26`, `:55`, `:80-120`, `:154-160` |
| 59 live monitor | Follower events hop through the main actor to MIDI | `VoiceLive.swift:93-117` (`:99`) |
| Streaming (59) | Int16 rings, slots bound to voices, `LGSampleBank` references, a synchronous offline mode | `StreamEngine.hpp:32-93`; `GrillaKernel.cpp:556-632`; `GrillaStream.h:30-38` |
| Lyrics | Syllables go to notes strictly in order. MusicXML writes only `begin` or `single`, so "лю-бо-вь" reads begin, begin, single. | `LyricsAndDAW.swift:59-64`; `SongTools2026.swift:148-151` |
| Backing | Texture × energy figures, drum shaping, transitions (fills) | `Backing.swift:197-222`, `:543-570`; `Transitions.swift:6-99`; `Compiler.swift:17-86` |
| Claude | Cached primer, song actions, `BackingPlan`, 19 tasks. The relay allows 16k max tokens and 50 requests per code per day by default. | `ClaudeTask.swift:152-210`; `ClaudeBacking.swift:38-79`; `server/claude-proxy/src/policy.js:3`, `:123-153` |
| Measured AI cost | Heavy Opus request ≈ $0.023–0.053; a cached repeat about a quarter of that | `docs/ai/CLAUDE_COMPOSER.md:55-84` |
| Scales | 9 handpan layouts and 7 plain scales | `HandpanScales.swift:51-67` |
| Glass (58 CI) | Interactive glass only on a glass shape that is itself the control; one `GlassEffectContainer` per bar | `Theme.swift:102`, `:508`; `StudioView.swift:36`, `:74`; commit `6ceb2d8` |
| Goldens | 57 and 58 have WAV-sha goldens. 59 has structural compatibility tests but **no WAV goldens**. | `Fixtures/Build57Golden`, `Fixtures/Build58Golden`; `Build59CompatibilityTests.swift` |

---

# A. Design

## A1. Audio track 2.0

### A1.1 Domain model (all new fields nil-safe)

```swift
// AudioTracks.swift (V) — new fields on AudioTrack; nil = the 54 behaviour, no key written.
public enum AudioTrackKind: String, Codable, Sendable { case vocal, instrument }
public enum InputChannels: String, Codable, Sendable { case first, second, mix, stereo }   // nil = first (mono)
public var kind: AudioTrackKind?            // vocal: presets, harmonies, vocal space, lyrics
public var input: InputChannels?            // .stereo makes the track 2-channel
public var inserts: AudioInsertChain?       // nil = dry
public var sends: AudioSends?               // nil = dry (old tracks); a non-nil value with room == nil follows the studio
public var tune: LiveTuneSettings?          // nil = off (A2)
public var takeGroups: [TakeGroup]?         // comping (A1.5)
public var harmonies: [HarmonyLine]?        // A3
public var double: DoubleSettings?          // A3
// AudioClip: new optional fields
public var pan: Double?                     // inside a stereo lane
public var fadeShape: FadeShape?            // nil = linear (54); .equalPower for comp seams
// AudioAssetRecord (AudioAssets.swift): new optional fields
public var channels: Int?                   // nil = 1
public var encoding: AudioEncoding?         // nil = float32 (54/59 CAF); .pcm24 = 60 takes
```

```swift
// AudioInserts.swift (V)
public enum VocalChainPreset: String, Codable, CaseIterable, Sendable { case clean, pop, rap, warm, radio, lofi }
public struct AudioInsertChain: Codable, Equatable, Sendable {
    public var preset: VocalChainPreset?     // the starting point; edits below override it
    public var highPassHz: Double?           // 20…400
    public var eq: StudioEQ?                 // the 58 four-band model, reused
    public var deesser: DeEsser?             // frequency 3–10 kHz, threshold −50…0 dB, max reduction 0…12 dB
    public var compressor: Compressor?       // threshold, ratio 1–20, attack 0.1–100 ms, release 10–1000 ms, knee, makeup
    public var saturation: Double?           // 0…1
    public var bypass: Bool?
}
public struct AudioSends: Codable, Equatable, Sendable { public var room: Double?; public var delay: Double? }   // 0…1
```

**Limits for schema-17 songs:** 8 audio tracks; 128 clips a track; 96 recordings a song; 32 takes a group. Takes are ≤ 600.25 s, Int24, mono or stereo, at 44.1 or 48 kHz, ≤ 180 MB each. Audio assets total ≤ 3.5 GB, which keeps the portable zip under its `UInt32` offsets (`ProjectArchive.swift:43-62`). Samples have their own 48 MB budget instead of the shared 116 MB (`Model.swift:458-461`). Schema-15/16 songs validate exactly as today.

**Schema rule** (`AudioTracks.swift:43-49`): `requiredSchemaVersion` is 17 if any audio track has a non-nil 60 field, any asset has `encoding` or `channels`, `voiceTakes` exists, or there are more than 4 audio tracks. Otherwise it is 16 with audio tracks and 15 without. `newestSchemaVersion` becomes 17.

**Studio room for audio** (`StudioMix.swift`, V): `roomSend(audioTrack:)` returns 0 when `sends == nil`. That keeps **59 songs with the studio on and audio tracks byte-identical**: those lanes were dry and stay dry. Tracks created in 60 get `sends = AudioSends()`, which follows the table: vocal 0.08/0.16/0.24 and instrument 0.08/0.18/0.30 for dry, a little and spacious. An own value wins.

### A1.2 Takes on disk and streaming

- **Recording format:** CAF LPCM, Int24 packed little-endian, 1 or 2 channels interleaved, written by a new `TakeSink` on the drain worker (A). `VoicePCMSink` (`VoiceCaptureController.swift:127-160`) stays for voice→MIDI. Ten minutes of stereo at 48 kHz is ≈ 173 MB. A free-space check before arming needs planned bytes + 500 MB.
- **No whole-file reads:** a streaming SHA-256 (`lg_sha256_begin/update/end`, extracted from `AssetHash.cpp`) and a header-only CAF check (`lg_take_check`) replace `Data(contentsOf:)` in `AudioTakeIO.result` (`AudioTakeController.swift:108-117`) and `ProjectStore.assetURL` (`ProjectStore.swift:334-338`) for v2 assets. v1 assets keep their exact checks.
- **Kernel playback:** an `LGTakeFile` handle (refcounted, read-only fd, as `LGStreamFile`, `StreamEngine.hpp:21`) plus **take stream slots**. The `StreamEngine` gains a second slot pool with **float rings**, and the reader converts Int24 or Float32 into float. The pool holds 48 slots × 16,384 frames × 2 channels ≈ 6.3 MB, with 4,096-frame refills, the same reader thread and the same synchronous offline mode (`GrillaStream.h:18-20`). Slots are bound to clip streams, not voices, and the clip's take reference is released by the reader (the 59 rule `StreamEngine.hpp:7-9`).
- **Prefetch:** every block, the kernel posts a stream for each clip that starts within 0.5 s of the playhead, including across the loop seam (the snapshot knows `start`, `end` and `loop`). Comp seams and loop wraps are then always primed.
- **Prime before play:** on Play or a seek, the clips under the playhead are posted, and the transport starts on the first block where all of them hold ≥ 50 ms (bounded at 60 ms; then a 5 ms fade-in for a late one). This reuses the deferred start of `pendingInitialPlay` (`GrillaKernel.cpp:1516-1517`, `:1525`). Offline fills synchronously, so live equals export from any start when no underrun happens. The QA gate is 0 underruns with 20 ms of simulated I/O delay, as in 59.
- **Read math** is the 54 formula: `(offsetSeconds + into) × take.rate`, linear interpolation (`GrillaKernel.cpp:1667-1674`). A streamed clip and the same samples in RAM render byte-identically, which is a test.
- **Memory:** the 54 double copy (`AudioController.swift:131-138`) goes away for v2 takes. Exports read the files (`OfflineRenderer` gets an `AudioTakeSource`: memory for v1, files for v2).

### A1.3 Kernel: lanes, strip, sends, crossfades, ADT

New `AudioDSP/AudioStrip.hpp` (K):

- One `LaneStrip` per lane, preallocated in `LGKernel`.
- **Inserts in fixed order:** HPF (RBJ 2nd order) → tune slot (A2.2) → EQ (4 × `LGEQBand` through `eqDesign`, coefficient crossfade as `EQChannel`, `Equalizer.hpp:62-77`) → de-esser (the `voiceDeess` law, `VoiceChain.hpp:53-67`, with a stereo-linked detector) → compressor (feed-forward, peak/RMS detector, soft knee, gain computed every 8 frames and interpolated) → saturation (tanh with first-order ADAA, so a 10 kHz sine aliases under −60 dB) → fader → pan (mono: the 54 equal-power law; stereo: balance).
- **Sends** are post-fader and pre-pan: the room sends into `send` before the room runs (insert next to `GrillaKernel.cpp:1659`); the delay sends into a new `SendDelay.hpp` (tempo-synced dotted eighth or quarter, feedback 0–0.7, high cut, returned to the master before `fx.process`).
- **Clip mixing** on a stereo lane: per-clip pan; equal-power fade shape (`sin`/`cos` of the linear ramp); stereo takes keep their image.
- **ADT:** the clip reads through a delay of `base + A·w(n)`. `w` is a sum of three seeded sines (0.3–1.2 Hz) of the **clip-local sample index**, so it is position-addressable and a range export hears the same wander. `A` is chosen so that max|d(delay)/dt| · 1200/ln 2 equals the requested cents (12 cents gives A ≈ 2.2 ms at 0.5 Hz).
- **Gates:** `lg_audio_submit` (54) still works and maps to `lg_audio_submit2` with zero fields. A lane whose `LGAudioLane` is zero apart from gain, pan and audible, with no stereo or 60 clip fields, takes the **old code path** (`:1661-1687`). `sound_contract_test` proves bit-identity.
- **Meters:** `lg_audio_lane_meter(k, lane, LGLaneMeter*)` gives peak L/R and compressor and de-esser gain reduction, for the strip UI.
- **RT safety:** coefficients are designed on the control thread and published through a triple slot (the `MixSnapshot` pattern, `GrillaKernel.cpp:125`). No allocation, locks or I/O in render, which `render_stress_test` checks with its `operator new` hook.

### A1.4 Live input: sink node, monitor ring, punch, loop recording

- **`MonitorInput.swift` (A)** attaches an `AVAudioSinkNode` to `engine.inputNode` while recording or monitoring. Its real-time block calls `lg_input_push` (the record ring, already callback-safe, `GrillaInput.h:25-26`) and `lg_monitor_push` (the kernel's monitor ring). `lg_input_create2` adds `channels` (1 or 2, no downmix) and raises the limit to 600.25 s (`LiveInputBuffer.cpp:26`, `:56-59`). `LiveMicrophone` (`:158-163`, `:308`, `:353`) moves from the tap to the sink and accepts `maximum` up to 600.
- **Monitor ring in the kernel:** 8,192 frames × 2 channels, allocated by `lg_monitor_config` on the control thread. The render callback reads it with a **cushion** that adapts to the observed order of the sink and source callbacks (0 or 1 I/O buffer), stamped with host times, and reports `latencyMs`.
- **Routing:** the monitored input enters the armed lane's strip ahead of the HPF, so the musician hears the chain and the tune. It is off on the speaker (feedback) and on Bluetooth (150–250 ms), reusing the `VoiceLiveAvailability` rules (`VoiceLive.swift:13-47`).
- **Punch:** `LGMonitorRoute{punchIn, punchOut, crossfadeMs}`. The lane's playback (the old comp) crossfades to the input over 10 ms at `punchIn` and back at `punchOut`, sample-exact at those ticks. The recording captures the **whole pass**, including pre-roll, and only the punch range is placed. The musician can widen it later.
- **Loop recording:** one continuous file across N loop cycles (capped at 600 s). After Stop, `TakeSplitter` (V) cuts passes at the cycle boundaries plus the recording latency, and drops a last pass shorter than half the loop. There are no gaps at the seams because the file never stops.
- **Stereo:** a 2-channel route records stereo. Built-in stereo capture (polar pattern `.stereo`) is offered where the route supports it; this needs a device check.

### A1.5 Comping and punch-in

```swift
// AudioComp.swift (V)
public struct TakeRef: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID; public var assetID: UUID; public var offset: Double   // seconds in the file where this pass starts (latency already skipped)
    public var number: Int; public var label: String?; public var muted: Bool?
}
public struct CompSegment: Codable, Equatable, Sendable { public var start: Int; public var end: Int; public var take: UUID? }  // ticks; nil = silence
public struct TakeGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID; public var start: Int; public var length: Int     // the recorded range (loop region or punch range with its handles)
    public var takes: [TakeRef]; public var comp: [CompSegment]; public var crossfadeMs: Double?   // nil = 10
}
```

- **Flatten** (`AudioComp.kernelClips`): each segment becomes a clip whose offset is `take.offset + seconds(segment.start − group.start)`. Each side is extended by crossfade/2 and gets an equal-power fade. The flatten is pure and deterministic. **Export equals playback, bit for bit**, which is a test.
- **Gestures (domain API):** `choose(take:, in: start..<end)` (a swipe over a phrase), `splitAt(tick)`, `heal(segment)`, `promote(take)`. Phrase boundaries come from the take analysis (A2.4): rests ≥ 150 ms. **"Best take per phrase"** is a rules suggestion: the lowest median cents error and level steadiness, no AI.
- **Punch-in** turns the existing clip region into take 0 of a new group, and the punched pass becomes take 1 with comp `[take 0, take 1 (punch), take 0]`.
- Every gesture is one history transaction (`Session.withHistoryTransaction`).

### A1.6 Presets, mix by words, the studio

| Preset | HPF | EQ | De-esser | Compressor (thr/ratio/att/rel/makeup) | Saturation | Room | Delay |
|---|---|---|---|---|---|---|---|
| Clean | 80 | — | 6.5 kHz −30 dB, 4 dB | −20 / 2 / 10 / 120 / +3 | 0 | 0.10 | 0 |
| Pop | 100 | 300 −2, 3.5k +2.5, shelf 10k +3 | 6.5k −32, 8 | −22 / 4 / 3 / 100 / +6 | 0.10 | 0.18 | 0.10 |
| Rap | 110 | 250 −3, 4k +3, shelf 9k +2 | 6k −30, 9 | −24 / 6 / 2 / 60 / +8 | 0.15 | 0.06 | 0.05 |
| Warm | 70 | 200 +2, 4k −1, shelf 8k −3 | 5k −28, 4 | −22 / 2.5 / 10 / 160 / +4 | 0.20 | 0.20 | 0.08 |
| Radio | 300 | 1.5k +4, low-pass 5k | 5.5k −30, 6 | −26 / 8 / 1 / 50 / +10 | 0.35 | 0.05 | 0 |
| Lo-fi | 200 | low-pass 6k, 900 +2 | off | −24 / 4 / 5 / 150 / +6 | 0.45 | 0.25 | 0.15 |

The makeup values are **calibrated in CI**: each preset on the synthetic corpus voice lands within ±1 LU of Clean at the same fader. A studio export stays ≤ −1 dBTP through the existing `TruePeakCeiling` (`OfflineRenderer.swift:117`). "Mix by words" (`MixWords.swift`, C) maps RU and EN phrases ("как на радио", "теплее", "lo-fi vocal") to `VocalChainPreset.named(_:)` (V). The offline `lg_voice_treat` presets stay untouched, so pad renders keep their bytes.

### A1.7 App runtime and screens (A)

- **`TakeStore.swift`:** takes in `Assets/` by id; open and close `LGTakeFile` handles for the kernel; free-space checks; staged writes as `ProjectStore.writeAsset` does.
- **`AudioController.submitAudio`** (`:145-156`) calls `AudioTrackKernel.submit(project, kernel:, takes:, live: true)` (V), which builds lanes, clips (comp, harmony and double clips), tune settings and chord masks. The signature check extends to strips.
- **Vocal studio** (new `VocalStudioView.swift`; it replaces the audio sheet in `Build54Views.swift:300-470`):
  - lanes with arm, input, monitor and meters;
  - take lanes under each lane, with comp by swipe;
  - the chain sheet (presets as `StudioSegments`, then advanced controls);
  - sends;
  - the tune panel;
  - loop and punch controls on the timeline;
  - a lyrics teleprompter (A6).
- **Glass:** controls sit in plain `.regular` glass groups with `IconButton(onGlass:)`. Interactive glass appears only on a shape that is itself the control (`Theme.swift:102`, `:508`), and each floating bar has its own container. The canvases (take lanes, pitch graph) are content, not glass. Record is the one lime action.

## A2. Pitch correction

### A2.1 Engines and licences

| Engine | Licence | Used for | Latency and CPU |
|---|---|---|---|
| `GrillaPSOLA` (own, TD-PSOLA after Moulines and Charpentier 1990) | own; the original patents have expired by age (not legal advice) | live tune (RT); graph edits within ±5 st; harmonies; doubles; voiced time-scaling | look-ahead 1 period (≤ 14.3 ms); ≤ 1 % of real time per lane on the CI runner |
| WORLD (`mmorise/World`, pinned commit) | modified BSD; NOTICE in `ThirdPartyNotices.swift` | graph "studio quality": shifts beyond ±5 st, formant edits; harmonies if it passes the gate | offline; our f0 replaces DIO/Harvest, so only CheapTrick, D4C and Synthesis run |
| Signalsmith Stretch (+ `signalsmith-audio/dsp`) | MIT | note start and end edits; stretch of unvoiced and polyphonic material (instrument takes) | offline |
| pYIN, onsets, notes (59, group E) | own | analysis of every vocal take | ≈ 1 % of real time while recording |

**Gate (day 5, like Basic Pitch in 59):** WORLD compiles under `-Werror` (or has its own flags), keeps formant error ≤ 6 % at ±7 st on the corpus, and renders a 3-minute take in ≤ 10 s on the CI runner. If it fails, PSOLA ships alone and `lg_tune_available(LG_TUNE_WORLD)` returns 0.

### A2.2 Live mode: a kernel insert (T writes `LiveTune.hpp`, K wires it)

1. **Detection** (causal, on the lane's input):
   - decimate 48→16 kHz (the 59 resampler);
   - YIN/CMNDF over a 2·T0max window (≤ 512 samples at 16 kHz), hop 64 (4 ms), threshold 0.12;
   - voiced when aperiodicity < 0.25 and level > −50 dBFS;
   - period refined at 48 kHz by parabolic normalized cross-correlation.

   This is an allocation-free variant of the 59 follower core (`GrillaVoice.h:134-160`).
2. **Target:** MIDI = 69 + 12·log2(f/reference). The nearest pitch in the allowed set:
   - `pitchClassMask`, from `Project.pitchClasses` (`HandpanScales.swift:77`), which covers the 9 handpan scales and the song's key; or
   - chord tones from `lg_tune_chords` at the current tick, staged with the music revision like note curves.

   A change of target needs 15 cents of hysteresis past the midpoint and 40 ms of stability; robot mode needs neither.
3. **Correction:** in cents, `target − p̄`, where p̄ blends the 3 Hz low-passed pitch (vibrato kept) and the raw pitch by `keepVibrato`. It is smoothed with τ = `retuneMs` (0 = robot … 400 = natural), so the ratio is 2^(c/1200).
4. **Synthesis (TD-PSOLA):**
   - analysis marks are peak-picked once per period on a 1 kHz low-passed signal;
   - grains use Hann windows of 2·T0;
   - synthesis marks are spaced T0/ratio;
   - formant shift resamples each grain by 2^(f/12) before overlap-add.

   Unvoiced frames, or frames with confidence < 0.5, pass through with a 10 ms crossfade.
5. **Constant latency** L = ⌈rate/minHz⌉. **High** voice (150 Hz): 320 frames, 6.7 ms. **Mid** (100 Hz): 480 frames, 10 ms. **Low** (70 Hz): 686 frames, 14.3 ms. `lg_tune_latency` reports it.
   - **Playback:** clips on a tuned lane read L frames earlier and the dry path is delayed by L, so playback lines up (plugin delay compensation).
   - **Monitoring:** this cannot be compensated. The analyst's target of ≤ 10 ms added is met for mid and high voices; low voices get ≤ 15 ms.
6. `applyOnPlayback` is false when graph edits exist for the lane's takes, so the two never stack. `applyOnMonitor` defaults to true.

### A2.3 Graph mode (offline)

- **Analysis:** every vocal take is analysed after recording (A) by streaming the file through `lg_voice_push`. `LG_VOICE_MAX_SECONDS` goes from 300 to 600 (`GrillaVoice.h:26`; ≈ 14 MB). Notes are stored in the project (A2.4). Frames and onsets go to `Library/Caches/VoiceTakes/<sha>.lgvf` (≈ 2 MB for 10 minutes) for drawing.
- **Edits → target curve** (`PitchCurve.target`, H, at 100 fps):
  - decompose the source per note: s = c + d + v + r (centre, drift below 2 Hz, vibrato 4–8 Hz, residual);
  - target = c′ + d·(1 − flatten) + v·vibratoScale + r;
  - c′ is the edited centre, snapped to the mask unless "free";
  - between notes, the **corrections** (not the pitches) blend over a 30–60 ms cosine, so slides stay natural;
  - a take-wide "amount" (0–100 %) scales every correction;
  - start and end shifts form a monotonic time map.
- **Render:** `lg_tune_render` (PSOLA by default; WORLD for shifts over 5 st or formant edits when available; Signalsmith for time-map segments). It writes a Float32 take file to `Library/Caches/TuneRenders/<key>.caf`, where key = sha256(dry sha, edits JSON, engine id, engine version). The kernel plays that file wherever a clip uses the take, which `AudioTrackKernel` resolves. A missing cache is re-rendered on open. Renders are byte-identical on one platform, so **live equals export**.
- **Speed estimate:** a 3-minute take renders with PSOLA in ≈ 1–3 s on an A15 (to measure). An incremental render redoes only the regions between unvoiced gaps of ≥ 100 ms around changed notes.

### A2.4 Data model

```swift
// VoiceTakes.swift (H) — Project.voiceTakes: [VoiceTakeData]? (nil = none; schema 17)
public struct SungNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID; public var onset: Double; public var duration: Double   // seconds in the take
    public var pitch: Double; public var confidence: Double; public var syllable: String?   // fractional MIDI (lg_voice_notes)
}
public struct PitchEdit: Codable, Equatable, Sendable {
    public var note: UUID; public var center: Double?        // new centre (fractional MIDI); nil = as sung
    public var flatten: Double?; public var vibratoScale: Double?; public var startShift: Double?; public var endShift: Double?
    public var formantSemitones: Double?
}
public struct VoiceTakeData: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { assetID }; public var assetID: UUID; public var analysisVersion: Int
    public var notes: [SungNote]; public var edits: [PitchEdit]?; public var amount: Double?; public var scale: TuneScale?
}
// LiveTune.swift (V)
public enum TuneScale: String, Codable, Sendable { case song, chordTones, chromatic }
public enum VoiceRange: String, Codable, Sendable { case low, mid, high }
public struct LiveTuneSettings: Codable, Equatable, Sendable {
    public var enabled: Bool; public var scale: TuneScale; public var speed: Double   // 0 natural … 1 robot
    public var keepVibrato: Double?; public var range: VoiceRange?; public var formant: Double?; public var mix: Double?
}
```

When the algorithm changes, a re-analysis keeps edits whose note overlaps a new note by ≥ 60 % and maps them to the new id. The rest are reported, not dropped silently.

### A2.5 Runtime (H)

- `AudioRuntime/VoiceTakeAnalysis.swift` is the job queue: after a take is recorded, and on open for takes that lack data.
- `TuneRenderQueue.swift` debounces edits by 300 ms, renders on a background task, and swaps the clip's take at the next audio submit. The stale render keeps playing until then.
- Rendering never blocks recording. It pauses while the microphone is armed.

## A3. Harmonies and doubling

```swift
// Harmonies.swift (H)
public enum HarmonyInterval: String, Codable, CaseIterable, Sendable { case thirdAbove, thirdBelow, fifthAbove, fifthBelow, sixthAbove, octaveBelow, octaveAbove }
public struct HarmonyNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID; public var tick: Int; public var duration: Int; public var pitch: Int
    public var source: UUID?; public var edited: Bool?            // the sung note it shadows; edited notes survive "Rebuild"
}
public struct HarmonyLine: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID; public var interval: HarmonyInterval; public var notes: [HarmonyNote]
    public var formantSemitones: Double?; public var spreadMs: Double?; public var pan: Double?; public var gainDB: Double?; public var muted: Bool?
}
public struct DoubleSettings: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case artificial, real }
    public var mode: Mode; public var take: UUID?; public var cents: Double?; public var delayMs: Double?; public var width: Double?; public var gainDB: Double?
}
```

**`HarmonyWriter` rules (H):**
1. The lead's sung notes are placed in song ticks through the comp: clip placement plus the take offset. The chord at each onset comes from `ChordTones.chord(at:in:)` (`ChordTones.swift:76`).
2. **Chord-tone lead:** the harmony is the chord tone at the rule's distance:
   - third: 3–4 st;
   - fifth: 7 st (6–8 for dim and aug);
   - sixth: 8–9 st;
   - octave: 12 st.

   It must lie in the rule's direction and never cross the lead.
3. **Non-chord lead, or a note shorter than an eighth:** parallel diatonic motion in the song's scale (two scale steps for a third). Handpan scales work too, because the scale is the `PitchSet`.
4. **Voice leading:** when the lead moves ≤ 2 st and the choice would jump > 5 st, take the other valid chord tone. Range stays within the lead ± 12.
5. Up to 3 lines. Typical stacks: third above; third above plus fifth below; third and sixth above.
6. The notes appear in the piano roll as editable notes. "Rebuild" keeps notes marked `edited`.

**Render (H job, T engine):**
- The lead lane's clips are flattened before the inserts into a temporary buffer.
- The target curve is the harmony pitch + (source − sung centre) × 0.7, which keeps vibrato and scoops.
- Formant shift is per line (±2 st). Each note's onset moves by a seeded δ within ±spread through the time map.
- The result is written to a cached take file and played as a clip on the parent lane with the line's pan and gain. A track with harmonies or a double becomes a stereo lane.
- The parent's inserts and sends apply to the sum, as on a vocal bus.

**Doubling:**
- **Artificial:** duplicate the lead clips with `adtCents` (8–15), `adtDelayMs` (15–30) and pan ±width. This runs in real time in the kernel (A1.3); nothing is rendered.
- **Real:** the chosen take, flattened with the same comp, panned opposite.

## A4. Latency lab and low-latency mode

**Measurement path:**

1. **Loopback:**
   - The Latency screen (L) sets `.playAndRecord` / `.measurement` with `.defaultToSpeaker`, or uses the wired headset's microphone.
   - The kernel plays 8 log chirps (200 Hz–8 kHz, 40 ms, −12 dBFS, 300 ms apart) through `lg_latency_probe` and **records each probe's host time and frame**. The host time per frame comes from the render block's `hostTime` (`GrillaKernel.cpp:1503-1504`).
   - The sink node fills the record ring, whose `firstHostTime` and frame count map input samples to host time (`GrillaInput.h:8-17`).
   - A worker runs `lg_latency_find`: GCC-PHAT against `lg_probe_signal`, a parabolic peak and a confidence score.
   - Round trip = input host time of the matched sample − probe host time.
   - The result is accepted when ≥ 6 of 8 chirps are found with confidence ≥ 0.5 and the spread is ≤ 2 ms (the analyst's metric). It is shown next to the system's `inputLatency + outputLatency + 2 × ioBufferDuration`.
2. **Save and verify:** "Use for recording" writes `routeLatency[routeKey]` (`Session.swift:35-37`), which `recordingLatency` already reads (`:1536-1540`). **Verify** then records the probe through the real take path (`AudioTakeController`) and checks the placed onset against the grid, within ±5 ms. This is an end-to-end check that does not depend on what the host timestamps mean.
3. **Touch → sound:**
   - (a) **Acoustic.** "Tap the pad 16 times": the microphone hears the finger on the glass and the speaker. `lg_latency_tap_pairs` ports the `--single-mic` method of `scripts/device/pad_latency.py` and reports the median and p95.
   - (b) **Software.** Pads call `lg_pad_at(pad, velocity, touch.timestamp→host)`, and the kernel stamps the trigger's host time and frame (`lg_touch_stamps`). That gives touch→engine (queue plus block quantization) without changing scheduling.
4. **Bluetooth:** route detection (`AudioRouteAdvice.swift:22-31`) shows a banner with honest numbers (typical 150–270 ms) and the advice to use wired or USB. Monitoring and live tune are off on Bluetooth; playback-only tuning stays on.

**Low-latency mode (L):**
- Settings › Latency › "Low latency" offers 64 or 128 frames. `LowLatencyMode` sets the preferred I/O buffer, read at `AudioController.swift:316` (a step-0 call site), reads back the actual `ioBufferDuration`, and calls `lg_low_latency(1)`.
- **Parity choice:** the convolution room stays as it is (its 512-frame work is ≈ 0.4 Mflop, a spike of roughly 10–15 % of a 1.3 ms buffer on an A13, estimated). Exports therefore keep equalling live. Only the stream poll and the meters change.
- **Render-load monitor:** `lg_render_load` measures block duration against buffer duration (steady clock inside render), and `lg_output_timing_read` (`GrillaKernel.h:301-311`) catches callback gaps. More than 3 over-budget blocks in 10 s, or a gap above 0.5 buffer twice, raises the buffer back to 256 with "Raised the buffer to keep playback smooth". The floor is 128 frames on 3 GB devices.
- The mode applies in Jam, Perform and recording.

## A5. "Whole song in one tap"

**Pipeline (`WholeSong.swift`, C):** a pure state machine:

`idle → plan → melody → lyrics → sound → guide → ready(candidate)`, or `failed(step, retryable)`.

- Each step yields a `Project` candidate and a preview.
- "Try again" works per step through `variation`.
- Apply is one history transaction.
- "Sing" then opens the vocal studio with a new vocal track armed, the first chorus looped and the teleprompter on (`Session.openVocalStudio(arm:)`, a step-0 stub owned by A).

| Step | How | Calls |
|---|---|---|
| plan | `SongPlanTask` (heavy, 6k tokens, scope `.music`): form with roles, chords, rhythm, bass, texture, energy, feel, players, instruments (catalog ids), vocal range, guide sound | 1 |
| melody | `GuideMelodyTask` (heavy, 6k, `.music + .notes`): one guide line for the **first** part of each singing role (≤ 4 roles, ≤ 32 bars), using the 57 note-line grammar; the app copies it to repeats | 1 |
| lyrics | `LyricsDraftTask` (heavy, 4k, `.music + .lyrics`, consent once): lines per singing part with syllable targets taken from the guide's phrases; the chorus is written once | 1 |
| sound | rules: catalog instruments, players, `StudioMix.preset(for:)`, master target `.streaming` (−14 LUFS, `MasterAndExplain.swift:5-7`) | 0 |
| guide | rules: a "Guide" melody track on the 59 choir pad ("oo") or a lead; muted by default in the final export once a lead vocal exists | 0 |

**Schemas (static, no per-request enums, as `ClaudeTask.swift:75-76` requires):**

```swift
public struct WholeSongPlan: Codable, Equatable, Sendable {
    public struct Players: Codable, Equatable, Sendable { public var complexity: Int; public var intensity: Int; public var fills: String; public var vocalSpace: String } // 0…4, 0…4, none|few|some|many, off|gentle|strong
    public struct Part: Codable, Equatable, Sendable {
        public var name: String; public var role: String            // intro|verse|prechorus|chorus|bridge|solo|outro
        public var bars: Int; public var chords: [BackingPlan.ChordStep]
        public var rhythm: String; public var bass: String; public var texture: String; public var energy: String
        public var feel: String?; public var strumHand: String?; public var players: Players?; public var sings: Bool
    }
    public struct Vocal: Codable, Equatable, Sendable { public var low: String; public var high: String; public var guide: String } // "A3", "E5", choir|lead|piano
    public var title: String; public var tempo: Int; public var key: BackingPlan.Key; public var scale: String   // "" or a ScaleCatalog id
    public var parts: [Part]; public var instruments: BackingPlan.Instruments?; public var vocal: Vocal; public var explanation: String
}
public struct GuideMelodyPlan: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable { public var part: Int; public var bars: [MelodyBarLine] }  // part index from 1; song bars
    public var lines: [Line]; public var explanation: String
}
public struct LyricsDraftPlan: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable { public var text: String; public var syllables: Int }
    public struct Part: Codable, Equatable, Sendable { public var part: Int; public var lines: [Line] }
    public var title: String; public var parts: [Part]; public var explanation: String
}
```

**Repairs and fitting:**
- The backing half goes through `ClaudeBacking.candidate` (by mapping to `BackingPlan`). Players are clamped. The vocal range is clamped to E3–D6. Instruments are repaired through `InstrumentCatalog.search`.
- `LyricFit` (C) checks each line with `Syllables.count`. Within ±2 syllables it splits a long note or merges two short notes of the guide phrase. Beyond that it marks the line ("2 lines are longer than their phrase") and never rewrites the words.
- Lyrics go to `Section.lyrics` (≤ 4,000 characters), and syllables go onto the guide notes with `Syllables.assign`.

**Primer additions** (`ClaudeTask.swift:181-191`; C):
- part roles;
- `PLAYERS` (complexity, intensity, fills, vocal space);
- song actions `setComplexity` (value drums|bass|keys|all, amount 0…1), `setIntensity`, `setFills` (value none|few|some|many, amount complexity) and `setVocalSpace` (off|gentle|strong).

The primer stays static and cached.

**Cost and limits:**
- About 3 heavy requests at the measured $0.023–0.053 (`CLAUDE_COMPOSER.md:55-84`) gives **≈ $0.10–0.20 a song**, under $0.30 with one retry. A cached repeat costs about a quarter.
- A song uses 3 of the relay's 50 daily requests per code (`policy.js:123-153`).
- `ClaudeUsage` is summed per song and shown in the debug sheet.

**Privacy:**
- The requests carry style, mood and theme (consent scopes `.music` and `.lyrics`) and the generated notes.
- Never audio, takes or sung notes.
- A test asserts that request bodies contain no take ids, no base64 and no `voiceTakes`.

**Offline version** (free, also used by onboarding): `RulesBackingComposer` plus `MelodyWriter.offlinePlan` for each role. Lyrics are skipped, with "Write your words, or connect Claude for a draft". UI tests use fixture plans.

## A6. Lyrics under sung notes

**`LyricAligner` (H), a monotonic DP over syllables i and the section's sung notes j** (taken from `voiceTakes` through the comp):

| Move | Meaning | Cost (lower is better) |
|---|---|---|
| match | syllable i on note j | onset and consonant agreement: the syllable's first-letter class (plosive, fricative, nasal, vowel; RU and EN letter tables) against the onset's features (`LGVoiceOnset` flatness, highRatio, zcr, decay; `GrillaVoice.h:91-105`) |
| melisma | syllable i continues onto note j+1 | low when j+1 has no onset (legato or slide), high otherwise |
| skip | note j carries no syllable (an ornament under 60 ms) | moderate |
| split | two syllables on one note ≥ 400 ms that has an internal onset or a ≥ 6 dB dip | moderate |
| line break | a lyric line ends at a rest ≥ 200 ms | bonus |

- **Output:** `SungNote.syllable` uses the hyphen convention of 51 (`LyricsAndDAW.swift:46-52`), plus "_" for a melisma.
- **Correction:** drag on the graph or the teleprompter. VoiceOver actions are "Move syllable to next note" and "previous".
- **Export:**
  - MIDI: a "Sung line" track (rounded pitches, lyric meta events) through a new `MIDIExtras.extraTracks` hook (step 0; empty for classic songs).
  - MusicXML: `syllabic` becomes begin, middle, end or single, plus `<extend/>` for melismas (`SongTools2026.swift:148-151`). When there is no melody track, the sung line is the lead sheet's line.

## A7. Session players 2.0

```swift
// SessionPlayers.swift (R) — SectionBacking.players: SessionPlayers? (nil = classic; no schema bump, like 58's feel)
public struct PlayerAxes: Codable, Equatable, Hashable, Sendable { public var complexity: Double; public var intensity: Double } // 0…1; 0.5 = 58 behaviour
public struct SessionPlayers: Codable, Equatable, Hashable, Sendable {
    public var drums: PlayerAxes?; public var bass: PlayerAxes?; public var keys: PlayerAxes?
    public var fills: FillSettings?            // amount none|few|some|many, complexity 0…1, beats 1|2|4
    public var kitPieces: [Int]?               // pads that play (nil = all)
    public var ghostNotes: Bool?; public var bassLocksKick: Bool?
    public var vocalSpace: VocalSpace?         // off|gentle|strong
}
```

**Engine.** `SessionPlayers.apply(notes, project)` runs in `Compiler.notes` after `BackingRender` and before `shapeDrums` (`Compiler.swift:74`), only when some section has `players`. It is deterministic, using `FeelDice` (`PlaybackFeel.swift:9-43`). Live and export share the compile, so they hear the same thing.

| Axis | Drums | Bass | Keys and strings (by catalog family) |
|---|---|---|---|
| intensity | velocity ±12; hats 8ths → 16ths; open hats on upbeats; crash on part starts | velocity; octave doubling at the top | the energy anchors calm/normal/dense (`Backing.swift:70-79`) with continuous velocity; strings swell |
| complexity | syncopated kicks from a genre vocabulary; ghost snares (velocity 25–45); hat accent patterns | held → root-fifth → approach notes → chromatic approach (> 0.7) | 7ths and add9 when they are in the scale; anticipations an eighth early; guitar strum shapes (58) at > 0.5 |
| fills | last bar of 8-bar phrases (few), 4-bar phrases (some), plus before every part (many). Vocabulary by complexity: 8th snare → 16th roll → tom run → kick-snare-tom. Uses `TransitionRender`. | pickup into the next root | pickup arpeggio |

- **Vocal space.** Vocal activity comes from melody tracks named as vocal or guide, plus audio tracks of kind `.vocal` (sung-note spans from `voiceTakes`, else clip extents), through `AudioTrackEditing.vocalSpans` (V, step-0 stub). While the voice sings:
  - keys drop one density step and remove voices above the vocal's register;
  - hats lose 8 velocity, with no crash and no open hats;
  - fills are suppressed.

  In gaps of ≥ 1 beat at phrase ends the players "answer": keys add a pickup, and drums add a 1-beat fill when the gap is ≥ 2 beats.
- **Following the chords:** a part with no chords plays around the previous part's last chord, as Logic does.
- **"Make notes"** freezes a part's output into editable patterns (the "Convert to MIDI" of Session Players).
- **Claude** sets the axes with the new actions (A5).

## A8. Loops from notes

- **Generator:** a `Sources/LoopForge` **executable target** (not a product; the app links only `MusicDomain`). It drives our own engines: `BeatPreset.library` × kits × players axes; bass styles and textures over chord cycles (I–V–vi–IV, i–VI–III–VII, ii–V–I, i–iv–v, blues chunks, handpan drones); `MelodyWriter` offline phrases and ostinatos in every catalog scale, including the 9 handpans.

  | Family | Loops |
  |---|---|
  | Drums | 800 |
  | Bass | 400 |
  | Keys, guitar and strings | 500 |
  | Leads | 300 |

  Lengths are 1, 2 or 4 bars.
- **Format:** `Resources/Loops/loops.json` (≈ 2 MB, minified) plus `LICENSE.txt` (CC0).

  ```swift
  public struct LoopEntry: Codable, Sendable, Identifiable {
      public let id: String; public let family: LoopFamily; public let genre: BeatPreset.Genre?; public let instrument: String?   // catalog id
      public let bars: Int; public let bpm: ClosedRange<Int>; public let mode: String       // "major", "minor", a ScaleCatalog id, or "any"
      public let degrees: [[Int]]?                         // harmonic loops: (tick, duration, scale degree, octave, velocity)
      public let hits: [[Int]]?                            // drums: (tick, pad, velocity)
      public let chords: [String]?; public let tags: [String]; public let energy: Int; public let complexity: Int
  }
  ```
- **Insert** (`LoopLibrary.insert`, R): degrees are realised in the song's key and scale. A degree the scale lacks takes the nearest scale tone. The result is a new pattern and clip at the bar on the matching track. A track without a sound gets the loop's catalog instrument, on confirmation. It is one undo and stores `Clip.loopID` (credit).
- **Browser:** families; "fits this song" (pitch classes ⊂ song scale after transposition, and the tempo inside the loop's range); hold to preview through `OfflineRenderer`; drag to a bar. Search runs in memory over 2,000 entries, ≤ 100 ms.
- **CI** (`loops-verify.yml`):
  - every PR runs `swift run LoopForge verify`: a determinism hash, and every loop in scale and in meter;
  - every PR renders a stratified sample of 100 loops: peak ≤ −1 dBFS, loudness ±1.5 dB of the family reference;
  - nightly renders all of them.

## A9. Small fixes

- **DAW import CI** (`daw-import.yml`, Ubuntu, H):
  - **MuseScore 4 CLI:** a pinned AppImage with its sha, run with `QT_QPA_PLATFORM=offscreen`. It converts each golden song's MusicXML to PDF and MIDI; the job checks exit code 0, then compares the re-imported MIDI note count and the lyric count with ours.
  - **DAWproject:** `xmllint --schema` against the official XSD (bitwig/dawproject, MIT per its repository; verify; CI only, never shipped), plus checks of the archive layout and audio references.
  - MuseScore is GPL-3 but used only as a CI tool.
  - Bitwig and Studio One stay manual (`DEVICE_ACCEPTANCE.md` rows).
- **Onboarding first screen** (C; `GettingStartedView.swift:32-96`): three tiles, **Compose / Beat / Sing**, with art from OpenArt. Each sounds within 30 s without a key or network:
  - **Compose:** the offline whole song;
  - **Beat:** a beat-machine genre preset playing;
  - **Sing:** a QuickTrack backing plus the vocal studio with live tune. The microphone permission is asked on the tap; if it is denied, the path falls back to Compose with a note.
- **VoiceOver** on every new screen:
  - each pitch note, harmony note and comp segment is an element with adjustable actions (up or down a semitone, snap, choose take n);
  - rotors "Notes" and "Phrases";
  - latency results read as sentences;
  - a QA audit with `performAccessibilityAudit()`.
- **MIDI device test plan** (L; `docs/MIDI_QA.md`, `DEVICE_ACCEPTANCE.md`): USB keyboard, BLE controller, MPE controller. It covers note-on/off latency against touch, velocity curve, sustain, pitch-bend range, MPE per-note bend, pressure and slide, MIDI learn, clock out, hot-plug, and background/foreground.

## A10. Principles checklist

| Principle | How 60 keeps it |
|---|---|
| Editable notes, not generated audio | Harmonies are notes; loops are notes; players can be frozen to notes. Renders are caches of the musician's own voice. No AI voice. |
| CC0 or own content in exports | Loops are generated by us and released as CC0. WORLD, Signalsmith and PSOLA are code, not content. |
| Claude never receives voice audio | Tuning, harmonies, alignment and analysis are local. Whole-song requests are tested for leaks (A5). |
| No Apple AI | No Speech (removed in 59), no FoundationModels, no CoreML. All DSP is C++ and runs on Linux. |
| Live equals export | Takes, renders, comp, ADT and players are deterministic or position-addressable. Stateful inserts (compressor, tune) equal export from the same start, the rule 58 already uses for feel (`seedOrigin`). |
| Nil means classic | Every field is optional. Schema 17 only with 60 audio. Zero-strip lanes take the 54 path. 57, 58 and new 59 goldens (step 0) stay byte-identical. |
| Real-time safe kernel | Everything is preallocated and published in triple slots. Streams and the monitor ring are SPSC with atomics. Stress test with the allocation hook. |
| No code-drawn decoration | Vocal mode icons, loop genre covers, onboarding tiles and "What's new 60" come from OpenArt. The graph and lanes are functional data drawing. |
| Liquid Glass | No interactive glass around controls; one container per floating bar; no screen-wide container; ≤ 10 glass shapes a screen. |

---

# B. Test plan (Linux first)

## B1. C++ tests (`scripts/test_audio.sh`)

| Test | What it proves | Threshold |
|---|---|---|
| `audio_lanes_test` | 8 lanes, 1,024 clips. A zero strip through `lg_audio_submit2` equals `lg_audio_submit`. Per-clip pan; stereo balance; equal-power crossfade; room and delay sends only when > 0 | byte-identical; crossfade power within ±0.1 dB |
| `audio_strip_test` | HPF, EQ (= `lg_eq_response`), compressor static curve, de-esser, saturation aliasing | −3 dB point ±2 %; compressor ±0.5 dB above the knee; de-esser ≥ 6 dB on a 7 kHz burst and ≤ 0.5 dB at 1 kHz; alias ≤ −60 dB |
| `vocal_presets_test` | the six presets on corpus SUNG voices | ±1 LU of Clean; true peak ≤ −1 dBTP through the ceiling |
| `take_file_test` | CAF mono and stereo, Int24/Float32, LE/BE; header bounds; damaged files refused; streaming sha equals `lg_sha256` | exact |
| `take_stream_test` | streamed and RAM takes identical (sync); threaded vs sync identical; prime before play; loop-seam and comp-seam prefetch over 100 cycles at 20 ms simulated I/O delay | byte-identical; 0 underruns |
| `monitor_test` | ring RT safety (allocation hook); cushion adaptation; punch crossfade sample-exact at the tick; playback ↔ input switch | ±1 frame |
| `adt_test` | detune RMS, delay range, position-addressable (seek vs continuous) | 8–15 cents; 15–30 ms; byte-identical after a seek |
| `tune_live_test` | corpus SUNG with notes detuned ±10–45 cents, robot speed, error in note cores (pYIN on the output, first 40 ms and last 30 ms excluded); vibrato kept at "natural"; output cores inside the mask for **all 9 handpan scales**, major and minor; chord-follow mode; constant reported latency; clicks; CPU | median ≤ 5 cents, p95 ≤ 12 (20 dB SNR: median ≤ 8); vibrato depth ±20 %; latency = 1/minHz exactly; seam burst ≤ +6 dB (the 59 metric); ≤ 1 % real time per lane; 0 allocations |
| `tune_render_test` | graph target tracking; **formant proxy**: F1/F2 from LPC order 18 at 16 kHz on stable /a/ /i/ /u/ cores; note-boundary moves; determinism | median ≤ 5 cents; formant error ≤ 6 % at ±3 st and ≤ 10 % at ±7 st (PSOLA), ≤ 6 % at ±7 st (WORLD); **control: naive resampling must exceed 15 % at ±3 st**; boundary ±5 ms; byte-identical renders |
| `harmony_render_test` | fixed harmony targets over a corpus lead: per-note median pitch of the render; interval to the lead | ±10 cents; interval class correct ≥ 95 % (the rest are diatonic fallbacks) |
| `latency_lab_test` | acoustic-loop simulation (test-only `lg_corpus_acoustic_loop` in VoiceCorpus): delay 3.1/12.7/47.3/151 ms, 300 Hz–8 kHz speaker/mic band-pass, room IR (RT60 0.3 s), pink noise at 20 and 10 dB SNR, ±50 ppm drift, inverted polarity; tap pairs (1 ms finger transient at −30 dB, then sound 18–40 ms later); no-signal detection | ±0.1 ms clean, ±0.5 ms noisy or reverberant; spread ≤ 0.2 ms over 16 repeats; tap median ±1 ms; confidence < 0.5 without signal |
| `render_load_test` | counters; low-latency flag bit-identical when off | exact |
| `render_stress_test` (extended) | 8 stereo lanes with full chains, 2 tuned lanes, 3 harmony clips, 48 instrument streams and 32 take streams | 0 allocations; worst block under budget at 256 frames on the runner |
| `sound_contract_test` (extended) | every new API unused or zero, and a 59 song, are bit-identical to 59 | byte-identical |

## B2. Swift domain tests (`swift test`)

| Suite | Checks |
|---|---|
| `Build60CompatibilityTests` | 57, 58 and new 59 goldens byte-identical (JSON round trip and per-platform WAV sha); schema 15/16 unchanged without 60 features; the schema-17 rule; a 59 reader (`newestSchemaVersion = 16`) refuses schema 17; 59 songs with the studio on keep dry audio lanes |
| `AudioTrack2Tests` | 8 tracks, stereo, 600 s, `pcm24` validation, budgets (3.5 GB, 48 MB samples); loop takes split at cycles plus latency; punch → comp; comp flatten offsets and crossfades; one undo per gesture |
| `AudioInsertsTests` | preset tables; RU/EN mix-by-words mapping; kernel mapping; `roomSend(audioTrack:)` nil = 0 |
| `PitchEditTests` | curve decomposition; snap to scale and the 9 handpans; flatten and vibrato scale; time maps monotonic; re-analysis keeps edits by ≥ 60 % overlap |
| `HarmonyTests` | 100 % of harmony notes are chord tones at their onset for chord-tone leads (others are scale tones); rule intervals; voice-leading jump ≤ 5 st when the lead moves ≤ 2 st; edited notes survive Rebuild |
| `LyricAlignerTests` | synthetic corpus (SUNG articulation labels → pseudo-syllables: /t/ "ta", /s/ "sa", /m/ "ma", legato and slide = melisma) plus RU/EN text: **≥ 90 % syllables on their notes**; melismas; line breaks; MusicXML `syllabic` begin/middle/end |
| `LatencyLabTests` | acceptance rules (6/8 found, spread ≤ 2 ms); `RouteLatencyCalibration` write; Bluetooth policy; low-latency fallback state machine |
| `WholeSongTests` | fixture plans for **10 genres** valid against the schemas with no repairs; repairs on broken plans; offline pipeline; one undo; token-budget model ≤ $0.30 with one retry; privacy (no takes, base64 or voice data in bodies) |
| `SessionPlayersTests` | intensity raises mean velocity and density; complexity raises a syncopation index; fills only at phrase ends; vocal space thins under sung spans and answers in gaps; determinism; classic songs unchanged |
| `LoopLibraryTests` | index load and search ≤ 100 ms; every loop in scale and meter; insertion into all 12 keys and the 9 handpans; generator hash stable |

## B3. Golden compatibility

- 57 (`SoundRealismCompatibilityTests.swift`) and 58 (`Build58GoldenTests.swift`) are unchanged.
- Step 0 adds **`Fixtures/Build59Golden/`**, which pins the 59 behaviour before any 60 code lands:
  - a song with catalog instruments (synthetic LGS3 banks from `InstrumentFixtures`), note expression and a kit with own pads;
  - a 54-style song with two synthetic Float32 takes, fades, gains, pans, a mute and the studio on;
  - a voice→MIDI song with bends.

  Each has notes JSON and per-platform WAV sha.

## B4. UI tests and identifiers (simulator; launch flags in a new `Build60Launch.swift`: `--mic-fixture=<corpus id>`, `--latency-fixture=<ms>`, `--claude-fixture`, `--route-fixture` from 59)

| Screen | Identifiers |
|---|---|
| Vocal studio | `vocal.studio`, `vocal.lane.<n>`, `vocal.arm.<n>`, `vocal.input.<n>`, `vocal.monitor`, `vocal.record`, `vocal.stop`, `vocal.loop-record`, `vocal.punch`, `vocal.punch.in`, `vocal.punch.out`, `vocal.takes.<n>`, `vocal.take.<n>.<t>`, `vocal.comp.segment.<n>.<i>`, `vocal.comp.choose.<n>.<i>.<t>`, `vocal.comp.best`, `vocal.chain.<n>`, `vocal.chain.preset.<preset>`, `vocal.chain.eq`, `vocal.chain.deesser`, `vocal.chain.compressor`, `vocal.chain.saturation`, `vocal.send.room.<n>`, `vocal.send.delay.<n>`, `vocal.tune.<n>`, `vocal.tune.speed`, `vocal.tune.scale`, `vocal.tune.range`, `vocal.bluetooth` |
| Pitch graph | `pitch.graph`, `pitch.note.<i>`, `pitch.snap-all`, `pitch.amount`, `pitch.flatten`, `pitch.vibrato`, `pitch.as-sung`, `pitch.studio-quality`, `pitch.rendering` |
| Harmonies and doubles | `harmony.add`, `harmony.line.<i>`, `harmony.interval.<i>`, `harmony.notes.<i>`, `harmony.formant.<i>`, `harmony.spread.<i>`, `harmony.pan.<i>`, `harmony.rebuild`, `double.mode`, `double.take` |
| Lyrics | `lyrics.align`, `lyrics.syllable.<i>`, `lyrics.teleprompter` |
| Latency lab | `latency.lab`, `latency.loopback.start`, `latency.loopback.result`, `latency.loopback.save`, `latency.verify`, `latency.tap.start`, `latency.tap.result`, `latency.low-mode`, `latency.buffer`, `latency.bluetooth` |
| Whole song | `song.whole.start`, `song.whole.style`, `song.whole.theme`, `song.whole.step.<plan\|melody\|lyrics\|sound\|guide>`, `song.whole.retry.<step>`, `song.whole.apply`, `song.whole.sing`, `song.whole.offline`, `song.whole.cost` |
| Players | `players.part.<section>`, `players.complexity.<role>`, `players.intensity.<role>`, `players.fills`, `players.vocal-space`, `players.kit.<pad>`, `players.freeze` |
| Loops | `loops.browser`, `loops.fits`, `loops.family.<family>`, `loops.row.<id>`, `loops.preview.<id>`, `loops.insert.<id>` |
| Onboarding | `welcome.compose`, `welcome.beat`, `welcome.sing` |

**Suites:**

| Suite | Flow |
|---|---|
| `Build60VocalUITests` | fixture take, loop of 3 passes, comp phrase 2 → take 2, punch, Pop preset, room send, tune on |
| `Build60PitchUITests` | the graph and its edits |
| `Build60HarmonyUITests` | harmonies and doubles |
| `Build60LatencyUITests` | a 12.7 ms fixture reads "12.7 ms" and saves; Bluetooth banner |
| `Build60WholeSongUITests` | the whole-song steps |
| `Build60PlayersUITests` | players controls |
| `Build60LoopsUITests` | loop browser and insert |
| `Build60OnboardingUITests` | the three tiles |
| `Build60AccessibilityUITests` | owned by QA |

## B5. Device-only

- Loopback values on speaker, wired and USB, and the Bluetooth banner.
- Monitor latency with tune (≤ 25 ms total at 128 frames wired, target).
- Recording ±5 ms after calibration.
- CPU with 8 chains, 2 harmonies and tune on an iPhone 11 at 256 frames, with no underruns.
- 64/128-frame fallback.
- Stereo built-in capture.
- `AVAudioSinkNode` callback order.
- Blind A/B: harmonies "natural" ≥ 60 %; players "livelier than 58" ≥ 60 %.
- MIDI hardware protocol.

---

# C. Work split

## C1. Step-0 contract (one person, before the fork)

1. **Goldens:** run the 57 and 58 goldens unchanged, then add `Fixtures/Build59Golden/` (B3).
2. **Kernel headers with no-op stubs** that return 0 or do nothing. Old behaviour is untouched.

```c
// GrillaKernel.h — 60 · Audio tracks 2.0. A lane whose LGAudioLane is zero except gain/pan/audible, with only
// LGAudioBuffer clips and zero 60 clip fields, renders the 54 path bit-identically (lg_audio_submit maps here).
enum { LG_MAX_AUDIO_LANES = 8, LG_MAX_AUDIO_CLIPS = 1024 };
typedef struct LGTakeFile LGTakeFile;                                     // GrillaTake.h
typedef struct { int32_t lane; double startTick, endTick, offsetSeconds; float gainDB, fadeInSeconds, fadeOutSeconds;
                 float pan; int32_t fadeShape;                            // 0 linear (54), 1 equal power
                 float adtCents, adtDelayMs; uint64_t seed; } LGAudioClip2; // ADT 0 = off; seed = the clip's identity
typedef struct { float gainDB, pan; int32_t audible, stereo; float highPassHz; LGEQBand eq[4];
                 float deessHz, deessThresholdDB, deessMaxDB;             // deessMaxDB 0 = off
                 float compThresholdDB, compRatio, compAttackMs, compReleaseMs, compKneeDB, compMakeupDB; // ratio ≤ 1 = off
                 float saturation, sendRoom, sendDelay; } LGAudioLane;
int lg_audio_submit2(LGKernel *k, const LGAudioClip2 *clips, LGAudioBuffer *const *buffers, LGTakeFile *const *takes,
                     int32_t count, const LGAudioLane *lanes, int32_t laneCount);   // per clip: a buffer or a take
int lg_send_delay(LGKernel *k, int division, float feedback, float highCutHz);       // 0 dotted 8th, 1 quarter
typedef struct { float peakL, peakR, compGainDB, deessGainDB; } LGLaneMeter;
int lg_audio_lane_meter(LGKernel *k, int lane, LGLaneMeter *out);
// Live input (monitor ring): push from the input real-time callback; atomics and a bounded copy only.
int lg_monitor_config(LGKernel *k, int channels, int ringFrames);                     // control thread, while stopped
uint32_t lg_monitor_push(LGKernel *k, const float *const *channels, uint32_t channelCount, uint32_t frames, uint64_t hostTime);
typedef struct { int32_t lane, enabled; float gainDB; int32_t punchIn, punchOut; float crossfadeMs; int32_t hearLane; } LGMonitorRoute;
int lg_monitor_route(LGKernel *k, const LGMonitorRoute *route);
typedef struct { uint32_t cushionFrames, underruns, overruns; float latencyMs; } LGMonitorStats;
int lg_monitor_stats(LGKernel *k, LGMonitorStats *out);
// Live tune insert (implementation LiveTune.hpp, group T). NULL turns it off; disabled = bit-identical.
typedef struct { int32_t enabled, applyOnPlayback, applyOnMonitor, pitchClassMask, followChords;
                 float retuneMs, keepVibrato, minHz, maxHz, formantSemitones, mix, referenceHz; } LGLiveTune;
int lg_audio_tune(LGKernel *k, int lane, const LGLiveTune *tune);
typedef struct { int32_t tick, duration, pitchClassMask; } LGTuneChord;
int lg_tune_chords(LGKernel *k, const LGTuneChord *chords, int count, int revision); // staged like lg_note_curves
int lg_tune_latency(LGKernel *k, int lane);                                          // frames (= ceil(rate / minHz))
// Latency lab, touch stamps, render load, low-latency mode.
enum { LG_PROBE_CHIRP = 0, LG_PROBE_CLICK = 1 };
int lg_latency_probe(LGKernel *k, int kind, float levelDB, int repeats, int intervalFrames);
typedef struct { int32_t count, done; uint64_t frame[32], hostTime[32]; } LGProbeStamps;
int lg_latency_probe_read(LGKernel *k, LGProbeStamps *out);
int lg_probe_signal(int kind, double rate, float *out, int capacity);                // the exact probe, for matching
int lg_pad_at(LGKernel *k, int pad, int velocity, uint64_t touchHostTime);
typedef struct { uint64_t touchHostTime, triggerHostTime, triggerFrame; int32_t pad; } LGTouchStamp;
int lg_touch_stamps(LGKernel *k, LGTouchStamp *out, int capacity);
typedef struct { uint64_t blocks, overBudget, nearMiss; float worstRatio, meanRatio; uint32_t lastFrames; } LGRenderLoad;
int lg_render_load(LGKernel *k, LGRenderLoad *out, int reset);
int lg_low_latency(LGKernel *k, int enabled);
```

```c
// GrillaTake.h (new) — take files and streaming SHA-256 (control/worker threads; the reader thread streams them)
typedef struct { int32_t rate, channels, bits, isFloat, bigEndian; int64_t frames, dataOffset; } LGTakeInfo;
int lg_take_check(const char *path, LGTakeInfo *info);                      // header only
LGTakeFile *lg_take_open(const char *path, LGTakeInfo *info); void lg_take_close(LGTakeFile *file);
int lg_take_stream_config(LGKernel *k, int slots, int ringFrames, int chunkFrames);   // 48, 16384, 4096
typedef struct LGSha256 LGSha256;
LGSha256 *lg_sha256_begin(void); int lg_sha256_update(LGSha256 *s, const uint8_t *data, int32_t count); int lg_sha256_end(LGSha256 *s, char hex[65]);
typedef struct LGTakeWriter LGTakeWriter;                                  // Float32 CAF renders; temp file + rename
LGTakeWriter *lg_take_write_begin(const char *path, int32_t rate, int32_t channels);
int lg_take_write(LGTakeWriter *w, const float *interleaved, int32_t frames);
int lg_take_write_end(LGTakeWriter *w, char sha256Hex[65]); void lg_take_write_cancel(LGTakeWriter *w);
// GrillaTune.h (new) — offline resynthesis (worker thread); f0 at 100 fps from lg_voice_frames
enum { LG_TUNE_PSOLA = 0, LG_TUNE_WORLD = 1 };
typedef struct { float sourceSeconds, targetSeconds; } LGTimePoint;
typedef struct LGTuneRender LGTuneRender;
int lg_tune_available(int engine);
LGTuneRender *lg_tune_create(double rate, int channels, int engine, int maxSeconds);
int lg_tune_render(LGTuneRender *r, const float *source, int frames, const float *sourceHz, const float *voiced, int f0Frames,
                   const float *targetHz, const float *formantSemitones, const LGTimePoint *timeMap, int timePoints,
                   float *out, int capacity);                               // targetHz 0 = keep the source there
void lg_tune_destroy(LGTuneRender *r);
int lg_pitch_marks(const float *x, int frames, double rate, const float *sourceHz, int f0Frames, int32_t *marks, int capacity);
int lg_formants(const float *x, int frames, double rate, float *f1f2, int capacity);  // LPC proxy, for tests and the graph
// GrillaLatency.h (new) — analysis (worker thread)
typedef struct { float lagFrames, confidence; } LGLatencyHit;
int lg_latency_find(const float *recorded, int frames, double rate, int kind, int repeats, int intervalFrames, LGLatencyHit *hits, int capacity);
typedef struct { float contactSeconds, soundSeconds, confidence; } LGTapPair;
int lg_latency_tap_pairs(const float *recorded, int frames, double rate, float windowMs, LGTapPair *pairs, int capacity);
// GrillaInput.h — stereo, 600 s
LGInput *lg_input_create2(double rate, uint32_t channels, uint32_t capacity, uint64_t startHostTime, double hostTicksPerSecond, uint64_t frameLimit);
// GrillaVoice.h — LG_VOICE_MAX_SECONDS = 600
```

3. **Domain types and fields** with `validate` and `decodeIfPresent`; every new value is nil by default:
   - new files `AudioComp.swift`, `AudioInserts.swift`, `LiveTune.swift`, `VoiceTakes.swift`, `Harmonies.swift`, `SessionPlayers.swift`, `LoopLibrary.swift`, `WholeSong.swift`, `LatencyLab.swift`, `Build60Launch.swift`;
   - fields: the `AudioTrack` and `AudioClip` fields of A1.1, `AudioAssetRecord.channels` and `.encoding`, `Project.voiceTakes`, `SectionBacking.players` (and `stored`, `Backing.swift:105-109`), `Clip.loopID`;
   - the schema-17 rule and budgets in `Model.swift:450-461`;
   - stubs `AudioTrackEditing.vocalSpans`, `AudioTrackKernel.submit`, `Project.applyAudioTune(to:revision:)`, `MIDIExtras.extraTracks`.
4. **Call sites** (so no group shares these files later):

   | Call site | Where |
   |---|---|
   | `AudioTrackKernel.submit` | replaces the bodies of `AudioController.submitAudio` (`:145-156`) and `AudioTakeLibrary.submit` (`AudioTracks.swift:325-349`); `OfflineRenderer.swift:77` with an `AudioTakeSource` parameter |
   | `applyAudioTune` | next to `applyNoteCurves` (`AudioController.swift:623`; `OfflineRenderer.swift:90`) |
   | `SessionPlayers.apply` | in `Compiler.notes` before `shapeDrums` (`Compiler.swift:74`) |
   | `MIDIExtras.extraTracks` | in `MIDIExporter.data` (`Compiler.swift:137-146`) |
   | `LowLatencyMode.preferredBuffer` | at `AudioController.swift:316` |
   | `Session.openVocalStudio(arm:)` | stub |
   | `lg_pad_at` | in the pad surface's touch path, behind `LatencyLab.stampTouches` |
   | take-stream start | next to `InstrumentKernel.startStreaming` (`OfflineRenderer.swift:58`, and live) |

5. **Build plumbing:**
   - `Package.swift`: `Sources/LoopForge` executable; `AudioDSP/ThirdParty/world/**` and `ThirdParty/signalsmith/**` vendored at pinned commits with their licences, compiled as part of `AudioDSP`;
   - `scripts/test_audio.sh`: every B1 test name with `int main(){}` placeholders, and the new sources in `KERNEL=(…)`;
   - `project.yml`: a `Resources/Loops` folder reference;
   - workflow skeletons `daw-import.yml` and `loops-verify.yml`.
6. **Strings:** new tables `Vocal.strings`, `Latency.strings`, `WholeSong.strings`, `Players.strings` and `Loops.strings` (RU/EN, empty), each owned by one group. `Localizable.strings` stays frozen.

## C2. Groups (exclusive files after step 0)

| Group | Work | Owns | Depends on |
|---|---|---|---|
| **K Kernel lanes and streaming** | A1.2 streaming, A1.3 strips, sends, ADT, crossfades, A1.4 monitor ring and punch, A4 probe, stamps and load; wires T's `LiveTune.hpp` | `GrillaKernel.cpp`, `GrillaKernel.h`, `GrillaInput.h`, `LiveInputBuffer.cpp`, `StreamEngine.hpp/.cpp`, new `AudioStrip.hpp`, `SendDelay.hpp`, `TakeFile.cpp`, `include/GrillaTake.h`, `AssetHash.cpp`; tests `audio_lanes`, `audio_strip`, `take_file`, `take_stream`, `monitor`, `adt`, `render_load`, `audio_tracks`, `render_stress`, `sound_contract`, `input_buffer` | step 0; T (`LiveTune.hpp` by day 5) |
| **T Tune DSP** | A2.1–A2.3 engines: PSOLA live and offline, WORLD (gate day 5), Signalsmith; RT-safe detector; 600 s analyzer; corpus additions (detuned SUNG, harmony truths, formant metrics, acoustic loop) | new `PSOLA.hpp/.cpp`, `LiveTune.hpp`, `TuneRender.cpp`, `include/GrillaTune.h`, `ThirdParty/world/**`, `ThirdParty/signalsmith/**`; `VoiceDSP.hpp/.cpp`, `include/GrillaVoice.h`, `Sources/VoiceCorpus/**`; `Features/ThirdPartyNotices.swift`; tests `tune_live`, `tune_render`, `harmony_render`, `vocal_presets` (with V's tables), `voice_dsp`/`voice_accuracy` (600 s) | step 0 |
| **L Latency lab** | A4 analysis, domain, app and UI; low-latency mode; Bluetooth policy; MIDI device plan | new `LatencyLab.cpp`, `include/GrillaLatency.h`; `LatencyLab.swift`, `PlayingTools.swift`, `AudioRouteAdvice.swift`; `AudioRuntime/LatencyLabController.swift`, `LowLatencyMode.swift`; `Features/LatencyLabView.swift`, `Editors.swift`; `Latency.strings`; `docs/MIDI_QA.md`, `docs/release/DEVICE_ACCEPTANCE.md`; tests `latency_lab`, `LatencyLabTests`, `Build60LatencyUITests` | K (probe and stamps; build on stubs plus the simulation) |
| **V Audio domain** | A1.1, A1.2 domain side, A1.5, A1.6 tables, kernel submission, budgets, stems with chains, `vocalSpans`, merge and trash pass-through | `AudioTracks.swift`, `AudioAssets.swift`, `AudioComp.swift`, `AudioInserts.swift`, `LiveTune.swift`, new `AudioTrackKernel.swift`, `TakeSplitter.swift`; `Model.swift` (after step 0), `StudioMix.swift`, `StudioDynamics.swift`, `StemExporter.swift`, `DAWProject.swift`, `ProjectStore.swift`, `ProjectMerge.swift`, `ProjectTrash.swift`; tests `AudioTrack2`, `AudioInserts`, `Build60Compatibility` | step 0; K for render tests |
| **A Vocal studio app** | A1.4 runtime (sink, stereo, 600 s, loop and punch recording), A1.7 screens, monitoring, tune panel, take analysis trigger | `AudioController.swift`, `AudioTakeController.swift`, `LiveMicrophone.swift`, new `MonitorInput.swift`, `TakeStore.swift`, `TakeSink.swift`; `App/Session.swift`; `Features/Build54Views.swift`, `MixerView.swift`, new `VocalStudioView.swift`, `CompLanesView.swift`, `InsertChainView.swift`, `LiveTunePanel.swift`; `Vocal.strings` (shared table, A edits; H sends keys through A); `Build60VocalUITests` | V, K (stubs first) |
| **H Pitch, harmonies, lyrics** | A2.3–A2.5, A3, A6; MusicXML and MIDI lyrics; DAW import CI | `VoiceTakes.swift`, new `PitchCurve.swift`, `HarmonyWriter.swift`, `Harmonies.swift`, `LyricAligner.swift`, `MIDISungLine.swift`; `SongTools2026.swift`, `LyricsAndDAW.swift`; `AudioRuntime/VoiceTakeAnalysis.swift`, `TuneRenderQueue.swift`; `Features/PitchGraphView.swift`, `HarmonyView.swift`, `LyricsTeleprompter.swift`; `PianoRollView.swift` (harmony notes); `.github/workflows/daw-import.yml`, `scripts/ci/**`; tests `PitchEdit`, `Harmony`, `LyricAligner`, `Build60Pitch/HarmonyUITests` | T (render), V (comp resolution), A (studio entry points) |
| **C Whole song, Claude, onboarding** | A5, primer and actions, mix by words for vocals, onboarding tiles | new `WholeSongTasks.swift` (`SongPlanTask`, `GuideMelodyTask`, `LyricsDraftTask`), `LyricFit.swift`, `WholeSong.swift` (pipeline); `ClaudeTask.swift`, `ClaudeBacking.swift`, `SongActions.swift`, `SongEditParser.swift`, `MixWords.swift`, `QuickTrack.swift`; `AudioRuntime/ClaudeTaskRunner.swift`; `Features/WholeSongView.swift`, `GettingStartedView.swift`; `WholeSong.strings`; `server/claude-proxy/**` (only if the owner raises limits); tests `WholeSong`, `Build60WholeSong/OnboardingUITests` | R (players types from step 0), A (`openVocalStudio`) |
| **R Players and loops** | A7, A8 | `SessionPlayers.swift`, `Backing.swift`, `Compiler.swift` (hook body), `Transitions.swift`, `LoopLibrary.swift`, `Sources/LoopForge/**`, `Resources/Loops/**`, `scripts/loops/**`, `.github/workflows/loops-verify.yml`; `Features/SessionPlayersView.swift`, `LoopBrowser.swift`, `BackingViews.swift`; `Players.strings`, `Loops.strings`; tests `SessionPlayers`, `LoopLibrary`, `Build60Players/LoopsUITests` | V (`vocalSpans`, a stub until then) |

If the team is short of people, merge L into K and H into A; file ownership stays as listed.

## C3. Waves

1. **Step 0:** goldens, headers, types, call sites, plumbing and string tables.
2. **In parallel:**
   - T delivers the corpus additions on day 2, live PSOLA by **day 5** (go/no-go: latency and the median ≤ 5 cents), the WORLD gate on day 5, and the offline render by day 10.
   - K delivers strips and lanes first (V and A hear them), then take streaming (**day 7**), then the monitor ring, then probe and load.
   - V, R and C start at once on stubs.
   - L builds analysis and simulation at once, and the app path after K's probe.
   - A builds UI on fixtures, then real recording after K's monitor.
   - H builds domain rules at once, and renders after T.
3. **Integration:**
   - the vocal flow on the simulator with `--mic-fixture` (record, loop, comp, punch, chain, tune, graph, harmonies, double, lyrics, export);
   - whole song → Sing;
   - players with vocal space;
   - loops;
   - all goldens;
   - stress test;
   - listening sessions and blind A/B.
4. **One run:** `ios.yml` → `distribution.yml` → IPA 60. Then device checks (B5).

## C4. Risks

**DSP quality**
- PSOLA on breathy or noisy voices: octave errors mistune. Mitigation: confidence gating, hysteresis, bypass under voicedProb 0.5, and the 20 dB SNR thresholds.
- Synthetic voices are not real singers: CI thresholds are necessary, not sufficient.
- WORLD may miss its gate (code warnings under `-Werror`, speed); PSOLA covers everything.
- Harmonies at a sixth or an octave can sound buzzy with PSOLA; WORLD helps if it passes the gate; blind A/B ≥ 60 %.

**Latency and device**
- `AVAudioSinkNode` callback order and cushion are unverified.
- iOS may refuse 64-frame buffers; we read back the actual value.
- Bluetooth makes monitoring unusable; it is disabled with a banner.
- What host timestamps mean is avoided by the verify step, but loopback can fail in a noisy room; the confidence check and a retry prompt cover it.
- CPU on an iPhone 11 is unmeasured: 8 chains, 2 tuned lanes, harmonies, 48 instrument and 32 take streams at once.

**Storage and memory**
- Int24 10-minute stereo takes are ≈ 173 MB; 96 recordings could reach GBs. Mitigations: free-space checks, unused-take cleanup through the trash, the 3.5 GB portable zip ceiling with a warning, and FLAC in 61 if the owner agrees.
- Take streaming and instrument streaming compete for I/O; 0.5 s prefetch and the 20 ms-delay gate.
- Render caches grow in `Library/Caches`; they are purgeable and regenerated on demand.

**Parity**
- Stateful inserts (compressor, tune) equal export only from the same start, the documented 58 rule.
- The first ≤ 60 ms after Play waits for priming.

**Claude**
- Russian lyrics quality and syllable fit; `LyricFit` marks lines instead of rewriting.
- Cost depends on output length; budgets are tested.
- The relay's 50 requests a day per code (3 per song).

**Schedule and conflicts**
- `GrillaKernel.cpp` (K) is the hub: T and L hand over headers and specs, and K implements the hooks, as S and A did in 59.
- `Session.swift` and `AudioController.swift` belong to A only; L, H and C call step-0 stubs.
- Each group owns its strings table.

**Compatibility**
- Schema 17 makes 59 refuse 60 vocal songs, which is intended.
- 59 songs with the studio on keep dry lanes by rule; a golden pins it.

**Known defects fixed here:**

| Defect | Where | Fixed by |
|---|---|---|
| Takes held twice in RAM | `AudioController.swift:131-138` | K, V |
| Whole-file sha reads capped at 40 MB | `AudioAssets.swift:21`; `ProjectStore.swift:334-338` | K, V |
| The tap is not real time | `LiveMicrophone.swift:160` | A |
| MusicXML `syllabic` | `SongTools2026.swift:148-151` | H |
| Audio lanes outside the room | `GrillaKernel.cpp:1654-1687` | K |

---

# D. Questions for the owner

1. **Live tune while recording:** tuned monitoring on by default on wired headphones, with ≈ 7–14 ms added depending on the voice range? Or dry monitoring with tuning on playback only?
2. **Take format:** accept lossless Int24 CAF in 60 (≈ 17 MB a minute in stereo), with FLAC as a later space saver in 61? Or cap long takes to mono?
3. **WORLD:** accept the modified-BSD WORLD code as the "studio quality" engine behind the day-5 gate, with PSOLA as the default?
4. **Lyrics by Claude:** confirm that Claude may write lyric **drafts** (a new capability; until now Claude only planned forms from your lyrics), under the existing "Lyrics" consent, in Russian and English.
5. **Relay:** keep 50 requests a day per tester code (≈ 16 whole songs), or raise it for build 60? The estimated cost is $0.10–0.20 a song on your key.
6. **Guide voice:** should the guide melody play on the 59 choir pad ("oo") or a lead synth by default? Should it be muted automatically once a lead vocal is recorded?
7. **Loops licence:** publish the generated loops as CC0, in the app and in this public repository?
8. **Session players:** on by default for new songs (axes at 0.5, vocal space "gentle"), or opt-in per part?
9. **Onboarding "Sing":** ask for the microphone on the very first screen, or play a demo first and ask when the musician taps Record?
10. **Low latency:** offer 64 frames only on iPhone 13 and newer, and 128 as the floor on SE 2 and 11?
