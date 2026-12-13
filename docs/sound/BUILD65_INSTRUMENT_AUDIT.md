# Build 65 · Instrument realism audit (engineer T)

What every instrument the app can play, or a generator can pick, really is when it reaches the
speaker, measured through the kernel, and why some of it sounds like "children's MIDI". Scope: the
instruments, the sampler engine and how a single part is played. Pan maps, room sends, voicings,
the pad bed and dynamics arcs belong to engineer R; per-voice level trims to engineer B.

## How it was measured

A temporary probe test (deleted before the commit) built every core bank from
`Resources/Instruments/core` the way the app does (`PreparedStudioBank.makeInPlace`), plus the
legacy LGS2 banks, the v1 `.lgpcm` recordings, the arranger's synthesized timbres, the modeled
instruments, the stand-in synths and the built-in voice, and rendered one probe song per
instrument through `OfflineRenderer` (48 kHz, 24-bit, isolated track, 120 BPM, a melody track):

- bars 0–1: eight repeated notes at velocity 96 (repeat variation, level spread, pitch spread);
- bar 2: the same note at velocity 40 and 120 (dynamic range, brightness ratio = spectral
  centroid of the loud note over the soft one; 1.00 means velocity changes nothing but level);
- bar 3: a four-note chord released at 8.0 s (release time to −40 / −60 dB after note-off);
- bars 6–7: one note held 4 s (how long it rings, decay slope, wobble);
- bar 9: a stepwise eight-note line (the level dip between notes: a hole means no legato).

Columns in the tables below: **width** = side/mid level in dB (−99 = pure mono); **rep‰** =
1 − correlation between repeated notes, ×1000 (0 = the identical recording every time; values
above ~100 are mostly the ±5 cent per-hit pitch spread decorrelating bright, high notes, not real
variety); **dyn** = level difference velocity 40 → 120 in dB; **bright** = centroid ratio loud/soft;
**rel40** = ms from note-off to −40 dB (4000 = the sample rings out, note-off ignored); **ring** =
seconds the held note stays within 40 dB of its peak (4.00 = still sounding).

## Format facts (all instruments)

| Source | What it is | Rate / channels | Layers / RR / release | Notes |
|---|---|---|---|---|
| Core banks (`Resources/Instruments/core`, 73 melodic + 8 kits, 41 MB) | LGS3, AAC 128k in .m4a | 32 kHz, **mono** | 1–3 layers, RR 1 (hang, spiccato, kits 2–3), **no release zones** | `scripts/instruments/core.py` hardcodes mono 32 kHz and scales zone length down to fit the disk budget (`timeScale`, e.g. grand-steinway 0.808) |
| Packs (downloadable, `scripts/instruments/packs.py`) | LGS3 `.lgs3` cache decoded from AAC 256k (or FLAC) | 44.1/48 kHz, stereo where the source is | all layers, all RR, release zones | 62 of 103 catalog rows have a stereo pack. **Until 65 the kernel played a stereo pack as the mean of L and R** — packs were stereo on disk and mono in the ear |
| Legacy LGS2 `piano-v2`, `steel-guitar` (build 58) | `scripts/prepare_factory_instruments.py` | 32 kHz mono | 4 / 3 layers, no RR, no release | Built from Meta Open Sound **web previews**: the script fetches `ogg/` paths from the Meta-open-sound repo (commit 514c926e) and downmixes with `-ac 1`. ffprobe of a source file: **Ogg Vorbis, 48 kHz, 1 channel** (lossy). The `nylon-guitar-v2` recipe parses `meta-nylon-guitar.sfz`, whose regions also point at the `.ogg` previews. The releases of the same libraries carry 48 kHz / 24-bit stereo WAV under CC0 (their READMEs list the `.wav` names) |
| v1 `piano.lgpcm`, `nylon-guitar.lgpcm` | LGS1 | mono | 1 layer | the arranger's "Acoustic piano" |
| Arranger timbres (`ArrangerTimbre`) | synthesized at draft time (`PreparedTrackDraft`) | 32 kHz mono | single cycle loops | flute, bansuri, gong, ambient pad |
| Modeled instruments (app) | synthesized banks | mono | 1 | electric piano, marimba, vibraphone, organ, alto sax, handpan |
| Stand-ins (`AudibleArrangement`) | kernel synths | mono | — | bass saw, lead square, struck, pad: for soundless parts and pack-only instruments without their pack |
| Built-in voice | two sine partials | mono | — | what a track without any sound plays |

