# Live-phrase sources for La Grilla ("sound like a studio band")

Research date: 2026-12-13. License rule applied: **only CC0 or CC BY (any version)** may ship. Licenses below
were read on the dataset's own page (Zenodo record, Magenta dataset card, DrumGizmo kit page, Freesound sound
page) unless marked "unverified". Nothing large was downloaded.

Legend: OK = passes license rule. FLAG = passes on paper but has a caveat. EXCLUDED = fails rule.

---

## TL;DR: top 5 for "AI song sounds like a studio band"

| # | Source | License | Size | Why |
|---|---|---|---|---|
| 1 | **Groove MIDI Dataset (GMD)** – Google Magenta | CC BY 4.0 | 13.6 h, 1,150 MIDI files, ~22k measures, 10 drummers, 18 styles; MIDI-only zip 3.1 MB | Real drummers' performances (velocity + micro-timing), tagged by style / BPM / beat-vs-fill. Best "drummer brain" available under CC BY. |
| 2 | **DrumGizmo multi-mic acoustic kits** (DRSKit, MuldjordKit, CrocellKit) | CC BY 4.0 | 13–16 mic channels each; CrocellKit ~5.5 GB | Real acoustic kits recorded close/OH/room, multi-velocity. Rendering GMD through these = "Logic Drummer / EZdrummer" architecture, fully CC BY. |
| 3 | **GuitarSet** – NYU MARL | CC BY 4.0 | 360 excerpts x ~30 s (~3 h), 8.2 GB total (mono mic zip 657 MB) | Real recorded acoustic-guitar comping + solos in Rock, Singer-Songwriter, Bossa Nova, Jazz, Funk with chord, beat, tempo and key annotations. Only real-instrument phrase set with chords that passes. |
| 4 | **E-GMD** (audio) / **StemGMD** (stems) | CC BY 4.0 | E-GMD 444.5 h / 90 GB zip; StemGMD 1,224 h / 1.13 TB | Ready-made audio of the GMD human performances: E-GMD = 43 Roland TD-17 kits, stereo; StemGMD = 9 isolated stems x 10 Logic Pro acoustic kits. FLAG: the sounds come from Roland / Apple sample libraries (see notes). |
| 5 | **Freesound CC0 real-instrument loops** (curated; e.g. josefpres 5,110 CC0 sounds incl. real guitar/bass/piano loops with BPM; lennartgreen and esares real acoustic-drum grooves) + **Candombe** and **BRID** (CC BY 4.0 studio percussion) | CC0 / CC BY 4.0 | josefpres 5,110 sounds; Candombe 2 h / 659 MB; BRID 367 tracks / 944 MB | Fills the bass / keys / hand-percussion gaps with real recordings. Quality varies (home studio). Needs per-file curation. |

**Gaps:** there is **no** CC0 / CC BY dataset of real *bass guitar phrases* with annotations (IDMT-SMT-Bass is
NC-ND, FiloBass is restricted research-only). There is also no CC BY set of real *Rhodes / piano comping audio*,
and no CC BY *real multitrack band stems*: MedleyDB, MUSDB18, MoisesDB and Cambridge-MT all fail the rule.
For bass and keys the realistic paths are:
(a) curated Freesound CC0 loops;
(b) human-feel MIDI phrase libraries rendered through good CC BY / CC0 multisamples (Salamander Grand CC BY 3.0, VCSL CC0);
(c) commissioning session players under a written buy-out. This is the Band-in-a-Box RealTracks model and the
only way to get studio-grade bass and keys phrases.

---

## 1. Drums: recorded audio performances / loops / stems

