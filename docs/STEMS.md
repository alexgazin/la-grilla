# Stems ("Any song", build 61)

La Grilla splits a song file into four stems (vocals, drums, bass, other) or into vocals and backing, on the
iPhone, without a network. Each stem becomes a stereo audio track in a new song. This page describes how the
feature works, where its files live, what the model is and where its training data comes from, and what we say
about rights. Design: `docs/plan/BUILD61_DESIGN.md` §1. Architecture: `docs/plan/BUILD61_ARCHITECT.md` §A1.

## The model card

| | |
|---|---|
| Model | HTDemucs v4, 4 stems (`htdemucs`), by researchers at Meta AI (Demucs) |
| Port | Our own C++ (`Packages/MusicDomain/Sources/StemsDSP`, group S), written from the Demucs reference; no demucs.cpp code. No CoreML |
| Licence | MIT, for the Demucs code and the published weights |
| Training data | MUSDB18-HQ (open) and about 800 further songs that **the authors did not disclose** |
| Where it runs | Only on this iPhone. No audio is sent anywhere. Claude never receives audio |
| Size | About 81 MB (f16 weights, `.lgdm`), downloaded once, the same on disk |

The owner accepted the risk that the training data is not fully disclosed (BUILD61 §3, "Права на модель"). We
say so wherever the model is described: the model's pack detail (Sound packs › Models › Stem separation), Settings ›
About La Grilla (third-party notices) and this page. The model never puts sound into an export: the separated audio
is the musician's own import.

## The model pack

- One `kind: "model"` entry, id `stems-model`, in the existing `packs.json` (integrator decision; no separate
  `models.json`). `minAppBuild` is 61, so build 60 never offers it, and model packs never appear in the sound library.
- The file is `stems-model-v1.lgdm` on the pack server; the app checks its size and sha256, then moves it to
  `Application Support/Models/stems-model/v1/htdemucs-4s.lgdm` (excluded from backup). It is never decoded.
- `StemsModel.defaultPack` carries placeholder size and sha256 until the weights are exported. While the placeholder
  stands, "Download" says honestly that the model cannot be downloaded yet.
- Publishing: `scripts/instruments/upload_packs.py --add-stems-model htdemucs-4s.lgdm` measures the file, writes the
  entry into `packs.json` and uploads it; `packs.json` goes last, as for every pack.

## Flow

1. **Choose a song** from "Any song" (Projects › From a song…, Grid › Song to stems…, the command field), or open a
   file from Files, "Open in…" or the Share sheet (Info.plist declares `public.audio` and `public.movie` as Alternate).
   Opening from outside asks first: separate, practise without separating, or cancel. The open song is never touched.
2. **Check.** The file is copied into the stem library by content, probed (length, format, protection) and its tempo
   estimated from the first two minutes. The page shows the result mode, a part to take when the song is longer than
   ten minutes or 256 bars, the detection switches, and the honest numbers: the time on this iPhone by class (A13–A14
   "about 3–6 min", A15–A16 "about 2–3 min", A17+ "about 1–2 min" for 3 minutes, scaled by length), the stems' size,
   the free space and the model. Separation needs room for the stems, the model when it is missing, and 500 MB more.
3. **Separate.** `StemRunner` reads the song (AVFoundation, 44.1 kHz stereo, one segment at a time), runs the engine
   segment by segment (7.8 s with 25 % overlap), resamples to 48 kHz and appends Int16 stereo CAF files. After every
   segment the files are synced and a checkpoint is written. The time left is measured after three segments and
   rounded to 10 s (under a minute) or 30 s. Heat slows it down (2 s between segments when serious, pauses when
   critical); Low Power Mode and heat use one thread.
4. **Background.** The job is submitted as a `BGContinuedProcessingTask` (iOS 26, `com.alexgazin.LaGrilla.stems.*`):
   iOS shows its progress and lets it finish. If the system refuses, the screen says so and the job continues from the
   last finished segment when La Grilla is back. A stopped, expired or killed job always continues from its checkpoint
   and writes the same bytes an uninterrupted run would.
5. **Open the song.** A new song: named after the track, tempo and first downbeat from the drums (the downbeat on a
   bar line, the pickup kept), the key from other + bass, one section "Song", the chord draft on the (muted) chord
   track, and the stems as stereo audio tracks at unity gain in their role colours (vocals mint, drums, bass, other and
   backing harmony). Without a steady tempo the grid is off and the stems play as they are. The song is schema 18.

## Storage

```
Application Support/Stems/<source sha256>/
  source.<ext>                          the import, kept to separate again
  <model>/<start>-<end>/                one set per model and range
    vocals.caf drums.caf bass.caf other.caf | vocals.caf backing.caf
    stemset.json                        StemSetRecord
    job.checkpoint, job-N.engine        while a separation runs
```

- Everything is excluded from backup: stems can be made again and the original is in the musician's Files.
- A song refers to a stem by (source sha256, model, range, kind): `AudioAssetRecord.origin == .stem` with a `StemRef`,
  Int16 stereo 48 kHz, up to 128 MB. The recording is resolved in the library, never copied into the project.
- "Remove stems (keep the original)" deletes the stem files; the song's stem tracks fall silent with "audio removed"
  and "Separate again". "Remove completely" deletes the source and every set made from it.

## Sharing and rights

- Under the import, always: "For personal practice. Share only what you have the rights to." The first import shows
  the longer note once.
- **Portable project files leave stems out by default** (manager decision D3). The receiver sees silent stem tracks
  ("audio on the original device"); separating the same song file there links them again by source, model and kind
  (never by the stems' own sha256, which can differ between chips). Export › Project has an "Include stems" switch
  with a rights reminder.
- Audio exports of a song with stems show "This song contains audio from an imported recording. Publish only if you
  have the rights." Nothing is blocked. Remix links never carry audio.

## Chords and notes from a stem

The stems panel's "Chords and notes from a stem…" runs 59's voice-to-MIDI analysis on a stem: vocals → melody,
bass → bass line (an octave rule fixes notes below A1 that the tracker finds an octave up), other or backing →
chords or the top line, drums → a "Rhythm · draft" take. At most five minutes per run, read in windows of two
minutes. The result is reviewed with 59's components (chord strip with confidence dots, mini roll, beatbox lanes) and
applied as one edit with one Undo; the stem never changes.

## Tests

- Domain (`swift test`): `StemSeparationTests`, `StemRunnerTests` (fixture engine: files, layouts, stop and resume
  with identical bytes, a failure kept as a checkpoint, an engine that is not there), `StemLibraryTests`,
  `StemProjectTests`, `StemNotesTests`, `StemsModelPackTests`.
- UI (`UITests/Build61StemsUITests.swift`): `--stems-fixture=<ready|slow|protected|too-short|no-space|oom|long-300-bars|
  instrumental|no-tempo>` replaces the separation with the fixture engine and a synthetic song; `--stems-model=<none|
  installed|downloading>` fakes the model. Nothing a fixture makes is presented as a real recording.

## Verified only on a device

The engine's speed and memory on A13–A18 (the gate in architect §A1.6), `BGContinuedProcessingTask` and the system's
progress, decoding protected and unusual files, the "ready" notification, heat and battery behaviour.