Every single source rendered pure mono (width −99) before 65; the only stereo in a song came from
pan and the room sends.

## Measurements before (build-65 base engine)

### Core melodic banks

| id | bank | width | rep‰ | dyn | bright | rel40 | ring |
|---|---|---|---|---|---|---|---|
| accordion | z11 L1 RR1 loops | −99 | 42 | 10.8 | 1.00 | 60 | 4.00 |
| archtop-guitar | z48 L3 RR1 | −99 | 42 | 13.2 | 2.99 | 4000 | 1.72 |
| balafon | z5 L1 RR1 | −99 | 71 | 11.2 | 1.00 | 4000 | 0.58 |
| banjo | z13 L1 RR1 | −99 | 11 | 12.0 | 1.00 | 4000 | 0.36 |
| bass-finger | z33 L3 RR1 | −99 | 41 | 21.9 | 1.04 | 4000 | 1.74 |
| bass-flatwound | z45 L3 RR1 | −99 | 7 | 18.0 | 2.19 | 4000 | 1.74 |
| bass-vintage | z45 L3 RR1 | −99 | 16 | 23.4 | 2.00 | 4000 | 1.68 |
| bassoon | z12 L1 RR1 loops | −99 | 36 | 10.8 | 1.02 | 130 | 4.00 |
| brass-section | z30 L2 RR1 loops | −99 | 48 | 26.4 | 1.39 | 160 | 4.00 |
| cello-solo | z26 L2 RR1 loops | −99 | 128 | 33.1 | 1.41 | 270 | 4.00 |
| cellos | z26 L2 RR1 loops | −99 | 22 | 30.1 | 1.32 | 280 | 4.00 |
| clarinet | z22 L2 RR1 loops | −99 | 4 | 22.0 | 0.89 | 130 | 4.00 |
| concert-flute | z10 L1 RR1 loops | −99 | 47 | 11.3 | 1.00 | 130 | 4.00 |
| concert-harp | z46 L2 RR1 | −99 | 10 | 14.5 | 1.02 | 4000 | 1.78 |
| concert-marimba | z27 L3 RR1 | −99 | 20 | 27.2 | 0.74 | 4000 | 1.06 |
| contrabass | z22 L2 RR1 loops | −99 | 9 | 24.8 | 1.03 | 270 | 4.00 |
| dan-tranh | z26 L2 RR1 | −99 | 17 | 17.1 | 1.73 | 4000 | 1.60 |
| didgeridoo | z3 L1 RR1 loops | −99 | 55 | 11.4 | 1.14 | 210 | 4.00 |
| electric-clean | z48 L3 RR1 | −99 | 35 | 20.7 | 1.43 | 4000 | 1.60 |
| electric-muted | z17 L1 RR1 | −99 | 42 | 11.6 | 1.00 | 4000 | 0.52 |
| electric-overdrive | z34 L2 RR1 | −99 | 322 | 11.4 | 1.09 | 130 | 3.64 |
| folk-harp | z40 L2 RR1 | −99 | 7 | 22.4 | 0.66 | 4000 | 1.72 |
| french-horn | z22 L2 RR1 loops | −99 | 6 | 19.8 | 1.21 | 170 | 4.00 |
| glockenspiel | z14 L2 RR1 | −99 | 487 | 23.2 | 1.93 | 4000 | 1.50 |
| grand-steinway | z87 L3 RR1 | −99 | 44 | 12.5 | 1.55 | 320 | 2.44 |
| hand-chimes | z14 L1 RR1 | −99 | 31 | 12.0 | 1.00 | 400 | 2.40 |
| hang | z36 L2 RR2 | −99 | 128 | 11.9 | 1.36 | 1180 | 1.92 |
| harmonica | z20 L2 RR1 loops | −99 | 222 | 17.4 | 1.15 | 70 | 4.00 |
| harpsichord | z20 L1 RR1 | −99 | 55 | 11.4 | 1.00 | 4000 | 1.58 |
| honky-tonk | z31 L1 RR1 | −99 | 63 | 10.4 | 1.00 | 100 | 2.10 |
| kalimba | z9 L1 RR1 | −99 | 5 | 10.8 | 0.99 | 4000 | 1.34 |
| mbira | z13 L1 RR1 | −99 | 165 | 11.3 | 1.00 | 4000 | 1.60 |
| nylon-guitar-v2 | z48 L3 RR1 | −99 | 12 | 18.1 | 2.05 | 0 | 1.94 |
| oboe | z9 L1 RR1 loops | −99 | 143 | 11.3 | 1.00 | 130 | 4.00 |
| ocarina | z6 L1 RR1 loops | −99 | 12 | 10.7 | 0.99 | 130 | 4.00 |
| organ-church | z42 L2 RR1 loops | −99 | 45 | 19.3 | 1.43 | 550 | 4.00 |
| organ-drawbar | z16 L1 RR1 loops | −99 | 58 | 11.3 | 1.00 | 30 | 4.00 |
| piccolo | z5 L1 RR1 loops | −99 | 61 | 11.3 | 1.00 | 130 | 4.00 |
| psaltery | z8 L1 RR1 | −99 | 103 | 12.4 | 1.00 | 4000 | 1.70 |
| recorder | z9 L1 RR1 loops | −99 | 26 | 11.2 | 1.00 | 130 | 4.00 |
| rhodes | z45 L3 RR1 | −99 | 15 | **4.8** | 1.73 | 50 | 2.06 |
| sax-alto | z24 L2 RR1 loops | −99 | 33 | 15.5 | 1.15 | 130 | 4.00 |
| sax-baritone | z24 L2 RR1 loops | −99 | 43 | 15.4 | 1.25 | 130 | 4.00 |
| sax-tenor | z24 L2 RR1 loops | −99 | 37 | 22.2 | 1.18 | 130 | 4.00 |
| strings-ensemble | z32 L2 RR1 loops | −99 | 117 | 25.0 | 0.93 | 260 | 4.00 |
| strings-pizz | z30 L2 RR1 | −99 | 19 | 28.8 | 0.77 | 4000 | 0.80 |
| strings-spiccato | z64 L2 RR2 | −99 | 17 | 25.6 | 1.08 | 4000 | 0.46 |
| strings-tremolo | z22 L2 RR1 loops | −99 | 102 | 37.1 | 1.05 | 260 | 4.00 |
| strumstick | z22 L2 RR1 | −99 | 117 | 25.5 | 2.38 | 4000 | 1.42 |
| tex-* (10 textures) | z2–6 L1–2 RR1 | −99 | 16–516 | 9–15 | 1.00 | 20–2490 | 2.0–4.0 |
| timpani | z21 L3 RR1 | −99 | 5 | 11.7 | 1.02 | 60 | 2.04 |
| trombone | z18 L2 RR1 loops | −99 | 41 | 27.9 | 0.70 | 160 | 4.00 |
| trumpet | z20 L2 RR1 loops | −99 | 46 | 30.5 | 1.16 | 160 | 4.00 |
| trumpet-muted | z16 L2 RR1 loops | −99 | 183 | 25.4 | 1.51 | 160 | 4.00 |
| trumpet-staccato | z20 L2 RR1 | −99 | 515 | 30.0 | 1.89 | 4000 | 0.50 |
| tuba | z10 L1 RR1 loops | −99 | 20 | 10.6 | 1.04 | 160 | 4.00 |
| tubular-bells | z14 L2 RR1 | −99 | 384 | 17.8 | 1.15 | 1000 | 2.84 |
| ukulele | z12 L1 RR1 | −99 | 102 | 11.5 | 1.00 | 0 | 1.84 |
| upright-arco | z30 L2 RR1 loops | −99 | 4 | 21.7 | 1.75 | 200 | 4.00 |
| upright-piano | z60 L2 RR1 | −99 | 13 | 20.8 | 1.14 | 120 | 2.12 |
| upright-pizz | z36 L3 RR1 | −99 | 3 | 19.7 | 1.22 | 4000 | 1.40 |
| vibes | z22 L2 RR1 | −99 | 63 | 15.6 | 1.79 | 500 | 2.50 |
| violas | z24 L2 RR1 loops | −99 | 34 | 39.3 | 0.92 | 250 | 4.00 |
| violin-solo | z11 L1 RR1 loops | −99 | 71 | 11.4 | 1.00 | 260 | 4.00 |
| violin-solo-pizz | z10 L1 RR1 | −99 | 70 | 11.3 | 1.00 | 4000 | 0.80 |
| violins | z20 L2 RR1 loops | −99 | 64 | 26.7 | 1.16 | 270 | 4.00 |
| xylophone | z16 L2 RR1 | −99 | 73 | 24.7 | 1.46 | 4000 | 1.00 |