### 1a. E-GMD (Expanded Groove MIDI Dataset): OK (FLAG on kit provenance)
- URL: https://magenta.withgoogle.com/datasets/e-gmd ; Zenodo mirror https://zenodo.org/record/4300943
- License (quoted): "The dataset is made available by Google LLC under a Creative Commons Attribution 4.0 International (CC BY 4.0) License".
- Size: 444.5 h audio, 45,537 sequences (1,059 unique performances x up to 43 kits). Full zip 90 GB (132 GB unzipped); MIDI-only 103 MB; metadata CSV.
- Content: the GMD human performances re-played (MIDI to module) on a Roland TD-17 with **43 kits** ranging from 808 / 909 to acoustic-sounding kits.
- Audio: WAV 44.1 kHz / 24-bit, aligned to MIDI within 2 ms. It is a stereo module output (no multi-mic stems), and it is sample playback, not a mic'd acoustic kit.
- Annotations: drummer id, session, style (primary/secondary), bpm, beat_type (beat / fill), time signature, kit_name, split, plus aligned MIDI with velocity.
- Download: https://storage.googleapis.com/magentadata/datasets/e-gmd/v1.0.0/e-gmd-v1.0.0.zip (90 GB), midi zip `.../e-gmd-v1.0.0-midi.zip`, csv `.../e-gmd-v1.0.0.csv`. No login.
- Attribution: CC BY. Credit Google LLC / Magenta, cite Callender et al. 2020.
- FLAG: the sounds are Roland TD-17 factory samples. Google released the renders under CC BY, so the license on paper is fine, but the acoustic realism is "good e-kit", not "studio room". You can filter by `kit_name` to keep only the acoustic-type kits.

### 1b. StemGMD: OK (FLAG)
- URL: https://zenodo.org/records/7860223 (part 1), https://zenodo.org/records/7882857 (part 2)
- License (Zenodo field): "Creative Commons Attribution 4.0 International (CC BY 4.0) License".
- Size: 1,224 h of audio (more than 136 h of full-kit mixes). Part 1 alone is 6 x 31.1 GB split zips; about 1.13 TB unzipped.
- Content: GMD performances rendered as **9 isolated stems** (kick, snare, toms, hats, cymbals, etc.) through **10 acoustic kits from Logic Pro X**: Bluebird, Brooklyn, Detroit Garage, East Bay, Heavy, Motown Revisited, Portland, Retro Rock, Roots and SoCal. These are styled acoustic kits (Motown, Brooklyn, etc.).
- Audio: 16-bit / 44.1 kHz stereo WAV per stem. Mixes are sums of the stems (no room or bleed modelling).
- Annotations: inherits GMD metadata (style, bpm, beat/fill).
- FLAG: the audio is built from Apple Logic Pro sample content. Apple's Logic license allows its sounds in your own music but forbids redistributing them as standalone samples. A 1.1 TB stem dataset is arguably a derived-content release, and the uploaders chose CC BY, but this is upstream-provenance risk. **Prefer rendering GMD yourself through DrumGizmo kits (1c).** The size is also impractical.

### 1c. DrumGizmo acoustic multi-mic kits (render engine for GMD): OK
These are real acoustic kits recorded in studios with full mic setups and multiple velocity layers. They are not loops. Combined with GMD they give human performances on a real recorded kit.
- **DRSKit v2.1**: https://drumgizmo.org/wiki/doku.php?id=kits:drskit. License (quoted): "The DRSKit drumkit source files are released under the Creative Commons Attribution 4.0 International License." Handcrafted DRSDrums kit with Paiste 602 / Giant Beat cymbals, "suits styles from jazz to rock". 13 channels: amb L/R, kick in/out, hihat, OH L/R, ride, snare top/bottom, 3 toms. Download https://drumgizmo.org/kits/DRSKit/DRSKit2_1.zip
- **MuldjordKit v3**: https://drumgizmo.org/wiki/doku.php?id=kits:muldjordkit. License: "released under the Creative Commons Attribution 4.0 International License". Tama Superstar, 16 channels. Rock/metal. Download https://drumgizmo.org/kits/MuldjordKit/MuldjordKit3.zip
- **CrocellKit v1.1**: https://drumgizmo.org/wiki/doku.php?id=kits:crocellkit. License: "released under the Creative Commons Attribution 4.0 International License". Metal studio kit, 15 channels, about 5.5 GB. Download https://drumgizmo.org/kits/CrocellKit/CrocellKit1_1.zip
- Attribution requirement (from the kit pages): credit wherever other performer credits appear. MuldjordKit asks for "Drum samples provided by DrumGizmo.org". Put this in the app's credits screen.
- Format: DrumGizmo XML plus multichannel WAV. SFZ stereo ports also exist (sfzinstruments.github.io/drums, DRSKit port about 754 MB, CC-BY-4.0).
- Gaps: no brushes or jazz-specific kit (DRSKit is the closest), and no vintage "Dilla" kit. Lofi / boom-bap colour must come from processing (saturation, bitcrush, tape) plus GMD hiphop grooves.

