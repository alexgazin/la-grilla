# Build 65 · Plan for new recordings and stereo banks (engineer T)

The owner's decisions (65): CC0 and CC BY sources are allowed; **stereo goes into the downloadable
packs; the built-in core stays as it is** (mono, 32 kHz, 41 MB of a 60 MB budget); the handpan stays
as it is. Engineer V rebuilds the packs; this page says what the engine plays, what the converter
must produce, and which recordings to get first. Nothing here was downloaded by T; the source
research is in `Свободные библиотеки сэмплов для La Grilla.md` (owner's folder).

## 1. What the engine accepts (build 65)

No LGS version bump: **LGS3 version 1**, unchanged. Old core banks, old packs and the legacy LGS2 /
LGS1 banks load and play exactly as before.

| Field | Accepted | Notes |
|---|---|---|
| Container | LGS3 bank built in memory (`lg_sample_alloc_v3` + `lg_sample_seal`) from a core `.m4a` + `.json`, or streamed from a pack's `.lgs3` cache (header "LGS3", u32 version 1) | the `.lgs3` cache is written at install by `lg_pack_write_*` (from the pack's AAC-LC .m4a decoded on device) or by `lg_pack_decode` (from FLAC) |
| Channels | 1 or 2, 16-bit PCM, interleaved L R | STEREO flag (16) set exactly when channels = 2; the cache refuses a mismatch |
| Rate | 8 000–96 000 Hz per bank | packs at 44 100 or 48 000; the kernel resamples per voice |
| Codec of the shipped file | AAC-LC in .m4a (core 128k mono; packs 256k stereo / 128k mono) or FLAC (`lg_pack_decode`) | decoded once at install; playback reads PCM |
| Zones | ≤ 4096: pitch, velocityTop, variant, kind (0 note, 1 release), offset, frames, residentFrames, loopStart, loopEnd, tuneCents (±2400), gainDB (±12), fileOffset | sorted by (pitch, velocityTop, variant) within each kind |
| Velocity layers | ≤ 16 per kind; the hardest layer's velocityTop must be 127 | a layer missing within 3 semitones borrows the nearest layer's zone |
| Round robin | ≤ 16 variants, numbered 0, 1, 2… per (pitch, layer) | picked by a seeded hash of (track identity, tick, pitch): deterministic per song |
| Release samples | kind-1 zones, same layer rules | played at note-off at `releaseGainDB` (−4 dB for catalog instruments with `release` or `full.releaseSamples`), scaled by min(1, held / 0.3 s) |
| Loops | loopStart/loopEnd in frames (sustained instruments) | crossfaded; streamed zones may be longer than resident |
| Flags | RINGS_OUT 1, HERMITE 2, KIT 4, STREAMED 8, STEREO 16 | |
| Resident frames | ≤ 16 000 000 per bank | streamed packs keep a 200 ms head resident |

**New in 65 (kernel, `lg_track_realism`, additive C API):** a STEREO bank's side (L − R)/2 is
played when the track's realism width is above 0, so a stereo pack is heard in stereo with the
same mono sum. The domain sets width 1 on every track whose catalog entry has `full.stereo = true`
(`InstrumentRealism`), so V only has to ship the bank with channels 2 and the STEREO flag and keep
`stereo: true` in the catalog row. Before 65 the kernel played the mean of L and R: the 62 stereo
packs were stereo on disk and mono in the ear.