Core kits (8): mono 32 kHz, 2–3 layers, RR 2–3 (orchestral RR 1); the kick's repeat variation is
1–155‰, the snare's 13–357‰: kits were already the most "alive" sources.

### Other sources

| source | what | width | rep‰ | dyn | bright | legato dip |
|---|---|---|---|---|---|---|
| piano-v2 (LGS2) | Meta preview, 32k mono z66 | −99 | 9 | 29.9 | 0.86 | −5.6 dB |
| steel-guitar (LGS2) | Meta preview, 32k mono z45 | −99 | 9 | 16.6 | 2.92 | −4.8 dB |
| v1 piano | 1 layer | −99 | **0** | 9.5 | 1.00 | **−40 dB** |
| v1 nylon guitar | 1 layer | −99 | 6 | 10.0 | 0.73 | −8 dB |
| arranger flute | synthesized cycle | −99 | **0** | 9.5 | 1.00 | **−22 dB** |
| arranger bansuri | synthesized cycle | −99 | **0** | 9.5 | 1.00 | **−26 dB** |
| arranger gong | synthesized | −99 | 311 | 7.7 | 0.68 | −10 dB |
| arranger ambient pad | synthesized | −99 | **0** | 9.5 | 1.00 | **−61 dB** |
| modeled organ / alto sax | synthesized bank | −99 | **0** | 9.5 | 1.00 | −10 / −24 dB |
| modeled e-piano / marimba / vibes | synthesized bank | −99 | 76 / 5 / 41 | 5.8 / 8.3 / 4.7 | ~1.0 | −7…−9 dB |
| handpan (modeled) | synthesized | −99 | 6 | 0.5 | 1.09 | −8 dB |
| stand-in bass / lead / struck | kernel synth | −99 | **0** | 9.5 | 1.00 | −3…−7 dB |
| stand-in pad | kernel synth | −99 | 299 | 1.9 | 1.05 | −2 dB |
| built-in voice | two sine partials | −99 | **0** | 9.5 | 1.00 | −11 dB |