### 1d. Freesound CC0 real acoustic drum loops: OK per file (curate)
- Search: https://freesound.org/search/?q=drum+loop+bpm&f=license:%22Creative+Commons+0%22 finds 7,094 CC0 hits, mostly electronic. "acoustic drum loop" CC0 finds 310.
- Verified real-drummer examples:
  - esares, pack "Acoustic Drums Recording Loop 106 BPM Groove" (https://freesound.org/people/esares/packs/24481/). Sound 431874: "Acoustic Drums Recording performed by Studio Drummer, Pedro Galindo", CC0, 48 kHz / 24-bit stereo. Only a few loops.
  - lennartgreen, pack "Loop Sessions 2026 June" (https://freesound.org/people/lennartgreen/packs/45941/). Sound 860527 "Uptempo Rock Drum Groove 160 BpM": CC0, Gretsch Renown kit, "mixed multitrack with natural sound", 48 kHz / 24-bit. Several rock grooves (80/105/160 BPM) plus one-shots.
- FLAG example: bassimat "Chicago-Style Jazz Drum Loops 120 BPM" is CC0 but "Produced with iPad Jazz Drummer". That is software output, not a human, and the app's own EULA may limit redistribution of its rendered samples. Avoid.
- Freesound license notes (FAQ): CC0 means "you can do pretty much what you want with the sound… You could even sell the sound". CC BY requires crediting the creator. Downloading needs a login. API Terms §3: "Terms for commercial use of the API will be negotiated on a case by case basis with UPF". **Curate by hand or ask UPF before bulk-pulling with the API for a commercial product.**

### 1e. WaivOps / Patchbanks loop datasets: OK on license, but programmed, not human
All are CC BY 4.0 on Zenodo and say they were "sourced from verified composers and providers for copyright clearance".
All are **algorithmically generated from MIDI patterns + one-shot samples**, so they are *not* real drummer performances.
They are useful as genre texture, not as the "studio drummer" goal.
- HH-LFBB (lofi / boom bap, 60–96 BPM, "expressive drum swings"): 3,332 loops, 19.3 h, 24-bit / 44.1 kHz, about 15.1 GB. https://github.com/patchbanks/WaivOps-HH-LFBB , Zenodo 7523435. License: "The HH-LFBB dataset is licensed under Creative Commons Attribution 4.0 International."
- JAZ-DRM (bebop, swing, ballad, modern, free; 130–220 BPM): 1,675 loops, 4.9 h, 2.5 GB. https://zenodo.org/records/15658848 (CC BY 4.0).
- Lo-Fi Drums: 10,000 4-bar loops, 50–90 BPM, 37.5 h, 12.9 GB. https://zenodo.org/records/15493892 (CC BY 4.0).
- WRLD-LP (Latin / world percussion, partly generated by a MIDI transformer): 3,162 loops, 7.3 h, 6.5 GB. https://github.com/patchbanks/WaivOps-WRLD-LP , DOI 10.5281/zenodo.8388266 (CC BY 4.0).
- Others: HH-TRP, EDM-TECH (zenodo 17584890), EDM-HSE, EDM-TR8, RTRO-DRM. All CC BY 4.0 electronic.
- Each WAV has a paired JSON with labels / MIDI key map.

### 1f. EXCLUDED drum sources
- IDMT-SMT-Drums (Fraunhofer, real acoustic kits): CC BY-NC-ND 4.0.
- ENST-Drums: research-only license.
- MDB-Drums (from MedleyDB): CC BY-NC-SA.
- Looperman, Pixabay "real drums loop" (Pixabay Content License, not CC0), MusicRadar SampleRadar, 99Sounds: royalty-free but not CC, so redistribution inside an app is not allowed or unclear.

---

## 2. Human drum performance data (MIDI)

### 2a. Groove MIDI Dataset (GMD): OK, top pick
- URL: https://magenta.withgoogle.com/datasets/groove
- License (quoted): "The dataset is made available by Google LLC under a Creative Commons Attribution 4.0 International (CC BY 4.0) License."
- Size: 13.6 h, 1,150 MIDI files, about 22,000 measures, 10 drummers (more than 80% of the duration by professionals).
- Recorded on a Roland TD-11 e-kit with click. Has velocity and un-quantized human timing (swing and micro-timing preserved).
- Styles (18): afrobeat, afrocuban, blues, country, dance, funk, gospel, highlife, hiphop, jazz, latin, middleeastern, neworleans, pop, punk, reggae, rock, soul. Secondary tags are free text (e.g. `funk/groove1`, `jazz/swing`, `latin/samba`).
- Annotations (info.csv): drummer, session, style, bpm, **beat_type (beat vs fill)**, time signature, duration, split.
- Audio included: yes, in the 4.76 GB package (TD-11 module synthesized audio, aligned within 2 ms). It is e-kit sound, so not studio quality. Use the MIDI and render it yourself.
- Download (no login): MIDI-only (3.11 MB) https://storage.googleapis.com/magentadata/datasets/groove/groove-v1.0.0-midionly.zip ; full https://storage.googleapis.com/magentadata/datasets/groove/groove-v1.0.0.zip
- Attribution: credit Google LLC / Magenta; cite Gillick et al., "Learning to Groove with Inverse Sequence Transformations", ICML 2019.
- Caveats: no explicit brushes, metal or "Dilla / neo-soul" tags. Neo-soul feel is approximated by hiphop / soul / funk grooves at 70–95 BPM with their natural swing. Most files are 4/4. Hi-hat articulations map to TD-11 notes (22 pitches), which you need to map to the DrumGizmo instruments.

### 2b. E-GMD MIDI: OK
Same performances as GMD (MIDI-only zip 103 MB), with per-kit velocity annotations. Adds nothing musically over GMD
except its alignment to audio. See 1a.

---

## 3. Bass guitar phrases

**No qualifying annotated dataset of real bass phrases was found.**
- EXCLUDED: IDMT-SMT-Bass (https://zenodo.org/records/7188892), "Creative Commons Attribution Non Commercial No Derivatives 4.0 International". These are single notes anyway (4,300 WAVs).
- EXCLUDED: IDMT-SMT-Bass-Single-Track (17 bass lines), CC BY-NC-ND 4.0.
- EXCLUDED: FiloBass (48 jazz bass lines with chords / beats), restricted license: non-commercial research only, non-transferable, no passing to third parties.
- EXCLUDED: MedleyDB bass stems, CC BY-NC-SA.
- Usable with caveats: **Freesound CC0**. josefpres has many CC0 "Bass loops NNN … 120 bpm" packs (and "with drums" variants) at 44.1 kHz / 16-bit stereo. Example sound 483146 is "Electric bass guitar loop 1 bpm 110". Its description ("Bass loop from my song") does not confirm a real instrument, and the user also posts "Virtual instrument" packs. **Verify each pack before use.** Key and chords are not annotated; BPM is in the filename.
- Practical recommendation: make bass from a human-feel MIDI phrase library (transcribed / composed riffs per style, each tagged with chord function) rendered through a good multisampled bass. Or commission a bassist for a buy-out phrase library (see §7). Of everything here, bass is where commissioning pays off most.

---

## 4. Guitar phrases

### 4a. GuitarSet: OK, top pick for guitar
- URL: https://guitarset.weebly.com/ ; data https://zenodo.org/records/3371780 (v1.1.0, 2019)
- License (Zenodo field): "Creative Commons Attribution 4.0 International". The GitHub repo (marl/GuitarSet) is MIT, and that covers the code only.
- Size: 360 excerpts of about 30 s each (about 3 h). 6 players x 30 lead sheets x {comp, solo}. Zips: annotation 39 MB, mono-mic 657 MB, mono-pickup-mix 683 MB, hex debleeded 3.6 GB, hex original 3.2 GB (8.2 GB total).
- Styles: Rock, Singer-Songwriter, Bossa Nova, Jazz, Funk. Progressions: 12-bar blues, Autumn Leaves, Pachelbel Canon. Two tempi (slow / fast). **Comping** is recorded first, then a solo over it.
- Instrument: **acoustic guitar only** (hexaphonic pickup plus a Neumann U-87 reference mic). No electric or distorted guitar.
- Annotations (JAMS, 16 per excerpt): 6 pitch_contour, 6 midi_note (per string), beat_position, **tempo**, and 2 chord annotations (**instructed** and **performed**). v1.1 adds **key**. This is enough to slice comping into per-chord or per-bar phrases and re-target them to new progressions.
- Audio quality: studio mic (U-87, mono, 44.1 kHz). Clean, but it is a mono reference mic. Players range from good amateurs to pros.
- Download: direct Zenodo links, e.g. https://zenodo.org/records/3371780/files/audio_mono-mic.zip?download=1 and `.../annotation.zip?download=1`. No login.
- Attribution: cite Xi, Bittner, Pauwels, Ye, Bello, "GuitarSet", ISMIR 2018.
- Known issues (repo README): two annotations have wrong timings, and one MIDI annotation has a duplicate note.

### 4b. Guitar-TECHS: OK, limited musical content
- URL: https://guitar-techs.github.io/ ; data https://zenodo.org/records/14963133
- License (quoted): "All data is licensed under a Creative Commons Attribution 4.0 License (CC BY 4.0)."
- Size: 5 h 12 min, 4.1 GB. Mostly techniques, scales (120 BPM), chords (3 and 4 note) and single notes. Only **12 musical excerpts (about 8 min)** by player 3 (P3_music.zip, 130 MB).
- Instruments: electric guitars (Ibanez PF300 / Orange CR-60, EVH Wolfgang / Yamaha, Sire T7 / Orange CR-12). DI plus mic'd amp plus egocentric / exocentric stereo mics.
- Annotations: per-string MIDI (Fishman Triple Play). Signals may be misaligned by up to 100 ms.
- Use: the **chords** recordings (about 2.2 GB, real electric guitar chords through real amps) can be sliced into strum or stab one-shots and re-sequenced. It is not a comping-phrase library.

### 4c. Freesound CC0 guitar loops: OK per file
- "guitar loop bpm" CC0 search: 1,151 hits, dominated by **josefpres** "Guitar loops NNN" packs.
- Verified: sound 843124 is CC0, "Guitar loop played on a cheap guitar". It is a **real** Strat-type electric through a Focusrite interface with Guitar Rig 3, 44.1 kHz / 16-bit stereo, 63 s, BPM in the filename. The user describes the material as "usable lo-fi simple samples". Quality is home-studio. Key and chords are not annotated (would need chord detection).

### 4d. EXCLUDED / unclear guitar
- IDMT-SMT-Guitar: CC BY-NC-ND.
- DadaGP: research-only (also symbolic).
- EGDB (240 tablature renders, about 1.5 h): license not found, so unclear.
- MedleyDB guitar stems: CC BY-NC-SA.

---

## 5. Keys / Rhodes / piano comping and hand percussion

### Keys
- **No CC BY / CC0 dataset of real recorded Rhodes or piano comping phrases was found.**
- WaivOps **Lo-Fi Chords** (https://zenodo.org/records/17819350): CC BY 4.0 ("The Lo-Fi Chords Dataset is licensed under Creative Commons Attribution 4.0 International (CC BY 4.0)"). 8,000 eight-bar loops, about 54 h, 28.2 GB, 44.1 kHz / 16-bit stereo. Grand, upright, electric piano, Pianet and FM piano; 60–100 BPM. **Rendered from MIDI** with humanization plus tape / vinyl processing, so it is not human-played. Whether the JSON contains chord or key labels is unconfirmed. Useful for lofi / neo-soul colour.
- Freesound CC0: "rhodes loop" gives 79 CC0 hits (e.g. modcam.music "Dusty rhodes neo soul loop 75bpm", Billyguiro "Rhodes LoFi Chords 89bpm - Neo Soul"). josefpres has hundreds of CC0 "Piano loops NNN … 120 bpm". Real versus virtual must be checked per item.
- Multisample render options (one-shots, for human-feel MIDI): **Salamander Grand Piano**, CC BY 3.0 (https://github.com/sfzinstruments/SalamanderGrandPiano). **VCSL** (Versilian Community Sample Library), "This collection is under a Creative Commons 0 license" (https://github.com/sgossner/VCSL).
- EXCLUDED: jRhodes3 (samples CC BY-NC), MAESTRO (CC BY-NC-SA), MAPS (NC-SA).
- FLAG: POP909 (MIT repo license), a piano-accompaniment MIDI arrangement of 909 commercial Chinese pop songs with beat / chord / key annotations. The underlying compositions are copyrighted, so the MIT license cannot clear them. Do not ship it; it may be OK for internal analysis.

### Hand percussion / Latin / Afro
- **Candombe beat / downbeat dataset** (https://zenodo.org/records/6533068): "Creative Commons Attribution 4.0 International". 35 full studio performances (1992 / 1995 / 2014), 26 tambor players, more than 2 h, FLAC stereo 44.1 kHz / 16-bit, 659 MB. Expert beat and downbeat annotations (more than 4,700 downbeats). Real Afro-Uruguayan drum ensemble.
- **BRID, Brazilian Rhythmic Instruments Dataset** (https://zenodo.org/records/14051323): Zenodo license field "Creative Commons Attribution 4.0 International". 367 tracks (274 solo, 93 ensemble), 10 instrument classes (surdo, pandeiro, tamborim, agogô, caixa, …), styles samba, partido alto, samba-enredo, capoeira, marcha. Recorded in a professional studio in Manaus. 944 MB. Annotations zip is 85 kB (the format is not described on the record; mirdata has a loader). Solo-instrument tracks can be sliced into percussion loops.
- Freesound CC0: "conga loop" CC0 gives only 32 hits (e.g. KJose "120bpm_tumbao_on_bongos"; josefpres "Hand drum 002 … 112 bpm"). Sparse.
- WaivOps WRLD-LP (programmed Latin percussion, CC BY): see 1e.
- VCSL (CC0) has idiophone and membranophone one-shots with round robins.
- EXCLUDED: Cabrera-Tarafa Afro-Cuban archive (CC BY-NC-ND).

---

## 6. Large CC loop collections

- **Freesound** (https://freesound.org): license filter `license:"Creative Commons 0"` or `"Attribution"`. Avoid "Attribution NonCommercial" and legacy "Sampling+". Downloading needs a login. The API needs a key and **commercial API use is negotiated with UPF** (API ToS §3); sound licenses still govern the audio. Notable CC0 uploader: **josefpres**, 5,110 sounds, all CC0, 613 packs (piano, guitar, bass, hand drum, "with drums" mixes), BPM in filenames, 44.1 kHz / 16-bit. Requested attribution: none for CC0.
- **FSL10K – Freesound Loop Dataset** (https://zenodo.org/records/3967852): 9,455 Freesound loops (8.8 GB) with expert **tempo, key, genre and instrument** annotations. Annotations are CC BY 4.0. Each loop keeps its own Freesound license, listed in `FSL10K/metadata.json`. **Filter to CC0 / CC BY** (drop BY-NC and Sampling+). Content is mostly electronic, but it is the best pre-annotated index for finding usable loops.
- **WaivOps / Patchbanks** (CC BY 4.0, Zenodo): about 50k+ programmed loops in total across HH-LFBB, JAZ-DRM, Lo-Fi Drums, Lo-Fi Chords, WRLD-LP, HH-TRP and EDM-*. This is the only "sample-pack publisher" found releasing under CC BY at scale.
- EXCLUDED: Looperman, Pixabay (own license), SampleSwap (unclear), MusicRadar, 99Sounds, Splice / Landr / Loopmasters (royalty-free, no redistribution), MUSDB18 / DSD100 / MoisesDB (NC), Cambridge-MT multitracks ("for recording practice", no CC license), and MedleyDB 1 and 2 (CC BY-NC-SA). The Open Multitrack Testbed has mixed per-track licenses, so check each one individually.

---

## 7. How commercial "real-band" engines work (concepts only)

- **Band-in-a-Box RealTracks / RealDrums (PG Music):** studio musicians record phrases for a *style* (e.g. "Bossa nylon comp 120") over chord charts covering many chord types and roots. The engine indexes the audio by chord (root + quality), bar position, section (A/B, intro, ending), fill / no-fill and tempo. To render a song it picks phrases whose chord matches the target, preferring a native recording at that root, otherwise pitch-shifting by a few semitones. It time-stretches to tempo within a limited ratio band (each style has a recommended tempo range) and crossfades at chord boundaries. RealDrums are recorded in "a" and "b" substyles with fills and endings, then stitched per bar.
- **Logic Pro Drummer / Toontrack EZdrummer / Superior Drummer:** real drummers' **MIDI performances** (velocity + micro-timing), organised by drummer persona and style, are played through **multi-mic multisampled acoustic kits**. Parameters such as complexity, loudness, fills, swing and "follow" (kick and snare follow the bass track's rhythm) select and morph performance variations. → La Grilla equivalent: **GMD performances (CC BY) + DrumGizmo kits (CC BY)**, with selection by style / bpm / beat-vs-fill and a mixer for close, OH and room mics.
- **Logic Session Players (bass / keyboard, 2024+):** generate bass and keys parts that follow a Chord Track. The parts come from models and phrase material from real players, with complexity, intensity and voicing controls. Concept: a symbolic phrase library learned from humans, conditioned on chords and section, rendered through high-quality sampled instruments.
- **Suno / Udio:** end-to-end neural audio generation (no phrase library). Not reproducible on-device with CC data; mentioned only for contrast.
- **Recommended hybrid for La Grilla:**
  1. Drums: GMD MIDI → DrumGizmo multi-mic render (pre-render per style / tempo bucket offline, or render on-device from compact multisamples). Index by style, bpm, beat / fill and section energy.
  2. Guitar: slice GuitarSet comping by performed chord + beat into 1–2 bar phrases. Index by style, chord quality and tempo. Re-target with ≤ ±3 semitone pitch shift and ≤ ±15% time-stretch (formant / transient-preserving). Supplement with curated josefpres CC0 electric loops and Guitar-TECHS chord one-shots.
  3. Bass and keys: human-feel MIDI phrase library rendered through CC BY / CC0 multisamples. Add curated CC0 loops where they fit. For true studio quality, commission players under a written buy-out (work-for-hire or CC0 dedication).
  4. Percussion: Candombe / BRID stems sliced to loops, plus CC0 Freesound.
  5. Ship a credits screen listing every CC BY source: Google Magenta GMD / E-GMD, NYU MARL GuitarSet, "Drum samples provided by DrumGizmo.org", Candombe (Rocamora et al.), BRID (Maia et al.), Salamander Grand Piano (Alexander Holm), WaivOps / Patchbanks, and the authors of any CC BY Freesound files.

---

## 8. Open questions / to verify before shipping
- StemGMD and E-GMD: upstream sample provenance (Apple Logic, Roland). Get a legal opinion, or render your own audio from GMD instead.
- BRID: annotation format, and confirm the recording sample rate (not stated on Zenodo).
- WaivOps Lo-Fi Chords: check whether the JSON includes key / chord labels (download one JSON).
- josefpres bass / piano packs: real versus virtual instrument per pack (read the descriptions).
- Freesound bulk use: contact UPF about commercial API terms, or curate manually and keep a per-file license manifest (sound id, author, license URL).