Also new, per track and only for realism tracks: key spread (a keyboard or harp spread low-left to
high-right, a section high-left as seen from the hall), ensemble (decorrelated side copy, lows
centred), borrowed round robin (a bank with one take per note plays about half its hits from a
neighbouring note, ≤ 2–3 semitones, so even a single-take bank varies; the borrowed take plays at
the level of the note's own take, ±6 dB, from the RMS of each zone's first 250 ms measured when the
bank is sealed, and a neighbour is skipped if it would ring less than 80% as long or sound more than
300 cents brighter or duller, by the RMS frequency of the same 250 ms), damping (a ringing
instrument stops at note-off like a hand on the string), stronger velocity tone for banks with one
or two layers (a velocity-40 note's low-pass ≈ 3.4 octaves above it for one layer). Real round
robin and real layers in a pack always win: borrowing only touches note zones with a single
variant.

## 2. What the converter needs (packs and, if ever wanted, the core)

`scripts/instruments/packs.py` already produces what the engine wants: source rate (44.1/48 kHz),
stereo when any source is (`_source_format`), AAC 256k stereo, every layer, every round robin and
every release zone (`pick.full_zones`), FLAG_STEREO. For V's rebuild:

1. **Keep `_source_format`'s rule** (stereo if any source is stereo) but check each library's
   stereo is a real stereo pair, not two identical channels: a dual-mono source should go mono
   (half the size, nothing lost). Suggested test: side/mid < −40 dB over all zones ⇒ mono.
2. **Release zones:** keep `releases: true` for pianos, harpsichords, organs, accordion,
   harmonica and guitars; set the catalog row's `full.releaseSamples = true` so the expression
   sends `releaseGainDB`.
3. **Round robin:** keep the source's variants (≤ 16) and number them 0, 1, 2… per (pitch, layer).
   Do not fake round robin by duplicating a take; the engine borrows neighbours on its own.
4. **Layers:** up to 16, the hardest at 127, spread `velocityTop` over the source's dynamics.
5. **Width check:** add a verify step that renders one note per bank through the kernel with width 1
   and reports side/mid (a stereo pack below −30 dB is not worth its doubled size).
6. **Meta piano / nylon / steel:** build from the release WAVs (48 kHz / 24-bit stereo, CC0), not
   from the `ogg/` web previews `scripts/prepare_factory_instruments.py` fetches (Ogg Vorbis
   48 kHz mono, downmixed again with `-ac 1`). Retire the LGS2 `piano-v2` / `steel-guitar` banks in
   favour of LGS3 recipes once the packs exist (LGS2 stays mono-only: `lg_sample_create_v2` has no
   stereo path, by design).

If the core is ever allowed to grow (not planned: the owner keeps it as is), `core.py` would need:
per-recipe `rate`/`channels`/`bitrate` instead of the module constants `RATE = 32_000`,
`BITRATE = "128k"` and `channels=1` in `_prep_zone`, `encode_aac`, `decode_m4a` and the compare
step; FLAG_STEREO when channels = 2; the size estimate (≈ 12.5 kB/s mono) scaled by bitrate; the
decoded frame count divided by 2·channels; release zones allowed in `pick.core_zones`; and a
longer `timeScale` floor for hero pianos (the grand is cut to 0.81 of its window today, so its
held notes die after 2.4 s).

## 3. Recordings to get, by family (priority order)

| # | Family / instrument | Why (audit) | Source (CC0 / CC BY) | Pack |
|---|---|---|---|---|
| 1 | Concert grand + upright | the most-played instrument; core tails 2.1–2.4 s, no releases in core | Salamander Grand (CC BY 3.0, 48k stereo, 16 layers, releases); Meta piano release WAVs (CC0) | steinway-full / new salamander pack |
| 2 | Nylon and steel acoustic guitars | strummed parts; legacy banks from lossy mono previews | Meta nylon / steel release WAVs (CC0, 48k stereo, RR) | rebuild nylon-guitar-v2 / steel-guitar packs |
| 3 | Electric guitars (clean, overdrive) | mono, 1–2 layers | FreePats electric guitars (CC0; distorted set is stereo 48k) | electric pack |
| 4 | Electric and upright basses | mono, RR 1, no releases | Black And Blue basses (CC0) | bass pack |
| 5 | Strings sections + solo | 1–2 layers, no RR, loops only | VSCO 2 CE (CC0, stereo 44.1k, RR, sustain/staccato/pizz/tremolo) | strings pack |
| 6 | Brass and winds | one-layer flute/oboe/piccolo/tuba in core | VSCO 2 CE brass and winds (CC0); VCSL (CC0) | orchestra pack |
| 7 | Saxophones | 2 layers, mono, no growl/breath layer | VCSL saxes (CC0); Karoryfer Weresax (CC0, mono at source: add a stereo room) | sax pack |
| 8 | Mallets (vibes, marimba, xylophone, glockenspiel) | mono, 2–3 layers | VCSL mallets (CC0, stereo) | mallets pack |
| 9 | Rhodes / electric piano | dynamic range 4.8 dB in core | jRhodes3d (CC0, 44.1k stereo, 5 layers; in `/home/user/sound-sources`) | rhodes pack |
| 10 | Steel drum | none in the catalog | jSteelDrum (CC0) | world pack |

Karoryfer recordings (guitars, basses, cello, Weresax) are mono at the source: they gain most from a
short stereo room or early reflections rendered into the pack (an offline convolution in the build,
not in the engine), which is a pack-build choice for V.

## 4. What changed in 65 that the packs do not need to do

- Stereo playback, key spread and ensemble are the engine's: do not bake panning into the packs.
- Round-robin variety on single-take banks, damping at note-off, more velocity tone on few-layer
  banks, slurs, swells, pedal, strums and rolls are played by the engine and the articulation pass
  (`InstrumentRealism`, `PartArticulation`) on new songs; older songs keep their sound except that
  a stereo pack now plays in stereo (a fix).
- Level and tone matching of borrowed takes is measured by the kernel at seal time, so packs need
  no extra fields for it. What helps it: zones of one layer recorded at a consistent level and
  mic position, so neighbours pass the 300-cent brightness check and actually get lent.