A dynamic range of exactly 9.5 dB with brightness 1.00 is the velocity curve alone: the source
has no velocity timbre at all.

## The ten most toy-like sounds (MIDI-ness 10 = worst) and why

1. **Built-in voice — 10.** Two sine partials, identical on every hit (rep 0), velocity only
   changes level. It plays wherever a track has no sound at all.
2. **Stand-in synths (bass saw, lead square, struck) — 9.** What a pack-only instrument plays
   without its pack, and what a generated part with no recording plays. Identical repeats, no
   velocity timbre, no body. (B's `AudibleArrangement`; the instrument browser already badges a
   pack-only instrument "Download to play", and the export receipt names a stand-in.)
3. **Arranger flute and bansuri — 9.** Synthesized single-cycle loops for the chillhop and
   ambient arrangements; identical repeats, a 22–26 dB hole between legato notes, no breath.
   **Fixed in 65:** the concert flute recording plays them (below).
4. **v1 "Acoustic piano" (`piano.lgpcm`) — 8.5.** One velocity layer, the identical sample every
   hit, a 40 dB hole between notes of a line (no release). The arranger's piano.
   **Fixed in 65:** the concert grand plays it.
5. **Arranger ambient pad — 8.** Synthesized, static (rep 0), a 61 dB hole between notes. It is
   the pad bed (R's area): left as is.
6. **Modeled organ and alto sax — 8.** Synthesized banks with no variation at all. The recorded
   organs and saxes in the catalog replace them wherever a generator picks the instrument.
7. **One-layer solo winds and strings in the core (concert flute, oboe, piccolo, recorder,
   ocarina, bassoon, tuba, violin solo) — 7.** One velocity layer (brightness 1.00, dynamic range
   = the curve), one take per note, no slur (every note re-attacks), no breath or bow swell, mono.
8. **One-layer plucked and world instruments (banjo, ukulele, kalimba, mbira, psaltery,
   harpsichord, honky-tonk, electric-muted, hand-chimes, violin-solo-pizz) — 7.** One layer, one
   take, and the engine ignored note-off for ringing instruments: a muted chop rang out its whole
   sample (rel40 4000 ms). Guitars, basses and harps had the same note-off problem.
9. **Core pianos' short life — 6.5.** No release samples in the core, tails cut to fit the disk
   budget: the concert grand's held note is gone after 2.4 s, the upright after 2.1 s, the Rhodes
   after 2.1 s with only 4.8 dB between velocity 40 and 120. No pedal: a chord ends exactly at its
   written length.
10. **Legacy piano-v2 / steel-guitar — 6.** Built from lossy mono Vorbis web previews of
    libraries whose release WAVs are 48 kHz / 24-bit stereo; downmixed and resampled to 32 kHz.

Everything else in the core is a real multi-sampled recording that suffers mainly from the shared
limits: mono, 32 kHz, one take per note, and a part played exactly on the grid with written
lengths.

## What 65 changed, measured after (same probe, track playing with realism)

Same probe song and renderer; "after" marks the probe track as a realism track
(`Track.instrumentRealism`), as a generated song's voices are. Saved songs keep the "before"
sound except for the stereo of an installed stereo pack (the fix).

All numbers below are from the final run (kernel at the last commit: borrowed takes length-,
level- and brightness-matched).

**Stereo.** A real stereo recording (jRhodes3d, CC0, 15 notes of layer 4, built as a stereo LGS3
bank under the `rhodes` id): side/mid **−17.7 dB** (the 65 base engine: −∞, the mean of L and R).
Core banks are mono; on a realism track they now get width from key spread and ensemble:

| family | width before → after (side/mid dB) |
|---|---|
| string sections, brass section, textures | −99 → −7.4 … −10 |
| organs | −99 → −11.8 / −12.6 |
| guitars, plucked, harps | −99 → −12.8 … −21.9 |
| pianos, mallets, world | −99 → −9.2 (glockenspiel) … −22.7 (Rhodes −33.9) |
| solo winds, brass, strings | −99 → −19 … −25.6 |
| basses, timpani | −99 → −99 (kept centred on purpose) |

Loudness: width, key spread and ensemble are constant-power (fix after the first device build).
They first kept the mono sum L+R and so added the side's energy on top: on a meter that reads both
channels (K-weighted, kernel test) the piano profile read +0.1 LU, a section +0.55, a stereo
pack's recorded side +0.5, everything at 1 +2.7, and off the centre the side mixed with the pan
(a low piano line spread left on a track panned right: −2.9 LU). Now each voice's mid and side
scale together to the voice's own energy (key position, recorded side and its correlation with the
mid, measured per zone at seal), the ensemble's copy takes its energy from the centre's highs, and
the side turns the pan position (L = mid·panL + side·panR, R = mid·panR − side·panL): every case
reads within ±0.1 LU (everything at 1: −0.2) with its width unchanged. The mono sum plays at
1/√(1 + side²/mid²): −0.1 dB for the piano profile, −0.8 dB in the highs of a section, about
−0.5 dB for a stereo pack. The probe's loudness of keys, guitars, mallets, plucked, world and
basses moved by −0.8 … +1.0 LU (borrowed takes), winds and solo strings by the line changes below.

The 5.8 dB a device heard on the house backing's piano was the pedal, not the stereo: the feel
rolls a block chord over 4–15 ms, and the pedal took each rolled note's neighbour as the part's next
note, so every stab "sounded until the next note" and was held to the chord change (4.5× the sound;
the bass fell to −8 LU under the chords on a phone). A chord's notes within 30 ms of its first now
count as one onset (`PartArticulation.chordOnsetMs`): the stabs stay stabs, realism moves the
backing's chords by 0.0 LU and the bass sits −2.1 LU under them again.

**Repeated notes.** One take per note now plays about half its hits from a neighbour within 2–3
semitones, but only a neighbour that rings at least 80% as long, is played at the note's own level
(±6 dB) and sounds within 300 cents as bright (RMS frequency of the first 250 ms, both transposed to
the note). Repeat variation (‰, 1 − correlation): banjo 11 → 253, upright-pizz 3 → 430,
electric-clean 35 → 457, electric-overdrive 322 → 763, nylon-guitar-v2 12 → 96, bass-flatwound
7 → 79, accordion 42 → 99, honky-tonk 63 → 124, brass-section 48 → 101. Median over the core
44 → 60‰. Where no neighbour sounds alike, the note keeps its own take: grand 44 → 19, Rhodes
15 → 8, harpsichord 55 → 51 (a pianist's repeated note is the same string anyway). Banks with real
round robin (hang, spiccato, kits) keep their own takes.
Level of the repeats: median spread 1.19 → 1.25 dB; worst nylon-guitar-v2 2.8 dB (before the
level match borrowed takes jumped up to 6 dB). Brightness of the repeats (spectral centroid
spread): median 5 → 6 cents; before the brightness check borrowed takes swung by up to 900 cents
(bass-vintage 904, dan-tranh 739, honky-tonk 649 → now 3, 5, 9); still wide after it: archtop
617, banjo 606, upright-pizz 328 (their neighbours pass the RMS-frequency check; listen, and if a
repeated note sounds uneven lower that id's `borrow` in `InstrumentRealism.Profile`).

**Velocity → timbre.** One- and two-layer banks used to brighten by nothing (centroid ratio loud /
soft 1.00): now accordion 1.24, harpsichord 1.65, kalimba 1.77, mbira 1.45, didgeridoo 2.03,
tuba 1.35, violin-solo 1.20, textures 1.23–1.43. Level range velocity 40 → 120 mostly moved by
0–2 dB (the darker soft note reads a little quieter: honky-tonk 10.4 → 12.1, electric-muted
11.6 → 13.4; textures +2–6 dB). Rhodes stays the narrowest at 4.8 → 5.8 dB: only real layers fix
it (the jRhodes3d stereo bank measures 11.7 dB).

**Note-off.** Guitars, basses and plucked strings stop at note-off (damping 0.1–0.25 s) instead of
ringing out their sample: a chord released mid-ring now ends within the damping time (verified on
the rendered envelopes; the probe's −40 dB release column is not meaningful where the core zone
had already ended before note-off).

**Lines.** Woodwinds, brass and solo strings on a melody play one note at a time and slur steps;
repeated notes and leaps are tongued (a 70 ms breath), so the probe's stepwise line now has a
breath between some notes where it used to re-attack every note with no gap (legato dip, dB:
flute −3.9 → −12.6, clarinet −0.3 → −16.2, trumpet −0.9 → −7.0, violin −1.3 → −6.5, cello
−0.6 → −4.1), and its long note swells (−3 dB in, +0.5 dB at half, −2 dB out: about 1 dB less
loudness on a held note). The probe's four-note chord on these instruments now plays one note (a
wind cannot play chords), so their whole-probe loudness reads 1.6–7 LU lower; a real line is
unaffected.

**Arranger timbres.** The track builder's chillhop and ambient arrangements now play the concert
grand instead of the v1 one-layer piano (one layer → three, legato dip −40 → −5 dB), the concert
flute instead of the synthesized flute and bansuri (rep 0 → 21‰, dip −22 / −26 → −4 dB before
articulation) and the recorded gong. (Measured on the recordings themselves; the routing is
covered by a unit test, the arranger songs were not re-probed.) The ambient pad (R's bed) is
unchanged.

Unchanged by design: the built-in voice, the stand-in synths and the modeled instruments (they
have no catalog recording to play; the instrument browser badges a pack-only instrument
"Download to play"), the handpan (owner's decision), and the legacy LGS2 banks' content.
