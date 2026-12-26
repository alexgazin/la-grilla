# Build 73 · Musician feedback on generated songs

Andrey's notes on songs Claude writes (December 2026), and what build 73 does about each. All of it is deterministic
domain code with tests (`Build73DynamicsTests`, `Build73GuitarTests`, `Build73IntroTests`).

## 1. "The drums are a flat grid; the piano plays every note equally loud" → `PhraseDynamics`
`PlaybackFeel` moved notes in time and drifted every hit a few velocity steps. Nothing gave the loudness a shape.
`PhraseDynamics` (applied after the feel, before the articulation, on every audio path: live playback and every export)
adds, scaled by the part's feel (light 0.6, natural 1, loose 1.3; on the grid nothing changes):
- the metre: kick on the downbeat, backbeat snare leaning in, ghost snares at 62 %, hats on the beat louder than the
  off-beat eighths and odd sixteenths; keys, bass and melody follow the beat;
- the phrase: a four-bar arc from the start of each part;
- the breath: a slow per-track wander that crosses bar lines;
- the edge of a part: the last bar swells into a louder next part, falls before a quieter one; a crash on the first
  beat of a part lands hard.
It never changes the number of notes, their time or their length. The build-58 goldens were regenerated on Linux
(`GRILLA_WRITE_GOLDENS58=1`; only the linux hashes are stored, other platforms check the loudness envelope).

## 2. "Guitar with distortion is hard to recognise" → `DistortedGuitar`
GuitarSet's clean comping (and a strum of full chords) played through an overdrive turned to mud. A distorted guitar now
plays power chords (root, fifth, octave, low on the neck) with palm-muted chugs between open hits, a driving riff in a
chorus, a lift before it and ringing chords in an intro or a calm part, on a "Rhythm guitar" track while the chord track
rests (the same shape as `GuitarPhrases`). `GuitarPhrases` leaves the overdrive to it. `StyleBand` also reads artists and
styles Andrey named (Kasabian, Limp Bizkit, Linkin Park, Static-X, Korn, Slipknot, alternative rock, industrial…) as a
distorted-guitar band.

## 3. "The prompt says start with a handpan, the piano plays" → `IntroLead`
A song has one sound per track for the whole song, so an instrument asked for only at the start had no place. A request
that opens with an instrument («начни с хэндпана», "start with a handpan, then a rock band", "handpan intro") now gives
that instrument the intro: an arpeggio over the intro's chords on an "Intro" track, the band resting in it. The words are
read by the app, so it does not depend on what Claude picks; the instrument is taken out of the band's words so it does
not also take the chord track for the whole song.

Also: generated songs now count the packs that are **installed** (`PackManager.installedPackIDs`), not only those the
audio engine is already streaming, so a song written before the first playback no longer gets a recorded stand-in for a
pack-only instrument. (The hang and the overdriven guitar ship in the app, so this did not cause Andrey's notes; it
helps the pack-only ones such as the steel pan or the Salamander grand.)

## 74 · Recorded power chords (the "not done" of 73)
A distorted guitar played by the overdrive guitar's samples through three-note chords is still a synthetic riff. Build 74
adds real power-chord recordings: Carbonthief's *Seven String Guitar* (Renoise forum; `LICENSE.txt`: "CC0, Public
Domain"), an Ibanez 7-string played as sustained and palm-muted power chords, one recording per semitone from B0 to G2.
- Pipeline (`scripts/instruments/`): `sources.json` gets the archive (sha256-pinned; a new `licenceUrl` key downloads the
  author's separate licence file into the collection so the marker check sees it); `audio.decode` and `regions` gain a
  per-spec ffmpeg `filter`; the recordings are clean, so a noise gate, a high-gain amp (tanh clipping) and a cabinet voicing
  are baked in when the pack is built. Two pack-only instruments, `electric-power-open` and `electric-power-palm` (one note
  plays the whole chord), in a new pack `P25 power-guitar-full` (2.8 MB, `minAppBuild` 74). Claude does not pick them
  (`claudeVisible: false`): `DistortedGuitar` does.
- `DistortedGuitar.perform(sampled:)`: with the pack installed the riff is one root note per hit, open hits on "Rhythm
  guitar" (`electric-power-open`) and muted chugs on "Rhythm guitar · palm" (`electric-power-palm`); without it, as in 73.
- Server: the pack and a `packs.json` that is the live catalog plus the new pack were uploaded with
  `upload_packs.py --keep-remote` (the 28 other entries are untouched; the local `/home/user/sound-packs/packs.json` is
  older than the server's and must not be uploaded).
- Credit: Carbonthief is thanked by name on Settings › About › Sound sources.
- Per-part chord instruments in the plan: see the next section when it lands.

## Not done
- Per-part instruments in the plan itself (the schema still has one instrument per track) unless the 74 section says
  otherwise; `IntroLead` covers the case musicians ask for, an instrument for the opening part.

## Build 74 · Tuning of the real instruments

An independent harmonic-comb pitch estimator (separate from the pipeline's YIN) was run over all 1637 melodic zones of the shipped core banks.
Where it and YIN agree, the per-file offset is written into the recipe as a `fileTune` table (cents by file name) and baked into the zone `tuneCents`.

Measured on 19 retuned banks (zones where both estimators agree; residual = measured offset + `tuneCents`):

- median residual under 1 cent for 17 of 19 banks (banjo 40 → 0, accordion 7 → 0, xylophone 3.2 → 0.2, honky-tonk 6.2 → 0.6, strings-spiccato 5 → 0.7);
- zones off by more than 10 cents: 98 → 75 of 648 (the rest are zones the two estimators disagree on; they are left alone, not guessed).

Full packs re-tabled and uploaded as new versions (audio untouched): pianos v3, keys v3, electric-guitars v5, basses v6, strings v3, brass v2, woodwinds v3, mallets v2, world v4.
Not re-tabled: nylon-guitar-v2 and rhodes (several regions share a source file, so `retable` cannot map them; their cores are tuned, their full packs keep library tuning), grand-steinway (no zone needed a correction).

What this does not claim: these are measurements, not a listening test. Zones with very weak or inharmonic partials (tubular bells, didgeridoo, timpani, electric-muted) are not reliably measurable.

### Build 74 · tails closed

- The plan's key is read in any spelling (D♭, G#, "Gb"); an unreadable one keeps the song's key.
- The bass takes the chord's own fifth measured from the chord root (G/B walks G, not F♯); a sus chord's walking "third" is its 4th or 2nd. Build 57/58 goldens regenerated for it.
- Key label, MIDI key signature and chord spelling agree in all 24 keys (D♭ major: five flats; G♯ minor: five sharps).
- `retable` handles source files shared by several layers when their tuning agrees; nylon-guitar-v2 (29 files retuned) is published as acoustic-guitars-full v2. Rhodes needed no zone change.
- The shipped note loops (`Resources/Loops/loops.json`) were regenerated: they had drifted from the generator on main, so `LoopLibraryTests.theGeneratorWritesTheSameBytes` failed on macOS CI. 218 loops changed, 235 ids moved (dedupe numbering); LoopForge `verify` and `render` pass.
- Hard-rock and metal references (Scorpions, AC/DC, Metallica, Nirvana, Guns N' Roses, Deep Purple, Rammstein…) now read as the distorted-guitar band.

## Build 74 · two more reports from the musician

**«Подложка под хэндпан без мелодии»: a solo still came, and live drums instead of a chillhop beat**
- Cause: the refusal was read in only two places and its vocabulary was narrow; Claude was never told; its hook, lines, bass hook and melody instrument were applied anyway; a bed needed a melody to exist; chillhop/lo-fi always got a recorded live drummer.
- Now: the detector reads «лид-мелодии», «без соло», «без баса и мелодии», «мелодии не нужно», «только аккорды», "chords only", "no solos"; `BackingBrief.accompanimentOnly` (switch in the composer: «Только аккорды, бит и тихий фон») holds back hook, lines and the melody instrument; Claude is told in the request; a soft bed plays under the chords; a chillhop / lo-fi / drum machine request keeps the library's programmed beat (live drums, a drummer, neo-soul and boom bap keep the live feel).
- Not done: the whole-song ("Песня целиком") path always writes a guide melody by design; it has no chords-only mode yet.

**«Снова гитара в третий раз, однотипные паттерны»**
- Causes found: the first tap never rotated (variation 0, memory not passed), the composer never recorded what it made, band tables offered 1–3 chord sounds (guitar first in about 29% of bands), `DistortedGuitar` ignored its seed (4 riffs), `IntroLead` had one arpeggio, textures and bass figures were fixed, Claude's prompt examples were guitar-heavy.
- Now: `Variety` (seeded weighted pick that avoids what the last songs used), fingerprints with bass, kit, texture, intro, guitar player and drummer (12 songs kept, 8 read), memory recorded when a song is applied (in memory only when learning is off), random start variation, band lineup / kit / guitar player / drummer step aside from recent choices, wider and split style bands (hard rock, metal, nu-metal, grunge, alt rock, ska-punk, metal ballad; new styles), 8–9 guitar riff figures per kind with fills, 14 intro orders × 3 rates × 3 articulations, seeded rhythm and bass figure variants, a request naming no style falls to a broad band by seed, prompt examples spread over families.
- Measured by tests, not by ear: ten songs in a row for pop, folk, rock, lo-fi, funk and bossa never open on one chord sound more than seven times and keep turning the bass and the groove.

## 76 · Handpan tab: a translator of tabs for a pan player's own instrument

Why: a competitor (Handpan Studio, Handpan Dojo) shows a handpan app with notation, band and transposition. We do not
copy that ecosystem. We stay narrow: a player enters their own pan and gets numbers and short ideas at once.

What exists in the code (checked before building): a round playable map (`HandpanMapView`), a tuning catalog and a
song scale with a pan layout (`HandpanScales`), the chord strip of the scale, Chord tones. What did not exist: field
numbers, a chord written as field numbers, NEXT, tabs in the grid, patterns/links for a pan, an editor for a custom pan.

Built (domain in `HandpanTab.swift`, tests in `Build76HandpanTabTests`):
- Field numbers: the ding is "D", the tone fields 1…N from the lowest note, the underside "B1"…. The round map shows the
  number large and the note small; a switch "Numbers" turns it off (`handpan.numbers`).
- A chord line under the map: "Now Dm D 1 4 6 8" and "Next" with the following chords (`HandpanTab.line`, `now`).
- Grid chord tiles read the chord as field numbers on a handpan song (in place of the note bars).
- Ideas sheet: four short patterns over the chord under the playhead (nine shapes, seeded, the shapes just shown are
  avoided on "More ideas"), a bridge into the next chord (ends on a chord field), and three four-chord loops built from
  the chords the pan's scale really holds, never the usual I–V–vi–IV family. Audition, "Add to bar", "Use here".
- "My own pan": ding, 4–17 tone fields in any order, up to 8 underside notes, a name; remembered (last eight). The song
  takes the pan as the scale `custom` (key = the ding); Claude and the song digest are told the exact notes.
  A pan needs 5–8 different notes (the song's scale limit) and the ding as its lowest note: chromatic or very wide
  pans are refused with a reason.
- `PitchSet` got two optional fields (`name`, `under`): older files and catalog scales encode nothing new.

Not built (backlog on purpose): moving another player's piece into the player's pan, video/recording-synced
notation, a community library. Not verified here: how the new screens look and play on a device (only the domain is
tested; the app files are syntax-checked), and the audible feel of the patterns.

## 77 · Four more notes from the musician

1. **No scrubber.** Added `TransportScrubber` (a slider with m:ss at both ends) above the transport; dragging seeks to any
   second, also while stopped (`Session.seek`). Stop keeps the place in the code; if it still jumps to the start on a device
   the cause is elsewhere and needs a repro.
2. **Quiet output.** Measured: a generated song's mix renders at about −32 LUFS (every part −30…−34 alone), and the master
   gain stops at +18 dB, so the "streaming" master ended at −14.5…−16 LUFS, under other apps. Now the faders come up first
   (`AutoMaster.lift`, to −20 LUFS pre-master, none past +6 dB), the master aims at −11 LUFS with medium glue and may squeeze
   the peaks up to 9 dB (was 6): measured −12…−13.3 LUFS, true peak ≤ −1.4 dBTP. About 3 LU louder than before, not as loud
   as a club master; the Master screen can still change it. Not measured: how it sounds on a phone speaker.
3. **Generator.** Found and fixed: "no GM drums" (or MIDI, synth, toy, electronic drums, «без игрушечных барабанов») was read
   as "no drums", so the beat vanished and a "no synth keys, no GM drums" brief produced a song with no drums at all. It now
   keeps the beat, on a live drummer and a real kit (not the sampled lo-fi kit). A drumless opening is cut to at most 20 s
   (first part only) when the song has a beat later. NOT fixed, needs listening: the "console"/MIDI feel of the drums in
   acoustic/handpan styles (their library beat has no live drummer phrases), the toy keys, and the handpan being mixed with
   keys. A missing sound pack plays a stand-in, which can sound exactly like that; check the packs are downloaded.
4. **Chip "Acoustic & handpan".** It was never on by default, but selected looked like a colour only. Now a check mark, an
   outline, a "Chosen styles: …" line and a Clear button.

### 78 · Second round (same musician)

- Volume in the player: a speaker button beside the scrubber opens a slider for the master fader (−24…+6 dB, −3 default, Reset).
  The song's default master was −3 dB, which also costs headroom.
- Refused styles and sounds now hold: words a negation reaches ("NO R&B", "NO electronic beats", "NO harp", «без рока») no
  longer name the genre or the band (`positiveGenreWords`, used by every text-side genre/band/texture reading); "no distorted /
  rattling / rock bass" keeps a clean bass (upright, finger, flatwound) instead of removing it or playing the rock bass.
- A "Hermanos Gutiérrez / desert western / Morricone" band: clean electric guitar and lap steel, hand-percussion pulse.
- Aliases: tombak, zarb, darbuka, daf, bendir, riq, frame drum, bodhran → hand percussion; fretless bass → flatwound bass.
- NOT done: a kanun, oud, tombak or fretless-bass pack (the library has none; each needs a licensed source and a pack upload);
  "playback/recording stops when leaving the app" (the code keeps playback running in the background and saves a take on
  leaving, so this needs the steps to reproduce); the "Pure groove" run with no beat and keys on the weak beat (no prompt to
  reproduce it with).

## 81 · Sounds: distortion, acoustic drums, tabla and tanpura, guitar body

Sources (all CC BY 4.0 on Zenodo; `scripts/instruments/derive.py` fetches only the files needed out of the big archives and makes the
samples; credits in Settings › Sound sources): EG-IPT 15205644, AG-PT-set 10159492, Tabla strokes 4327350, Indian Tanpura 20627166.

- **Distortion.** The old one was a single tanh with +28 dB and three equaliser bands for a cabinet. `amp.py` has an expander, a pedal-like
  mid push, two or three valve stages 8x oversampled, a tone stack and a power stage. The cabinet is measured: EG-IPT has the same notes
  as a direct signal and through a Mesa 4x12 with Celestion V30 (SM57 + ribbon); above 4.5 kHz the curve is extended at 24 dB/oct.
  Two voices: crunch (rock) and highgain (metal). `electric-overdrive` keeps its id and plays a Gibson SG, every fret, through it. The
  power chords (`electric-power-*`, `electric-crunch-*`) are now in the app, not only in a pack.
- **Riffs.** `DistortedGuitar.Voice`: classic rock crunch; metal, punk, grunge high gain; Korn, Limp Bizkit, Falling in Reverse, metalcore
  low: seven-string roots from B0, syncopated figures, a breakdown in the bridge.
- **Drums in acoustic and handpan songs.** They had human timing (`LiveGroove`) but the library's programmed pattern. They now play a
  drummer's recorded phrases, the calmer 60 %.
- **Tabla** (`kit-tabla`, 13 strokes x 6 takes): cycles keherwa, tintal and a slow fusion groove, chosen whenever the words ask for a tabla,
  a raga, a sitar. The bayan glide is made from a real open stroke by changing its speed: the data set has no recorded glides.
- **Tanpura**: one recording per key, a quiet bed under Indian songs.
- **Acoustic guitar percussion** (`kit-guitar-body`): bass hit, side, thumb, string slap, 3 dynamics x 6 takes, for "percussive fingerstyle".

Packs: P25 v2, P27 crunch-guitar-full, P28 indian-full, P29 guitar-body-full (minAppBuild 81; P25 stays 74).

Still missing: a sitar (the strumstick stands in; no openly licensed recordings found), a kanun, an oud, a fretless bass. Nothing here was
judged by ear: tuning, loudness, spectrum and playing were measured.

## 82 · Instrument search

- **The suggestions covered the results.** In the instrument browser, "Strings / Brushes / With vibrato / For lo-fi" stayed over the
  whole page while a query was typed. They now show for the empty field only. Found in the hierarchy of build 79's failed UI tests
  (`testHearAs`, `testErrors`: the found row exists, but is not hittable).
- **Russian names in an English interface.** Every instrument's Russian name is now one of its search tags ("скрипка" found only the
  pizzicato violin).
- "Teach me your sounds": the Done button has its own identifier again.
- UI tests: the assistant's preview state and the clips mode get more time; build 79's runner answered one poll in 2-5 seconds. That
  slowness is the whole cause is an assumption until they pass.
- `testAssistantHintsAndDiscardLeaveTheSongAlone` swipes five times on "New project" and the form stays at its top: see 83.
- **Tabla beats stay on the tabla.** A tabla cycle picked by hand in the beat machine got the congas (its pads are the tabla's strokes);
  it now brings `kit-tabla`. No style picks one for another kit, and the note loops leave them out, so `loops.json` keeps its bytes.
  Build 81 had broken `theGeneratorWritesTheSameBytes` in CI; it was skipped here (own `--scratch-path`) and now runs here too.
- iPad: ⌃⌘S and ⌘1 from the Mixer did nothing in run 51237737767 on both iPads; ⌘I failed once (13-inch) and passed on the 11-inch. Explained in 84.

## 83 · A swipe that starts on a card scrolls

- Run 51243571613 confirmed the 82 search, Russian names and calibration fixes on the iPhone simulator. Its recording shows "New project"
  not moving through five swipes. Likely cause: `holdToPreview` (14 places: templates, genre cards, sounds, loops, projects) held the
  touch with a zero-distance drag. It is now UIKit's long press, which gives up when the finger moves. New test:
  `testASwipeStartingOnAHoldCardScrolls`. Run 51277084105 confirmed the scroll on the iPhone simulator
  (`testAssistantHintsAndDiscardLeaveTheSongAlone` passes). Not yet confirmed on a device.
- The same run, not the app: the pinch test got a 2.37x pinch from XCTest where it asked for 1.1 (the anchor held, 2.6196 to 2.6202 bars);
  the first-use microphone test lost 28 s listing SpringBoard alerts and passed its 33 s limit. Both tests are unchanged.
- **The release build waited an hour for one table.** 69 of the 77 minutes of build 82's archive went to the optimizer, on one thread, in
  the domain module. A pass-by-pass timing of the same module on Linux showed one array pass busy for over two minutes with
  `StyleBand.styles` alone; its time grows with the cube of the number of appends (5 styles 0.8 s, 15 styles 5.6 s, 41 over 125 s). The
  table is now built by a function the optimizer skips (1.6 s). The generated instrument catalog, second with 73 s, is built the same way.
- **Two thirds of the iPhone UI tests never started in CI.** The job ran the classes in alphabetical order on one machine and was cut off
  after 95 minutes at `Build59VoiceUITests`: 109 to 113 of 402 tests ran in builds 79, 82 and 83. The suite now runs in six parts side by
  side, and the job `ios` joins their receipts and names every test that failed or never started (`scripts/ci/merge_native_parts.py`).

## 84 · One press, one command

The system log inside the iPad results shows where each of the 15 ⌘ keys of builds 82 and 83 went (13-inch).

- **⌘1 and ⌃⌘S were lost before the app, by the test keyboard.** XCTest plugs its keyboard in for one key and pulls it out again. An app
  launched without a keyboard registers its shortcuts with iPadOS about half a second after the first key: 4 of 4 ⌘ keys before that were lost
  (⌃⌘S went to the home screen), 11 of 11 after it arrived. Only the first launch of a run still has a keyboard, which is why the
  screenshot test passed. The iPad tests now wake the keyboard first (`wakeShortcuts`) and press each key under test once.
- **⌘I ran twice, and that is ours.** The key arrived, the inspector opened, and 0.17 s later it was closed again (recording of build 82).
  iPadOS repeats the command of a held key by default (WWDC25, session 243), and a key let go while the screen is still opening counts as
  held. The same goes for a person who holds Space, F or a number key a moment too long, and for a page-turner pedal under a foot: "Play or
  stop" would play, stop, play. Now only undo, redo, bar back and forward and zoom repeat; everything else runs once per press
  (`TabletShortcut.Action.repeatsWhileHeld`, `buttonRepeatBehavior`), in the menu bar, the iPhone's hidden keys and backing mode.
- New iPad test `testOnePressRunsACommandOnce`: the app is held busy for 1.5 s after each command, and the commands carried out are counted.
  On the server (iPad Pro 13-inch) every press ran once; with iPadOS allowed to repeat, it did repeat a command, and the app let only the first
  one through.
- **Tests of the room nearby never worked.** Twelve tests tapped "studio.projects", an identifier the app never had. They now tap "Projects".
- **The pinch test asked for the wrong thing.** XCTest starts its two fingers 6.4 pt apart, and iOS 26 counts the pinch from there: "1.1" arrives
  as 2.4, bar 4 grows past the right edge, and the test read that as a failure in 79, 82 and 83. The Grid was right each time: the same musical
  point stayed under the fingers (2.6196 bars before, 2.6202 after). The test now needs the left edges of bars 3 and 4 on screen, which is
  all it measures; the 0.04-bar limit for the anchor stays.

## 84 · The bundled recordings open

- **None of the 92 recordings in the app ever opened, from build 56 to 83.** The app had its own reader of their tables with two field names
  the pipeline never wrote (`top`, `start` instead of `velocityTop`, `offset`), and it compared the stream's name with its path. Without a
  downloaded pack every one of those instruments played its stand-in: a simple synthetic voice, the synthetic kit, or for 21 of them the old
  recorded nylon guitar (17) or piano (4). The two recordings of build 58 (studio piano, steel-string guitar) did open. "After downloading the
  libraries it became livelier" (Andrey, 21 December) is this.
- **The song that opens at launch played stand-ins even with every pack downloaded**, until something made its instruments load again: «Listen»,
  an export, the instrument picked once more. The same went for a song that was open while a pack was downloading (last point below).
- The server's own report said so in every run (92 errors), but the test looked only at the two that open. It now asks for all 92 without an
  error, and that their notes start where the tables say after Apple's decoder.
- The reader is now in the domain module (`CoreBankTable`), and `CoreBankTableTests` opens every real table and builds its bank in the sound
  engine, whole and in both memory-saving forms.
- **An instrument that did not open was given up for the session.** At launch the song opens before the installed packs are known, so an
  instrument that exists only in a pack failed once and stayed on its stand-in, also after its pack was downloaded with the song open. Now a
  change of the installed packs gives every such instrument another try (`InstrumentLibrary.packsChanged`, `Session.refreshInstrumentTiers`).

## 84 · Listen sounds like the finished song

- **«Listen» was about 20 dB quieter than the song it became.** Mix and master were worked out only after Apply. The parts, the master and the
  limiter are now measured on a short render before the first «Listen» (a few seconds, the button says so) and go into the song with Apply, in
  the same step of Undo (`AutoLevels`, `SongLevels`). A sketch of the track builder gets the same.
- **Bass and heavy guitars were under their place** (some 10 dB and 3 to 8 dB): the balance could move a part by 12 dB at most. It is 15 dB now, the
  drums make room when a part still does not reach its place, and the two tracks of a heavy guitar (open and palm-muted) share one fader.
  Measured on whole renders: rock −13.6 LUFS, metal −12.6, lo-fi −13.2, true peak −1.4 dB; bass 4 dB under the drums, open power chords 1 dB.
- Faders and a master somebody set are not touched; a backing around them is levelled to them. An instrument that arrives from its pack later
  is measured again only while the mix is still the one that was applied: not after a fader moved, a part was muted or locked, or while one
  is soloed.
- An Apply that still waits for the levels cannot be lost by closing the composer or by «A · Before».

## 84 · The songs the app begins with

- The example of a first launch, the starters («The first loop») and a track in a minute played synthesized instruments and were some 18 dB
  quieter than a song of the assistant's. They now play recordings that are inside the app and come with their levels: about −15 to −16 LUFS
  instead of −31 to −40 (`KnownLevels`, measured with the real banks; a track in a minute is measured while the sheet shows its progress).
- «Another one» writes the next track first and takes the last one away when it is ready.

## 84 · Small repairs in the interface

- On an iPhone the row of tools lay over the bass lane: its name, M and S could not be reached without scrolling. The lanes now end above it
  (`GridMetrics.laneScale`).
- The line «Claude connected» in Settings began with its seal, named "Verified". Hiding the picture inside the label did not help (the interface
  test still found it first), so the line is one element now that says its sentence.
- Eight pop-up lists on six screens (the mixer's two, the drum kits, a pad's sample, "Sing an idea", "Voice to MIDI", the co-author's notes)
  showed only what was chosen, without saying what the choice is about. They have their names now.

## 84 · A second song in the same project

The app took its own melody for the musician's own music, so the next song asked for in words kept the first one's parts, chords, length, band
and master ("repeats the same tricks and timbres"). The project now remembers what the app wrote and which sounds it chose (`AppMusic`,
fingerprints only), and a new song starts from an empty form. A changed note, lyrics, a recording, a sound picked by hand or a locked track are
the musician's and stay. Checked in ten styles: the second song equals the same song made in a new project.

The composer opened from Tools, without words, still locked the written chords and kept the key and the tempo, whoever had written them. The song now
remembers the chords and the beats the app wrote as well (`AppMusic.wroteWhole`): over a song nobody has changed the next one starts from an empty
form. One changed chord or hit, and the chords are kept again; a tempo or a key set by hand is kept too.

## 84 · What is the musician's in a song the app wrote

The app remembers, as a short list of fingerprints in the project, what it wrote itself. Everything else is the musician's and stays when the composer writes again.

- **Locked tracks** keep their parts, notes and sound. If they play pitches, the song also keeps its chords and key. Locked chords keep their exact voicing when the bass leaves the song or comes to it.
- **Key and tempo** are two separate decisions. A key or a tempo that was typed or picked stays; the words can still name another one.
- **Handpan and scales.** A song with a handpan stays on the notes of the pan. A plain scale gives way to another key named in the words, and to written chords it does not hold. Naming the key the song is already in changes nothing.
- **Changes by hand** to notes, chords, parts, markers, movements or an open note on a part make the song the musician's, and the composer opens with "keep the parts".
- **An empty form laid out by hand** is filled as it is. Picking only a key in the parts table does not count as laying out parts.
- **Sounds.** What the words name comes first, then a sound somebody picked, then the band of the style. A kit that came with a beat, a loop or a Beat Machine preset was not picked, so the next style may change it.
- **Songs of older builds** have no such list, so nobody can tell who picked their sounds. They take the band of the next style, as before 84.
- **Add parts after mine** leaves the parts that are there alone: key, tempo, sounds (also built-in ones), faders, mutes and notes. An instrument asked for gets its own track in the new parts. A song has one drum kit, so new parts play on it too, and a note says so.
- **"Solo tabla" over locked drums** writes the song around them and says that the drums stay, instead of ending in an error.

An independent check found ten weak points in the first version of this. All ten were real and are repaired, each with a test. 1054 tests in the suites that touch the change pass. The interface tests and a build for the phone were not run in this step.

Known limits: techno asked for directly over an old rock song keeps its kit; "92 удара в минуту" in the track builder was read as 80 BPM (since put right, see the last section); adding parts beyond about 60 bars is refused as too long.

## 84 · Leaving the app, the lock screen, other apps

- The screen no longer locks by itself while a draft plays, a take records or the microphone is on.
- A long «Listen» (eight bars or more), a recording over the song and a sounding Tape go on behind another app or a locked screen; the lock
  screen names what plays and stops it, moves by parts and has a slider. With nobody at the screen a looping draft plays to its end once, and
  its last sound rings out.
- **A call during a take no longer deletes it.** The recording was closed and then thrown away, because iOS refuses the sound output during a
  call and that counted as a failed take. Pause on the lock screen ends a take, keeps it and stops the song; the slider and the next part do
  not move the song under it. A take stopped in its count-in gives the microphone and the song's bars back at once.
- A jump (a slider, a part, the lock screen) counts from the moment it is asked for. The sound engine takes it a few milliseconds later, and
  a look at the clock in between read the old place: about one jump in twelve ended the draft instead of moving it.
- The Tape has its own card on the lock screen, with Play and Stop for every tape; the song's card used to start the song over it. A silent
  tape rests, also with the microphone allowed.
- Claude's answer gets the background time iOS allows, and a request that was cut off is asked again when the app is back.
- Another app's music (a reference to compare with) goes on when La Grilla is opened, until something of ours plays. Control Center no longer
  ends a sound's preview. A song started by a shared room takes the output like Play does.
- None of this can be tested in the simulator beyond "it starts and stops": it needs a phone.

## 84 · The player and long descriptions

- The slider to any second and the volume are also there in landscape on the Grid and in the iPad console. Past the end of a part's loop the
  song plays on from there. Reset of the volume is 0 dB, as in the Mixer.
- Stop under «Listen» is silence and keeps the place for the next «Listen».
- One limit of 2,000 characters for every description (it was 200 for a style, 300, 400 or 1,500 elsewhere), shared by the text field, the
  prompt and the offline composer (`MusicianWords`). The count appears after 200 characters; a pasted text that is longer says that its end did
  not fit instead of losing it silently.
- An export names an instrument whose recording did not open: the file holds a simple sound in its place.
- Interface tests: `Build84PlayerUITests` (slider, volume, both ways up; a draft's slider, parts, Stop, and Apply with its levels in one step).

## 84 · The controls that did not answer

Most of these came out when parts of the interface suite ran for the first time (it had been cut off by its time limit in every earlier build).

- **Loop and Undo in the transport did nothing on a tap** (only touch and hold worked). They were menus with a primary action, and iOS 26 does
  not run that action on a tap. They are buttons with a context menu now (`TransportControls.swift`, the folders of the loop browser too).
- **Sliders lost the place the finger chose** after a quick drag, or stopped following the song. iOS 26 reports the end of a touch out of
  order, so the slider's own "editing changed" cannot be trusted. `SliderHold` (domain, with tests) keeps the value of the finger until the
  thing it moves has taken it; `SteadySlider` is the slider built on it. An audit rule refuses new `onEditingChanged` code.
- **Record in Perform never started in a song under 160 BPM**, and no performance started from the ninth part on. The app asks for room for
  256 bars at the song's tempo; the engine still refused everything over 384 seconds (64 bars at 40 BPM) and every part after the eighth, and
  said nothing. Its ceiling is the longest song the app allows now (256 bars at 40 BPM, 16 parts), and a refusal shows on the screen.
- **Mix controls of recorded tracks and stems were refused as "invalid musical data"**: volume, pan, mute, solo, sends, effects, the vocoder,
  a synth knob learned from MIDI, the assistant's mastering words. The quick check of a mix edit compared whole tracks and did not know those
  fields. It checks each of them now, and a change of the document's version leads to one full validation.
- **Pictures reached further than they showed.** A picture that fills its card is larger than the card; clipping hides the rest from the eye,
  not from the finger, so controls beside it did not answer. Pictures no longer take touches (`ArtPlate.picture`, audit rule).
- **In the vocal studio a tap did not choose a sung note** (the drag that starts at once swallowed it).
- **A screen with an open menu was drawn anew thirty times a second** while the engine ran, menu included; opening «…» of the Grid hung the app
  twice in the simulator. The playhead, the meters and the count now live in small views of their own (`LiveReadings.swift`), and an audit rule
  keeps them out of every view that holds a menu, a picker or a text field.
- The level meters of the stem mix stood still while the song played.
- Messages at the foot of the screen («Undo» beside them) stay as long as their text needs, are read aloud, and no longer cover the button.
- VoiceOver reads the pan of a mixer row as "left 30", not as "C". The piano roll of a song without a melody fills its sheet.

## 84 · What plays, and how loud, at the moment of a change

- A new master came at once and the new notes at the next bar: up to a bar of the old song in the new song's loudness (up to 18 dB) at
  «Before/After», Undo and Redo. The engine now takes the master together with the song it belongs to (`lg_master2_at`, tests compare the output
  sample by sample).
- A «Listen» no longer ends because an instrument of the open song has finished loading.

## 84 · The key of written chords

A request that wrote its chords and named no key ("chords C, Bb, G, Ab") got a key picked by its letters: G major in English, E flat in Russian.
The header showed it, a flute intro played in it and every later line was written in it. The chords decide now (`ChordKeyFinder`): which key holds
their notes, where the progression begins, which chord leads home.
A mode in the words ("in minor", «в миноре») counts even when no note is named with it: "sad, in minor, chords C Em Am F" is A minor. "Major
seventh chords" and "minor thirds" say nothing about the key.

## 84 · Where the words go, and the key

- **A request is read as a sentence.** The Assistant looks at the verb, at what it asks for, and at the words around it. A whole piece of music is a new song. A line, a part or a quality of a song is a change of the open one.
- **A verb nobody taught the reader is an edit.** «Оживи песню», «прокачай трек», «доделай песню» and "jazz up song" change the open song.
- **A remark is about what plays.** "Great track, less bass" and «Скучный трек. Добавь струнные» are edits. Praise alone asks for nothing. "A sad song, piano and strings" is still a new song.
- **A new piece may tell its form.** "A house track that builds to a big drop", «песня из двух куплетов и припева» and «трек с хэндпаном в начале» are new songs. "Make the track fade out at the end" is an edit.
- **"Another song", "one more song please" and "how about a waltz" ask for a new song.** "Another track with percussion" is one more line.
- **Over an empty song** an edit stays an edit. "It's a birthday song for my mum" and «на улице дождь и мне грустно» describe a song.
- **Without Claude there is always a way on.** The track builder takes only the songs it knows. With nothing but a key understood, or with a style it has no groove for (reggae, blues, rock, techno), the composer on this iPhone takes the song. Before, "a reggae song in G" became a house sketch at 120 BPM.
- **Commands mode.** When parts cannot be played (a part of 80 bars), the reason and "Fill in the parts as a table" are shown again, with "Compose on this iPhone" beside them.
- **A key named in the words is kept.** A handpan may be named by its tuning ("D Kurd", "F# low pygmy") or by its number of notes ("D minor 9"). «d-moll», a lone "Dm" and "in D minor chords" are read too.
- **A note alone leaves the mode open.** The words, the written chords, the handpan and the style decide it, and major comes last. "Dark techno in F" is F minor, "a waltz in G" is G major.
- **What is no key.** "In a minor key" names no A. "Louder in B" after "part B" is the part. "A major drop" is a big one, and "the bridge is in minor" speaks of the bridge.
- **The key of written chords.** A blues or funk vamp on sevenths is at home on its first chord. G7 Am7 Cmaj7 is in C.
- **A finished plan is levelled and mastered by its own words**, not by what was typed later.

**How it was measured.** An independent check brought 1,830 requests with the right answer: 489 went to the wrong place before this repair and 67 after it. These requests were also used while repairing. Of 221 requests written before the repair 59 were wrong, 14 at the first run of the new reader. Of 76 written after it, 1 was wrong. Of the check's 124 requests with a key, the composer played 19 in a wrong key before and 1 after.

**Still open.** "Make a cover of …", "make a 32 bar loop of deep house" and «песня без барабанов до припева» are taken for edits. «Новый трек для баса» opens the composer. «От мажора до минора» is read as C minor, and "a winter in A" as a key. The new interface tests have been type-checked and have not run on a simulator yet.

## 84 · The composer beside the screen

- The offline composer works beside the screen, with a line that says so and Stop. A long description used to hold the screen still for seconds.

## 84 · What the independent review found in this build's own changes

Four readers went through the second half of the build (the engine, the screens with menus, the controls, the tests) before it was sent out.
Nothing in this list ever reached a tester.

- Solo on a recorded voice or a stem left the drums, the bass and the chords playing in the app, while the exported file had the recording alone:
  the live mix asked only the note tracks for a solo. (Before this build the button itself was refused.) One rule decides now for the mixer,
  the Grid, VoiceOver, the live mix and the export (`AudioTrackEditing.audibleTracks`). A take recorded in Perform with such a solo exported
  as silence, because a take's file holds the instruments and not the recordings; it holds the band now (`PerformanceTake.source`).
- Key: "in minor" beside written chords was ignored (above). Beside two chords ("in minor; chords Am D") it could name a home chord nobody plays.
- Jam: "Undo pass" was grey while there was something to take back, and stayed active after it had been used. The words about headphones and the
  microphone's stereo switch did not follow a changed route. The Tape's level meter, the MIDI counters and the seconds in "Voice to MIDI" redrew
  their whole screen thirty times a second, which is what makes an open menu hang.
- Tape: Pause on the lock screen left the song under the tape playing and started the stopped tapes. Pause is silence now; Play brings back what was
  heard, and not a song that was paused earlier when only the tapes have been used since.
- "What changed … One Undo brings it back" went away after two seconds instead of four when a short toast came just before it.
- A slider touched again within half a second counted every stop of the finger: several Undo steps for one drag, or a jump of the song under it.
- «Listen»: a plan put away while a finger held its position slider started to play again.
- First run: a starter that was stopped by hand while its recordings were decoded began to play again by itself.
- "Another one" (quick track) no longer breaks in on a performance or a recording that began while the next track was written.
- VoiceOver said "Kept N notes" twice.
- Mixer, a channel's Details: the parts of the panel had lost their names for the tests; the panel's own name covered them.
- The tests themselves, 14 places where one failed on a sound app or could not fail at all. Two tapped the middle of a switch's row, which does not
  flip it. Two asked for exactly three loop takes, but Stop comes when the finger comes. The room's cut connection never saw an edit, because the
  tempo is a stepper, not a text field. Notices that last two to four seconds were looked for after five: the tests that read one ask for
  `--notices-stay` now. "Stems are not sent without asking" had no stems in its song. The waits of the new cases are longer on slow machines.

## 84 · Two people in one chord

In a shared room two people could change the same chord at the same moment. The chord editor and the backing sheet took the old chord away and
wrote a new one in its place, so the two changes were two different chords on one beat, which a song may not hold: the change that came second
was refused and lost (it was, in the simulated network, whenever the second person had not yet received the first change; up to 3 ms there, as
long as the connection takes in a real room). When it came later, the notice «... changed it too» did appear, but «Bring mine back» brought
nothing.
A chord keeps its identity now when it is changed (`Pattern.writeChord`, `Arrangement.replaceHarmony`): the later change wins, the other person is
told and can bring their own back. A chord written in the backing sheet also no longer throws away the other versions (A/B/C) of the part.
Tested with two devices in the simulated network at distances from 1 ms to 1 s, not on two phones.

## 84 · Tape on the lock screen

- Pause while the song under the tape is still being prepared holds: it does not begin by itself when it is ready. Play brings back what the last
  Pause silenced, tapes and song, and nothing that was stopped by hand before.
- Found on the way: deleting a tape started the tapes after it although they stood still; a track that was still being put on a tape at a Pause
  began to sound by itself; a render that failed left the song's switch on; two commands before the next sound buffer (a car that sends Pause and
  Stop) went the wrong way (`TapeLooper.settled`).
- "Stretch" (the tapes follow the song's new tempo) started tapes as well: one that had been stopped by hand, and during a Pause all of them, after
  which Play left the song out. A tape that stands still is stretched and stays still now.
- What Pause and Play remember is a value of its own in `MusicDomain` now (`TapeRemote`). It used to live in the screen's model, where no package
  test could reach it. Eleven tests drive real tapes, each with its own tone, and judge by what is heard. 37 faults were put in on purpose, each of
  these repairs undone among them, and every one fails a test.
- One echo of the touch made every later step of a slider without a finger wait a full second. It is forgotten after two quiet seconds. A finger that
  has been seen moving is not forgotten: a corrected drag stays one drag, with one Undo step, however long the finger rests.
- Interface tests: a list holds only the rows on the screen. Several cases looked for a row without scrolling to it, and the case of a bad link
  found a badge missing without having checked that it was at the right place in Settings. They scroll to the row now, and that case demands the
  row beside the badge. These cases still need a run on a simulator.
- Still open, both older: opening the Tape starts every stored tape, also one that stood still when it was closed. The offer to stretch stays after
  the old tapes were erased, and would put a new phrase out of tempo.

## 84 · What the interface cases that had never run found

131 of the interface tests had never started in CI: their machines stopped at the time limit first. They run on Intel machines now, over several
runs. Most of their failures were the tests' own (a control under another one, a missing step, a wait too short for the machine). These were the app's:

- An action spoken in the search closed the app when it was recognised.
- Practising a file that had not been separated never played when its format differed from the output's.
- A voice take was lost when the disk stalled for more than two seconds, was full, or a call ended the recording. What was recorded is kept now.
- A cancelled drag of a clip left its lane lit, and the bars stopped following the song.
- Catch playhead lay on top of Claude and «…».
- A plug-in's screen swiped down lost its settings, and the keyboard covered it. The Sound sheet of a track with a plug-in stopped answering after
  its own Remove, Freeze or close.
- A swipe down closed the Tape and its sound, also from the locked stage screen and while it recorded.
- The notice of a finished stem separation did not appear, and "Got it" could not remove it.
- Undo stood beside spoken actions that change nothing. "Listening…" stayed while nothing listened.

Dragging a clip or a whole part to another bar passes as well, on 24 December. On the Intel machines the simulator's drag
service had never been started before those cases ran; it gets more time there now.
Opening a song of 256 bars still holds the screen while the Grid is made.

## 84 · The export of a hosted plug-in

The check "the exported file is what is heard" for Audio Unit instruments never had a successful run. The export was right, the check was not:
it pressed Play in the first block its engine ever rendered, before the plug-in's slot had started, so the built-in sound played note 1 there.
It plays the song as the app does now, counts the notes that reach the plug-in and compares every window. A package test renders the whole demo
song with a hosted instrument live and to a file (`HostedKernelTests.theFileHoldsWhatIsHeardLive`): every sample within 0.00001.

## 84 · Every recorded note in tune

Every take of every melodic instrument was measured: 1,746 notes in the bundled banks and 8,808 in the packs on the server (105 instruments),
with two methods that fail differently (partials in two time windows, and autocorrelation) and a third one as a check. A take was corrected
only where they agree. Nothing was judged by ear.

- **Wrong notes.** The finger bass played an octave too low and the solo cello an octave too high, in the bundled banks and the packs, since
  build 59: their collections count octaves another way. **A song that uses them changes octave with this build; it now sounds as it is written.**
  C4 was a semitone sharp in six instruments: these two, the clean electric guitar, the flatwound bass and the plucked and bowed upright bass
  (the sampler programs leave the note out when it is C4, and our reader took the lowest key of the group instead). 40 of the 62 timpani strokes
  sounded an octave too high and eight more on another wrong note, the didgeridoo's one drone stood on three notes, and the clarinet's top
  note was a semitone low.
- **The Clavisynth two octaves too high.** This keyboard of the TX81Z synthesizer, which only its pack holds, sounded two octaves above every key
  since it came into the library: its files are named two octaves under what they sound. **A song that uses it sounds two octaves lower with this
  build than before; it now sounds as it is written.** Its lowest recording is a G♯2, so it is offered from C2 up and no longer from C1. The lower
  recordings are the louder ones and now stand on the middle keys, so all of it plays 4 dB softer: middle C is as loud as it was, the keys above it
  are 2 to 8 dB louder, the low ones up to 2 dB softer.
- **Takes out of tune.** Build 74 had tuned the bundled takes and few others. In the packs 1,448 of the 7,896 notes that can be judged were more
  than 10 cents off, not counting the wrong octaves above; now it is 193, and 161 of those are pianos (below). In the bundled banks it was 98
  of 1,515, now 33 of 1,542. Worst were the lowest C of the upright Yamaha (four of its five takes 125 to 161 cents flat), the dan tranh (up to
  70), the vintage bass (62), the wine glasses (54), the flatwound bass (53), the banjo (52, most takes about 40 sharp), the muted guitar (45),
  kalimba and mbira (43), the upright bass (39) and the nylon guitar (575 of its 958 takes were off, by up to 38).
- **Strokes that did not belong.** A note recorded several times takes these recordings by turns, and some packs had strangers among them. A
  third of the nylon guitar's hardest strokes were soft finger strokes, up to 21 dB quieter. Up to a third of the brush kit's bass drum strokes
  were another drum with the snare buzzing along, 8 to 21 dB quieter (in the app nearly as loud, but much brighter). The upright Yamaha had four
  quiet takes, the steel guitar five loud, dull ones. On the timpani a repeated G2 or G♯2 jumped by up to half a semitone, because two of the
  drums ring in two tones; on F3 and G3, where two or three drums share the note, it jumped by 6 to 10 dB; and one of the two drums on A♯2 is a D
  drum: a tuner reads its loudest tone, but the others (74, 148, 185 and 222 Hz) are those of a D2. These takes are out. What is left was played
  30 to 40 times in a row through the app's own engine: a hard bass drum with brushes now varies by 3 dB (9 before), a hard E5 of the nylon guitar
  by 0.6 dB (21.5 before), a soft C4 of the Yamaha by 0.1 dB (16 before).
- **Notes that speak late or slide into place.** The soft D♯4 of the bassoon and the soft D5 and medium F5 of the clarinet were all but silent for
  their first 0.2 to 0.3 s, so a short note could hardly be heard. The French horn's G2 slid up from one to two semitones below for a third of a
  second at full level, so a short one sounded as F♯ or F. They are out, in the packs and, where it has them, in the app, and the notes beside them
  play instead. Two keys were too far from the notes left beside them and would have played the hard one at full level or too soft a one: the bassoon's
  E4 and the clarinet's F♯5 now play the hard D♯4 and F5, 7 and 4 dB softer. The horn's A♯2, which now also plays from G2 to A2, was weaker than the notes around it and plays 4 to 11 dB louder. All 10,256 takes
  were read the same way: the three woodwind notes needed 0.20 to 0.26 s to come within 20 dB of their level, no other needs more than 0.16.
- **Soft notes at full force.** Where a collection has no soft take of a note, the loud one played in its place at full level: a soft G♯2 and F3 of
  the timpani, and one note each of the glockenspiel, the dan tranh and the tremolo strings. They play 10 to 12 dB softer now.
- **Soft notes that vanished.** Up to strength 88 the tremolo strings could hardly be heard: their soft takes were recorded 16 to 40 dB under the loud
  ones. At strength 70 the middle key lay 36 dB under the same key at 115, and at 45 more than half of the pack's keys lay over 40 dB under it. The
  violins' soft takes now play 12 dB louder, the most a take can be raised. Those of the cellos and violas lie only 2 to 12 dB over the noise of their
  room, so they are out, and a soft note there is the loud take 12 dB down. Strength 70 now lies 17 dB under strength 115, and no key at 45 more than
  31 dB under it. Soft low notes keep the bright sound of the hard bow, and the step across strength 88 is 4 to 14 dB in place of 16 to 40. Single
  notes recorded 8 to 18 dB weaker than the ones beside them, nearly all of them soft ones, are raised as well: one or two each of the solo violin
  (bowed and plucked; the plucked E6 only when played hard), the solo cello, the horn, the folk harp, the tubular bells, the Yamaha upright and the studio piano, the lowest of the church
  organ's quiet stop, the highest of the hollowbody guitar, and the whole softest layer of the Kawai grand, which lay 30 dB under the medium one. The
  noise of a recording comes up with it. Measured as heard at the strengths they serve, the raised takes are quieter in that than the hardest take of
  the same key or at most 5 dB over it: the violins' tremolo at -58 to -65 dBA against -52 to -54, the Kawai at -88 and lower, the hollowbody guitar
  at -69 to -75 against -72 to -75. Only the soft A4 of the plucked violin has 10 dB more, at -84, 32 dB and more under the note.
- **Letting go louder than the note.** Some instruments also have recordings of the key or the string being let go. The hollowbody guitar and the
  5-string bass had them at one strength only, and the Kawai's three strengths took turns, so a soft note could end louder than it began: at strength
  40 on 45 of the guitar's 47 keys (by up to 28 dB), on 66 of the Kawai's 88 (up to 19 dB, at A3) and on 38 of the bass's 42 (up to 8 dB). The Kawai's
  now follow the strength of their note and stay at least 5 dB under it on every key and at every strength. The bass's play 8 dB softer: at most as
  loud as the softest note. The guitar's play 12 dB softer, the most that is possible: up to strength 60 the middle key ends 1 dB under its start, but
  some 20 to 27 keys still end louder than they began, by up to 9 to 11 dB (two measurements); from strength 80 on hardly any does. No other instrument does this (the harmonica by 1 dB on
  eight of 37 keys).
- **Drums in one ear.** With their full packs installed, all of the African drums and all of the brush kit but its bass drum played in the left ear
  only, since build 65 keeps the stereo picture of a pack: the packs hold these drums in the left channel. (Most likely the library pans every
  microphone aside and brings it back with a controller that our reader skipped, as it does with the tuning; the collection is not at hand to
  look.) The app's engine now puts a recording that sounds in one channel only in the centre, as loud as it was at the side: the packs people have
  play right without a download. In the brush kit these drums were also 3.7 dB lower against the bass drum than in the app; its new pack makes up
  for that. The reader follows pan controllers now, and a kit with a drum in one ear does not build.
- **Notes that stood out in level.** Played note by note through the app's engine:
  - The brass section's trombone (up to D♯3) was 16 to 18 dB weaker than the horn that goes on from E3, 7 dB at full force, so a bass line of the
    section all but vanished. It plays 12 dB louder, the most a take can be raised, and is within about 6 dB of the horn, in the app and the pack.
  - The A3 of the solo cello was 5 to 9 dB louder than the notes beside it, in the app and the pack.
  - In A♯3, G♯6, A♯6 and C7 of the Steinway and the hard A6 of the upright piano the two channels cancel each other, which left them up to 9 dB
    weak in the app and the pack. The same fault made the bowed vibes up to C4 13 dB weak in the pack: that recording is out there too now, and the
    E4 plays its notes, 10 to 12 dB louder than before.
  - The hang's soft strokes had been lowered twice in the pack, by 6 dB instead of 3.
  - The corrected timpani strokes land on other keys than before, and from C3 up they would have been 8 to 9 dB louder than in the app. The new pack
    keeps to the app's level there within 3 dB (at full force E3 and the notes from G3 up are 5 to 8 dB louder: the app has only their medium
    strokes). Below B2 it stays 3 to 6 dB softer at medium strength, because there the app has only the hard stroke.
- **Songs keep their balance.** The app levels the voices of a finished song by a table that was measured on the old recordings (`VoiceLevel`). So the
  corrected instruments played the same bass, lead and chord lines through the app's engine before and after: 64 in the app, and the 24 in the packs
  whose takes changed most. At strength 100 nearly all stay within 1 dB of where they were. The solo cello, which has other recordings on its keys
  now, moves by -1.5 to +2.6 dB in the app and by up to 3 in the pack; the timpani play 3 dB softer in the app and 5.5 in the pack; the high clarinet
  and the tremolo strings are 2 dB louder in the pack. At strength 60 to 80 the tremolo strings come up by 12 to 20 dB, and the lines with soft notes
  that had played at full force (timpani, dan tranh, the marimba in the app) go down by 3 to 14. The table needs no change.
- **Silent takes.** Files with only noise in them became "recordings" of two milliseconds and played as silent notes: soft notes of the grand Kawai,
  the hollowbody guitar and the marimba, two takes of the plucked violin and one of the soft brushed hi-hat, the bowed vibes' A3 in the app, and 18
  key-ups (nine of the Steinway, seven of the Kawai, one each of the Yamaha and the harpsichord). They are out and a neighbour plays instead; the
  marimba's soft layer borrows the medium strokes, 9.5 dB quieter. Nothing shorter than 0.05 s passes as a note any more.
- **Tabla.** The right-hand drum drifted between the recordings, from 70 cents under C to 77 over, and one of the six takes of Na lay a semitone
  and a half from the others. Na, Tin, Tu, Dha and Dhin now share one C, and Tun is tuned with them: its upper modes lie where theirs do, but
  this open stroke lets the drum's lowest mode ring and is heard as a D (294 Hz). The left-hand drum and the strokes without a pitch stay as
  recorded.
- **Power chords end by themselves.** The bundled ones stopped dead (still at -2 to -5 dB 20 ms before their end). Muted chugs now last up to
  1.4 s with a 0.25 s fade, open chords 4 to 5 s with a 0.9 s fade. This is the only audio that was encoded again.
- **Packs.** Twenty-two get a new version with the same audio and corrected tables. Whoever has an old one hears the bundled recording of the 24
  instruments it played plainly wrong until the update is in, and that update starts by itself on Wi-Fi (`InstrumentResolver.tablesSince`). Until then
  these instruments also play at the level of the bundled recording. For most that is within about 7 dB of the pack. The softest notes of the balafon
  are 16 dB louder, the solo cello is 14 to 15 dB softer at medium strength, the glockenspiel 9 dB softer there, and the didgeridoo 9 dB louder. The
  brush kit and the plucked solo violin are not among them: the kit's bundled drums are 8 to 14 dB louder than the pack, the violin's bundled notes 16
  dB louder up to medium strength, and a finished song would hear that more than the second bass drum or a note at most 21 cents out. The violin's
  update comes by itself all the same, with the solo cello's in the same pack; the kit's and the others wait for the button. The Clavisynth has no
  bundled recording to stand in for it, so it plays two octaves high until its pack is updated; that starts by itself too, because the accordion is in
  the same pack. The packs must be on the server before the build goes out.
- **Previews.** An instrument that only a pack holds is heard in the library before the pack is in. Its preview is now made from the pack's own audio
  (`build.py previews`; it used to need the source collections), and the eight whose notes had moved were made again: Clavisynth, 5-string bass,
  picked bass, clean amp guitar, hollowbody guitar, English harpsichord, soprano recorder and steel pan. The takes of the other 14 did not change.
- **How it stays this way.** The corrections are in the recipes (`parse.fileTune`, `parse.keycenter`, `parse.octaveOffset`, `parse.fileGain`,
  `parse.exclude`, `parse.layerExclude`, `parse.releaseLayers` for key-ups that follow the strength of their note, `layerFillDB`, and `full.fileGain`
  for the level of a pack alone), and `build.py retune` puts them into finished tables without the source collections; with `--packs` it also writes
  the new versions into the pack list of the repository. A second run changes nothing (`retable-packs` used to lower the hang's soft strokes by 3 dB
  with every run). A program that leaves the note out stops the build. `verify` and `check-packs` fail on a take that is too short, on a file name
  that contradicts its note and on a table that differs from its recipe in a note, a tuning or a level. `verify` also fails on a bank that is off as a
  whole by more than 15 cents, `check-packs` on a take that plays another note than in the app or lies more than 10 cents from it, and on a correction
  for a file that does not exist. `verify` cannot tell that one unless the recipe itself leaves the file out: the repository has no list of the
  recordings that only the packs hold, so `check-packs` has to run before every upload. Tried on a copy: with such faults put back (C4 a semitone off,
  the violins 40 cents sharp, one take 40 cents away from its recipe) both fail; before this change neither did. The seven instruments whose
  recordings are at hand (tabla, tanpura, overdrive, power chords) were built again from scratch and came out the same as the corrected tables. The
  tests (`scripts/instruments/test_tuning.py`) run in CI with every change of the sound library.
- **The checks now listen.** All of that had let the Clavisynth through: its file names, its table and its recipe agreed with one another, and its
  partials do fall on multiples of its keys, only on the 4th, the 8th and the 12th. So `verify` and `check-packs` ask the audio itself. Does each take
  hold one of the first three harmonics of its key, within 30 dB of its strongest partial? And does the instrument as a whole not sound an octave or a
  twelfth above its keys, or an octave under them? Of the 10,256 takes of all 95 melodic instruments only the 51 of the Clavisynth held none (32 to 57
  dB under), and no other instrument stands on a wrong octave. The takes that come nearest to it are right: the lowest key of the upright piano and of
  the Yamaha, two low ones of the Italian harpsichord and the vibraphone's F3 (20 to 29 dB under). How far the check can be trusted was tried by
  moving the keys of the 71 bundled instruments on purpose: two octaves too high is found in all 71, a twelfth too high in all 71, one octave too high
  in 68 and one octave too low in 62. It cannot tell an octave too high in the drawbar organ, the tanpura and the timpani, nor an octave too low in
  these three, the chord recordings (power chords, crunch), the French horn and the tubular bells. `check-packs` hears 16 hours of audio for this and
  takes about 11 minutes on a machine with four cores.
- **What no check can see**, because the packs carry no measurements of their own: a wrong tuning of a pack take that neither its recipe names nor the
  app holds (3,579 of 8,556 notes; 75 of them have a tuning, and an independent check read each of those), a take that was simply recorded too
  quietly, a note that speaks late, and a key-up louder than its note; and in the app a single wrong tuning that neither the recipe nor the pack
  contradicts, or a lost take whose neighbours cover its keys. These were searched for once, with programs of their own, in every pack and bank.

Left as recorded, on purpose:

- Acoustic pianos are tuned wide at both ends by nature. Only takes more than about 6 cents away from the instrument's own curve were changed,
  so 142 notes in the packs still read 10 to 44 cents off, all of them below C3 or above B5. In the app the widest are the top notes of the
  upright piano, up to 41 cents sharp at A7. Honky-tonk is out of tune by design: build 74 brought 17 of its notes to pitch, and the rest plays as
  recorded, also in the app now (there a wrong automatic reading had moved five more notes by 16 to 29 cents). The Tanzanian kalimba and the
  nyunga-nyunga keep their own tunings.
- The timpani are right to about 15 cents, not better: the partials of one drum do not agree. The hardest steel pan strokes make the neighbouring
  notes ring, and from D4 to A4 they begin 15 to 50 cents sharp and settle within a third of a second; they are tuned where they settle.
- A hard-plucked slack string starts sharp and falls. The vintage and the flatwound bass are tuned to the first part of the note, so 35 of their 446
  takes, all hard ones from A1 down, are 20 to 48 cents flat after one and a half seconds. The finger bass does the same on its hard E1 and C♯1: 7 to
  25 cents sharp at the start, 15 to 40 flat at the end of a long note. A muted guitar note lasts a fifth of a second and falls all the while, the low
  ones by 20 to 30 cents. It is set by the middle of six readings of the whole sound (185 of 188 takes within 5 cents), so F2 to G♯2 begin 3 to 12
  cents sharp. The upright bass's A2 starts flat and reaches its pitch after 0.3 s. The loud G6 and C7 of the solo violin wander within the take, and
  the mbira's highest key rings with its neighbours.
- One hard pizzicato E5 of the violins, the soft G6 of the solo violin and one hard A3 of the staccato trumpet: careful readings of each differ by
  more than the few cents a correction would move it. Nine short or unsteady takes are only sure to about 5 cents, because six readings of each lie
  that far apart: F3 and C4 of the staccato trumpet, G3 of the spiccato violas, a soft pizzicato E5, E2 of the tremolo cellos and A♯4 of the banjo.
- 675 notes in the packs and 192 in the bundled banks give no reading that two methods agree on (bells, gongs, noise textures, muted strokes, the
  lowest strings). They were not touched unless the raw spectrum was clear.
- E5, F♯5, A♯6 and C7 of the soprano recorder start 8 to 12 cents sharp and settle after 1.5 to 3 seconds. Half of that is taken off, so that
  long notes do not end flat.
- The strings of a guitar are not equally loud: in the full nylon and steel guitars the same note on another string is often 5 to 12 dB louder or
  softer (a soft D♯4 of the nylon 18 dB). Takes 8 to 15 dB apart also remain in the studio kit (soft rimshot and toms), the hand percussion, the
  frame drums, the African kit, the brush kit (swirl, hi-hats), the plucked strings (D3, A4), the mbira's G♯4 and the softest layer of the steel
  pan; the faintest brushed bass drum strokes (velocity 16 and below) lie up to 18 dB apart.
- The brush kit's pack as a whole plays each recording about 10 dB softer than the app does, because the level of every instrument is set by the
  strokes of strength 100, and the two have different ones there. Raising it would change the songs of everybody who has the pack.
- A soft bow speaks slowly: in its first quarter of a second a soft note of the violas, the cellos, the solo violin and the string ensemble lies 28 to
  32 dB under a hard one, as a whole 14 to 17 dB. Some soft takes stay 26 to 32 dB under the loud ones: C6 to D6 of the studio piano up to strength
  40, C6 of the acoustic guitar, and in the app A3 of the strumstick and G3 of the violas. And some 35 notes still stand 10 to 15 dB out from the ones
  beside them at the same strength, as they were recorded: the soft D6 of the clarinet, D5 of the horn (in the app), C7 of the harmonica and of the
  Yamaha, and G♯4 and D♯5 of the studio piano are 13 to 15 dB louder, the soft B1, G4 and F6 of the studio piano, F2 of the marimba and E3 of the
  timpani (in the app) 11 to 14 dB weaker.
- The pitch of the other kits and the metal needed nothing.

## 84 · The band plays what the words say

An independent check of the instruments found 24 faults. The seven about the band are repaired here, and so is the tempo. Each request was
composed in all eight variations, offline and with an answer that leaves the instruments empty, with every pack and (fewer variations) without
packs. The numbers are the songs that keep the request, before and after.

- **No held string layer nobody asked for** (800 → 1488 of 1488). Modern jazz, minimalism, a jazz or piano trio, acoustic, handpan, desert and
  western songs have none unless the words ask for strings, a pad or a background. Film music, ballads, bossa nova, blues and chillout keep
  theirs, and the notes name it and say which words leave it out (`BackgroundWish`).
- **A band, an artist or a kind of a style beats the broad word before it** (`StyleNames`). Alternative and nu metal like Korn or Limp Bizkit
  plays distorted guitars on a rock kit (76 → 264 of 264), classic and heavy rock play power chords (54 → 154 of 154). Hits on the guitar's body
  play the recorded body in all 88 songs that ask for them; before, in none.
- **Metal, nu metal, hard rock, grunge and punk keep the distorted guitar in every variation** (148 → 488 of 506). The rest is ska punk, whose
  own band turns between an organ and three guitars. The bass, the drums and the lead still change.
- **Ambient and chillout have no double bass** (170 → 286 of 286). "No upright bass" and «без контрабаса» leave out the plucked, the bowed and
  the section recording, whoever picked it (74 → 407 of 407).
- **"No synth", "no synth keys", «без синтезаторов» and «без синтов» are heard in every writer of songs** (249 → 506 of 506), in the quiet layer
  and in an answer's picks too. "No synth bass", "no synth pads" and "no synth drums" are about that part only. Synthwave, synth pop and trance
  keep a synth in every variation.
- **"No bass", "only handpan" and «только хэндпан» play no bass** (484 → 968 of 968), also when the song already had a bass track. A bass whose
  sound the musician chose stays in the song and rests; a written or a locked one keeps playing, and the notes say so for the locked one.
  «Без перегруженного баса» is about the sound: a clean bass plays (`BassWish`).
- **"Guitar" in a metal or hard rock request is the distorted one, offline too** (206 → 374 of 374). An acoustic, a classical or a clean guitar
  asked for by name stays.
- **A style plays in its usual tempo offline** (`StyleTempo`): 36 → 76 of 76 styles inside their range, a few BPM apart from one variation to
  the next. A BPM in the words wins, "slow" and "fast" move the range, and "keep the key and tempo" keeps the song's.
- **The styles are as far apart as before**: the mean distance between the sounds of two styles is 0.834 offline (0.828 before). A style has 6.5
  different bands in eight variations instead of 6.8, mostly because the heavy guitar no longer turns.
- `Build84BandTests` has 41 tests. 35 of them fail on the code before; the other six hold before and after.
- **Not done.** Waltz, march, opera, musical, anime, chanson, romance, fusion, IDM, hardcore, new wave, polka, mariachi, hyperpop and hardstyle
  name no style yet: a broad band plays at the project's tempo. "Metal, acoustic guitar intro" makes the whole offline song acoustic. Nothing
  here was judged by ear.

## 84 · Drums by name, missing instruments, the instrument search

- **A hand drum the words name plays by hand.** The tester's «Треугольный сон» (an Iranian tombak, "NO electronic beats") never played hand
  drums, and in 150 of 240 songs it had a four-on-the-floor. `HandDrums` knows the tombak, darbuka, bendir, daf, riq, frame drum and bodhrán
  in both languages. Whatever beat the answer named, they play cycles of their own (maqsum, saidi, malfuf, a tombak in threes, dum-tak) on
  `kit-frame-drums`, with other strokes from bar to bar, a turn at the end of a phrase and a roll into the next part: 240 of 240 songs, 20 to
  32 different bars of 44 to 56 offline. "No darbuka" keeps a drum kit. Congas, bongos, a shaker and "percussion" play now too.
- **"Shaker Only" is a shaker.** The four soft beats came out as the same drummer's kick, backbeat and hats (184 of 192 songs). Now each keeps
  its own strokes and sounds, and the drummer gives it his timing, dynamics and fill (`SoftBeats`): the shaker alone, "Handpan Pulse" without
  a snare, "Frame Drum Dum-Tak" on the frame drums, "Cajon Pop" on the cajón. A jazz song on a drum kit keeps its broken beat.
- **An artist or a song in the words brings its drums** (`NamedMusic`). "Manu Delago, Parasol Peak, handpan, brass" had none; nine such
  requests have them in 288 of 288 songs, offline and after an answer without a beat (then a note says so). A meditation, a lullaby, "without
  drums", Einaudi or Satie stay without (0 of 320 songs of ten quiet requests, 16 before).
- **"Solo tabla" is the tabla alone.** The band had played 210 to 414 piano notes beside it. Its tracks are muted now, a note says so, and the
  next song in the project sounds again. The bayan glides 40 to 69 times a song (never before), 22 to 39 bars of 44 to 56 differ offline
  (8 to 13 before), and «баян» next to a tabla is its low drum, no accordion.
- **An instrument the library lacks plays its nearest recording, and a note names both**: "No oud in the library — the nylon guitar plays".
  `MissingSounds` lists 50 (kanun, oud, sitar, fretless bass, lap steel, felt piano, tombak, daf, duduk…) in both languages; the note came in 768
  of 768 songs, a built-in simple voice for a named instrument in none. The prompt asks for the same sentence. Persian, Arabic and Turkish music
  has a band of its own (`StyleBand.nearEast`: psaltery, nylon guitar, violin, frame drums).
- **The search finds what was typed.** «Хэндпан» listed 29 sounds with guitars and accordions, "oud" the rock kits (it is in "loud"). Short words
  match whole words now, and an instrument the library lacks finds its nearest recording, with the note above the results.
- **Tests and credits.** Two tests of build 80 could not fail; they now ask for the crunch amp itself and for silence beside a solo tabla. The
  Groove MIDI credit says that the drummers' phrases ship (850), and GuitarSet is on the same screen.
- **Left.** The recorded shakers of the cajón and frame drum kits are 30 to 44 dB under their bass strokes, so finger tips or a riq keep the time
  there. When the assistant's answer names an instrument for a part, it still wins over one the words name for the same part. A single
  capitalised first word ("Gorillaz, melodica, bass") is not read as an artist.

## 84 · How the song is written

The second independent check read the notes of the composed songs themselves and found 24 faults of the music; 22 are repaired, one in part.

- **Drums:** the recorded drummers are levelled and put in time when they are read. Songs with the kick 50 or more under the snare: 232 of 719 -> 1 of 665. Snares at full level: 19 % -> 2.9 %.
- **Slow songs keep a slow beat:** piano ballad 19.9 -> 12.0 hits a bar, new age 27.4 -> 12.1, ambient 21.4 -> 13.0.
- **Metal, grunge, nu metal, gospel:** the snare is on the backbeat in 82 % of the songs, before 25 %.
- **Film music:** its own pulse and drums without hats, no more trap or drill beats.
- **Lead:** motifs, rests and a theme that comes back. Lines made only of half notes: 592 of 592 -> 9. Solo trumpet, flute, violin and sax no longer play chords (205 -> 0).
- **Chords and bass:** about 5 different verse rhythms in 8 tries. Machine-gun chords: 122 songs -> 0. Funk marks beat one; bossa, samba and reggae have their own hand; the band swings with its drummer.
- **Range:** every note is one the instrument has (269 of 808 songs had notes outside -> 0). Low thirds move up, except in guitar shapes.
- **Ending:** every song has an outro and rings out on the home chord (147 songs had no outro -> 0).
- **Keys and tempi:** a first song is no longer always in C or A minor (16 keys in 101 songs), and "Try again" also changes the tempo within the style (7.75 tempi in 8 tries).
- **Claude's written melody** is always played when the words allow one. A band whose players are named, or a trio, duo or solo, gets no extra player for it.
- **Unchanged:** songs saved earlier keep their figures. Instruments are the same in all 160 offline songs of the tester's requests.
- **Still open:** psybient (Carbon Based Lifeforms) still has a lo-fi beat, now with 12 strokes a bar instead of 17. GoGo Penguin and Portico Quartet songs still wait 4 to 8 bars for the hats.
- All of this is measured on the notes; nobody has listened to it yet.
- **Worse than before:** a semitone held against a chord note in 164 songs of the measured set (87 before), a wrong third in 10 songs (6 before),
  and pop keeps a plain backbeat in 75 % of its songs (79 % before).

## 84 · What the song plays

- **Checked.** The checker's examples for 12 faults: 1,240 of 1,240 right offline (8 variations) and 1,848 of 1,848 after answers (4 variations; no beat, an ordinary beat, an ordinary beat and band). Fault 8 was checked with follow-up requests. Nobody listened; the results come from notes, instruments and beats.
- **Every note is recorded.** Chords and melodies move by whole octaves into the range of the instrument that plays them. In the 553 requests 124,391 of 2,123,292 notes lay outside; now 0 of 2,098,076. Every melodic instrument tried: 4.2 % outside with all packs, 4.4 % with none; now 0.
- **A named style stays itself.** Metal with an oud, or with a violin and a flute, keeps its guitars and beat (53 of 152 examples right before, now 152). House with an acoustic guitar stays house, hip-hop with a sitar keeps its own beat, and Daft Punk is disco.
- **What is refused does not play.** Shaker, congas, brushes, cajon, tabla and tombak stay out of the kit, the beat and its variations (72 of 128, now 128).
- **A named drummer plays with sticks,** also beside a handpan and in Arabic or world music (48 of 112, now 112).
- **One drum track, said openly.** A second kind of drums is named in a note instead of vanishing (64 of 96, now 96).
- **Every named instrument is heard.** A third or fourth one takes the place of a layer the app would add, and they take turns; without room a note names it (0 of 80, now 80).
- **"Late kanun" is late.** It enters once, in the second half. All 11 wordings of the tester's "Triangular Dream" request that call it late: 32 of 32 songs each.
- **A bowed double bass is bowed** (40 of 88, now 88).
- **After a solo the band comes back.** "Solo tabla", then "add a flute and a bass": the app lifts only the mutes it set itself. "A little faster" keeps the solo.
- **A style that lives on its beat gets one** when the answer has none, with a note (168 of 240, now 240).
- **Tests.** 50 new tests in two files; 35 of the 48 that could be tried on the start state fail there. The suites that touch these files pass (792 older tests); the complete suite passed on the merged code.

## 84 · The composer does what the words say

- **Result on the check's own requests** (offline composer, variation 0, all packs): 1,025 of 1,678 songs clean before, 1,605 of 1,739 now. No request that was right before is wrong now. Core list in variations 3, 5 and 7: 981 -> 1,379 of 1,434.
- **Refusals.** One reader for every wording in English and Russian. Refusing one kind of keys keeps the piano, "Avoid:" refuses what follows, and a refusal before the style no longer costs the drums. Wrong answers in the refusal matrix: English 680 -> 86 of 1,782, Russian 530 -> 72 of 1,926.
- **Instruments.** Hyphenated names, "keys"/«клавиши», «ударка», slang, typing slips and slash lists are read. "Only", "solo", the musician's own instrument and "electric guitar without distortion" do what they say.
- **Styles and names.** About 100 artist names give their style, and an unknown name gets a note. Gypsy jazz, klezmer, delta blues, bachata and symphonic metal have bands of their own. Rock, bossa nova, tango and others keep their defining instrument.
- **Variety.** Over 707 tester phrases: distinct line-ups 178 -> 184, tempos 87 -> 90, drum parts 574 -> 567.
- **Form.** Length, parts, "no intro" and chords per bar are read from the words (three lists: 19 -> 125 of 129 clean).
- **Claude answers** in another key or with other chords are moved to the ones asked for, and the song says so.
- **Typed edits.** "Everything except X", bar ranges, "don't touch" and "but not the drums" work on the part they name. Replacing or making something quieter adds no instrument. "For two bars" without a selected place is reported as not understood instead of muting the whole song.
- **Track Builder** reads the same styles, keys and instruments as the composer. «Чистый грув»/"pure groove" gives drums and bass; «без грува»/"no groove" does not.
- **Assistant** takes fewer new songs for edits and the other way round: wrong routes 97 -> 55 of 490.
- **Speed.** A 2,000-character request is planned in 0.18 s; without the cache the new reader took 1.31 s.
- **Tests.** 33 new tests; 862 tests in 102 suites pass on Linux. Six older tests were changed because they asked for the old behaviour.
- **Still open.** Three or more pitched instruments (separate work); a few refusal wordings («нет G» at the start, "noX" as one word); metre and length in the Track Builder's sketch; "surprise me" and bare style words over an existing song; a defining instrument missing in some variations (klezmer, French chanson, bebop).
- **Not checked.** The app was not built or run with these changes, and nobody has listened to the songs. The refusal matrix, routing and Track Builder figures come from just before the last three small commits.
- **After the merge** with the drum repairs the complete suite named three interactions, all repaired: what came out wrong ("вместо … вылезали …", "instead of it I got …") is no longer asked for; Daft Punk, house and disco play their machine, not a drummer's phrase; a pace alone ("a slow song in D minor") goes to the composer, not to the Track Builder. Neoclassical piano is 66 to 84 BPM again.
- **An answer's everyday piano** gives way to the guitar of a rock song or a bossa nova unless the words name the piano; a part that repeats that piano as its own instrument no longer adds a track.

## 84 · What the words refuse, and typed edits
Two readers of refusals grew side by side; they are one chain now. `PlainRequest` comes first and rewrites only the wordings `RefusedWords` does not know
("Piano: none", "Negative prompt: …", "drums off", "nothing but piano"). `RefusedWords` then says, word by word, which word leaves out the one at a place.
- It reads verbs, cases and lists: "remove the drums, the bass and the guitar", «не надо дарбуку и томбак, нужна флейта», "no tabla/oud",
  «Маримба, флейта и струнные не нужны», «гитара не нужна, барабаны тоже», lists under a heading, with or without bullets.
- Words that only sound like a refusal refuse nothing: "soft drums that do not drown the handpan", «без остановки играют…», "nothing to lose",
  «гитара без дисторшна и пианино».
- "Keys" are the style's own keyboard (a Rhodes in soul, an organ in reggae). "No toy keys" leaves the piano. A keyboard or a guitar picked by hand
  for a track stays when the next request names that kind.
- A tambourine is a hand drum of its own; "djembe drum and handpan", «джембе барабан и флейта» and "conga drums" play the drum named, not a drummer's kit
  (they had one before this build too).
- Gongs, bells, a tanpura and an ocean drum play on a quiet track of their own. Rain, birds and vinyl crackle are not in the library: a note says so.
- Edits: a shaker, congas or bongos are parts of the beat and replace no kit; "make the piano quieter" adds no piano; "take out the drums and add a cello" is
  done whole or goes to Claude whole. A track has one sound, so "a cello instead of the piano" in a few bars is Claude's; over the whole song the
  phone does it.
- Where the two readers disagreed on purpose, an artist with a style of their own keeps it beside named instruments ("piano and strings like Coldplay" is
  alternative rock), and "acoustic, like Radiohead" is that band with acoustic guitars.

Compared on the 1,844 request texts of the audits, before and after the merge: 391 read differently now, all of them as the repaired reader read them
alone; 215 kept the earlier reading where the two differed. That is what the words are read as, not how the songs sound. Tests: `Build84WordMeaningTests`,
`Build84PlainWordsTests`.

## 84 · A track in a minute keeps its levels on a slow phone

The levels of a new track have five seconds. Later than that they were thrown away, and the track stayed about 18 dB quieter than a song of the assistant's. They now follow at the first quiet moment, as part of the track: one Undo takes both back, and its card stays. Five tracks levelled on Linux go from -22.8…-29.1 to about -11.2 LUFS, the target. Found by the interface test on a slow simulator; not measured on a phone.

## 84 · Ghost notes, swing for every drum, the snare ahead or behind (tester, 24 December)

The tester: many strokes, strong and weak, are what sets a player apart from a program. Planned for 85, ready and checked in time for 84; the tests and the code comments say 85.

Ghost notes: the drums keep moving between the main strokes. On hand percussion the hand fills the gaps with quiet strokes; on a drum kit the snare and hi-hat get soft taps. The main strokes stand out clearly, and in straight songs the ghosts stay on the grid.

The Groove card has three controls for the drums of the whole song: ghost notes (none to dense), swing (straight to 75 %) and the snare (up to 30 ms earlier or later). Swing moves the ghosts and the hi-hat with the main beats, and also the bass and the melodies that play on the grid. The patterns are not rewritten, and "As written" brings the old playing back. "None" adds nothing and only rests the soft snare taps of a recorded drummer; hand-drum rhythms and beats you programmed stay whole.

You can also type it: "add ghost notes", "ghost notes 40%", "turn off ghost notes", "swing on ghost notes and hi-hat", "laid back snare", "the snare is too late", in English or Russian.

In MIDI and DAWproject files the ghosts have low velocities, so they stay quiet in other programs. New songs with live or hand drums get ghosts by style; drum machine styles get none unless you ask. Older songs play as before.

Known limits: the loudness of the ghosts has no control of its own, and on the studio kit they are rather quiet.

- **Checked independently** on 105 songs; the check found eleven faults, all repaired. Straight parts with ghosts later than 18 ms: 37 of 397 -> 5 of 405. Ghosts less than 6 dB under the accent, kits inside the app: 805 of 10,086 -> 182 of 10,048.
- **Empty sixteenths** on hand percussion: frame drum 35-45 % -> 4-11 %, darbuka 42-52 % -> 0-2 %, cajon 43-46 % -> 1-2 %, congas 8-52 % -> 0-10 %.
- **Saved songs** play identically: 44 songs of the base version have the same notes, performance and MIDI bytes.
- **Not done:** no control for the loudness of the ghosts; "more swing in the verse" of a song with a swing of its own is mostly overridden by it; on the studio kit inside the app the ghosts are about 25 dB under the accents.
- Nobody has listened to it; levels come from the offline renderer.

### 84 · The Mixer's details stopped the app (24 December)

- On the iPhone, Mixer › a track's menu › "Details…": the menu closed, the details never came and the app did not answer for minutes
  (iOS 26 simulator, both tries of `testPhoneMixerRowsUnsoloAllAndChannelDetails`). In no released build: the case still opened the details on
  23 December (after about 14 s on the same slow machines); the only change to that view since then gave its two lists their names with
  `LabeledContent`, in a popover that had a minimum and an ideal width.
- Repair: plain rows (`detailRow`) and one width of 300 pt. The cause is inferred from that comparison, not read from a stack.
- `watch_busy_app.sh` now also takes a stack when the test's log says that the app does not answer; it only noticed a busy core before.
- The levels of a "track in a minute" now come in the simulator with a shorter measurement for the tests (`--levels-short`). The full
  measurement has never finished there; on Linux it takes 6 to 10 s a track.

## 84 · The composer fits the stack of a background thread
The domain suite died with signal 11 on a Mac and passed on Linux. A thread that is not the main one has 512 KB of stack on iOS and macOS, on
Linux 8 MB. A debug build needed up to 448 KB for one request and more than 512 KB for "Whole song"; Linux with `ulimit -s 512` died too.
- The optimised build that goes on a phone was measured on Linux: 176 KB for a request, 240 KB for "Whole song", no growth with the length of the
  words. So this was no crash of the released app as far as measured; it was not measured on a phone.
- Three functions held most of it: the instrument table written as one literal (202 KB, now in groups of eight), `ClaudeBacking.written` (204 KB,
  now 101 KB with its steps as local functions in the same order) and `WholeSongPipeline.perform` (69 KB, a function for each step now).
- A request now needs about 304 to 336 KB in a debug build, "Whole song" 432 to 464 KB.
- That was not enough: with 480 KB all three Linux machines still died, because a test needs 55 to 90 KB of its own. `Project.validate` (54 KB, now
  ten groups in the same order), `WholeSongBuilder.draft`, the word matchers of the instruments and more steps of `written` are split too. A request
  needs about 240 KB now, "Whole song" 352 KB, and the four classes that died pass with 430 KB. 1,945 request texts read as before, word by word.
- `domain-linux.yml` runs the suite with 480 KB, so Linux finds the next one.
- iPad Air on its side: `testFloatingBarsDoNotCover` swiped from the middle of the scroll view, and the hint rail lay there and kept the swipe.
  It drags from the middle of the window now (a first repair still met the tool rail on its side). The grid did not move in the recording of either attempt; no bar covered the last track.

## 84 · A punch-in joins the takes it was sung over
- Found by `testPunchInAddsATakeToTheGroup` on a slow machine, and a fault of the app since build 60: the pass joined the group of takes only when the
  recording had begun no later than the group. The run-up is one bar, so a punch into bar 6 of an eight-bar group, or into bar 2 when the song had no
  time for the whole run-up, made a second group, and the old and the new pass sounded at once.
- `AudioComp.joinPunch` puts the pass into the group it touches wherever the file began. The group grows when the range is longer, another group under
  the range is silent there, and a full group lets go of a take that is not heard. `Build84PunchTests`.
- An independent look at that repair found seven more faults of punched and looped takes, each shown by a probe before it was repaired:
  - A double (of either kind) of a pass that began after its group asked for sound from before the file. The engine refused every recorded track then,
    and an export failed. The double begins with the pass now. New with the repair above; in no released build.
  - A punch stopped early, or by a spoken "stop", silenced the old take up to the end of the range. It goes on where the new one ends.
  - A punch or loop take into a full group (32) could throw away the take the double plays. The song was refused then and the new recording deleted.
    A take the double plays counts as heard.
  - Loop takes over bars that only partly match a group, or over ordinary clips, sounded together with them. Now they are alone there. The clips that lay in the
    bars stay as older takes, also one that ends its latency before the bar line; so do those under a punch.
  - A take chosen, or suggested by "Suggest the steadiest phrases", in bars that another group plays sounded twice. A chosen or suggested one is
    heard alone.
  - "Second take" as the double took a take of the first group, also when later takes had silenced it. It takes one of the group that is heard.
  - "Delete unused takes" was refused while the double played one of them. It is not counted as unused.
- The rules live in the domain now (`AudioComp.joinPunch`, `newPunch`, `joinLoop`, `adopt`, `hush`, `carve`, `letGo`, `secondTake`), with tests; the screens were type-checked, not tried.
- Not repaired: takes that are already in two overlapping groups in a saved song stay so; Undo or silence one of them.
- `testPresetRoomAndTuneOnTheTrack`: one short drag of the test ended at 36 and 38 % instead of 50 on a slow machine. The case tries again and takes
  45 to 55. Why the drag falls short is not known; on a phone it was not seen or looked for.

## 84 · "A · Dry" and the vocal presets on a plain recorded track
- Found by `testCompare`: on a recorded track that never had a chain, a double or another part of the newer format, "A · Dry" played nothing, holding a
  preset's tile played nothing, and the two sides were never matched in loudness. The preview was the first to use the newer format and kept the old
  version number, so it was refused without a word. Since build 60. `Session.holdPreview` and the comparison set the number now.
- The test could not have passed either: it looked for a text inside a text. It looks for the text now, and then plays A.
- `testSnapAndSpeed`: the simulator's drag has two points; the knob followed to 90 % and settled at 63 %. The case drags again when it falls short.
  Same open question as for the Room slider above.

### 84 · Interface cases of machine 3 on the released commit

74 cases ran, five failed, one of them passed on its second try (the bars following the playhead). None of the four others is a defect of the app:
- "Stop preview" in the Assistant is silence since 84 (see above); the case still expected the song. Two cases now: Cancel gives the running song back, Stop is silence.
- The bass and melody case gave a look at the screen five seconds; while the song plays that machine takes up to 20.
- The stand-in for speech was over before the first look. `--speech-slowly` gives it three seconds a word.
- The audit of the text size called "Cancel" and "On this iPhone" partially unsupported, each in one try. Texts of fixed size still fail, and the card is measured at two sizes.

Machine 5: 69 cases ran, three failed, two of them passed on their second try. The third, an empty song without audio, tapped the first bar while it stood behind the position slider; it scrolls the bar clear of the tools now. The privacy links in Settings are scrolled to instead of expected at once.

Machine 2: 69 cases, all passed. Machine 1: 68 cases passed; the tour of the Tape's panels in two languages was cut off by the ten-minute limit at its last screen, with nothing failed before. It is one case for each language now.

The next run (51648475567, the same app with the tests repaired). Domain suite on macOS and on Linux, the release archive and the iPad Air passed. Machine 1 passed all of its 70 cases. Machines 3, 4 and 5 ran 69 each; four failed, and none of the four shows a fault of the app. Machines 2 and 6, the captures and the iPad Pro got no machine:

- Claude's consent switches: the way down to the privacy links, new in this run, left the first switch under the sheet's bar. The tap met the status bar and the list went back to its top.
- "Sound for new songs": the list makes its rows as they come near, and the second row was expected while the first stood at the very bottom.
- The comparison of the grid with the feel was never seen: the simulator did not start the app for the first minute after its boot, both tries fell into it. The groups wait for a quiet moment first.
- The Tape's screens: with the ring in sight and all four heads turning, a look at the big button took minutes. The sound is not the reason (Shimmer takes 11 % of one core unoptimised, 1 % optimised, measured on Linux), and nothing but the ring is drawn again while a tape plays. The simulator could not draw the ring sixty times a second on three cores and answer as well. The tests draw it fifteen times a second on every machine now, and there is one case for each language. How the ring runs on a phone at the full rate has not been measured.

The third run (51672965015, the same app). Machine 6 ran 69 cases of build 84 for the first time; two failed on both tries:

- `testMelodyExpression`: after "Flat" the key's chip stood behind the sheet's own bar, where it still counts as hittable, and the tap landed on the
  bar. A fault of the case; its `reveal` asks for the chip below the bar now.
- `testHostOnlyTransport`: the switch was on, but the line about the test's own guest kept its old words. The screen read them from an object that is
  not observed. The same was true of what a guest reads: "weak connection", "catching up…" and "audio on host's device" could come late, or stay
  after their time, until something else redrew the strip or the panel. Since build 61. `RoomController.followConnection` looks once a second and
  tells the screens what changed. This is a change of the app after the file of build 84 was made; it ships with 85. Not tried between two phones.

Machine 5 (69 cases), machine 4 (69) and both iPads passed. Machine 3 says nothing about the app: its simulator could not draw. Apple's renderer
closed the app a few seconds after every launch ("renderbox: precondition failure: unable to create index buffer", in all 23 launches its device
log holds), and none of its cases passed; the run before had passed 68 of the same 69. `scripts/ci/simulator_draws.sh` looks before the cases start whether
the app stays open, restarts the simulator once, and gives the machine up at once if that does not help.

Machines 1 and 2 passed all of their cases. The captures got no machine. The AU host check ran into its 45 minutes twice: the check takes a second,
but the shared package was compiled as one module on one core, 21 minutes on a good machine. It is compiled file by file on all cores now.

## 85 · «…» on the Grid could close the app (25 December)

The run on `555e79d7` passed everything but machine 3 and the captures, both faults of the cases. One case of machine 2 passed only on its second
try, and that first failure was real: the app closed 0.3 s after a tap on «…» (Xcode 26.3, iOS 26.2 simulator, 6 s after launch). UIKit's message:
"_UIMagicMorphAnimation.swift:140: Fatal error: Attempting to morph a view that is not in the view hierarchy!". Seen once in two whole runs; other
cases open the same menu many times. The code is the same in build 84.

The menu had its glass around it, a glass identity, and shared a `GlassEffectContainer` with rows that come and go (the hint, the chord entry). Why
its view was gone is not known: hints are off in that case, so no row came or went. WebKit reports the same message on iOS 26 (bug 301012). «…» has
no glass around it, no identity and no container now; its glass lies behind it. The rail and the tools have a container each.

The same danger elsewhere, from reading, none of it seen to crash. A menu's action runs while the menu still closes into its button:

- Repeat of picked bars took away the bar it stands on. The bars are let go 0.6 s later (`Luz.afterMenu`), and that bar's glass lies behind it.
- The two items of a hint's menu, and "Unpin from quick bar", wait the same way.
- "Delete chord" took «…» out of the editor's toolbar as it closed. The button stays until the editor is gone, and the iPad's column waits for the menu.
- The song's slider stood in the console's container and came back into it just as Perform closed into the transport, on the iPhone and the iPad.
  It stands outside now, as the other rows that come and go.

Found on the way, on the iPad only (a window of 1,000 pt or more, since build 61): the column beside the Grid kept the first chord's symbol, notes and
length when another chord was tapped, and Apply wrote them over the second one. A synth's patch in the Mixer's column could move to the next track the
same way. Each item has a panel of its own now (`LuzPanelItem`); `testInspectorColumn` taps a second chord and applies it unchanged.

With large type the whole "Studio tools" panel opens the menu, not only its words.

`Build85ToolsMenuUITests` opens the menu right after launches and again and again, and uses the menus that take their own button away. The cases ran on
the old code first, to learn whether they can show the crash at all. They passed there too: they guard the menus and prove nothing about the crash,
which was seen once and whose cause is not known.

`sheetBand()` asked a closing sheet's bar for its frame and failed the case when the bar was gone; it takes a snapshot that may fail instead.

## 85 · "Keep what I played" after a pause (25 December)

Found on the slow Intel machines, true on every phone, also in build 84: the button takes the last pass, and measured it back from the tap. After a
pause longer than the part (8 seconds for four bars at 120 BPM, 2 for one bar) it was lit and did nothing, without a word. The pass ends with the last
key played now, as long as the five minutes last for which the keys are kept.

## 85 · In a room the studio jumped under the finger (25 December)

"Bot is editing bars 9–12" and "Bot: 96 BPM" stood above the header: the whole studio moved down for three or four seconds and jumped back. In a
recording of the Intel run a tap on the room's strip came at that moment and opened the song's overview below it. Both hang under the header like a
toast now, on iPhone and iPad, take no taps and move nothing (`RoomHint`). Notices with a button (a conflict, an edit kept in Versions) still stand
above the studio: they have to be reached, and some of them leave by themselves too.

## 85 · Sliders stay where the finger left them (25 December)

Since iOS 26 a slider keeps its momentum (WWDC 2025, session 284: sliders "now preserve momentum and stretch when they are moved"). `SliderHold` of
build 84 waited for the system's last value, and that is the value where the momentum ends. On a slow Intel machine the finger left at 0.99, the
slider said 0.81 half a second later and 0.65 after another 0.7; one value came 23 seconds late. In a busy app it goes back to places the finger has
long passed (`--busy-sliders`: a drag to 0.9 ended at 0.31, one to 0.1 at 0.58). UIKit's own `UISlider`, which nobody wrote into, missed 4 of 6 drags
too. There is no public switch for the momentum.

Two repairs that listened to the system and to the finger at once were tried first. The first missed on the simulator, the second was taken apart by an
independent review: every order of the two voices needed a rule of its own, and each rule opened another gap.

`SteadySlider` still draws the system's slider, and VoiceOver steps it. The finger is read by a layer of our own over it (`SliderTouch`):

- It takes the knob where it stands, a finger's width around it, and from the first movement along the slider nothing takes the knob away.
- The value is always the finger's place. It counts once, when the finger leaves, and nothing moves after that.
- A tap does nothing. A finger that goes up or down first scrolls the list or moves the sheet. The rest of the slider scrolls too.
- A finger that only rests on the knob holds nothing: the song goes on, and the drag starts from where the knob is then.
- What is gone: the knob no longer turns into a glass lens under the finger. The system draws that only for its own touches.

`Build84PlayerUITests` drags from end to end in a held-up app and in a quiet one. The mixer's faders and knobs have gestures of
their own and were never concerned. Every other slider is a `SteadySlider` too (EQ, the Tape, the mixer for large type, Delay in Perform,
Practice, Settings), and `audit_presentation.py` lets a plain `Slider` stand only where VoiceOver meets it in place of a knob.

A drag is one Undo step of its own: it closes the step before it and its own. Level and pan in a recorded track's sheet and the bass gate used
to add one for every movement of the finger.

A second review of three readers found six more things, all put right before the first full run: a knob pushed against its end wrote the value
again (an empty Undo step, Redo gone, a master at silence raised to -24 dB); in the mixer for large type a track that went away under the finger
could stop the app; a time that grew by a digit beside the slider moved the knob; the menus of a stem's row and of the EQ gain opened under a
resting finger (the stem's menu hangs on its heading now, the EQ keeps its button "Assign a MIDI knob"); a rolling double tap on the Tape was
taken for a drag; and a drag after a MIDI knob joined its Undo step.

Found by the same review: in "Doubling" a slider pulled to 0 and up again turned the recorded second take into the artificial copy.

## 85 · Words read wrongly (25 December)

Requests the app was known to misread, each with a test in `Build85WordsTests`:

- **Beats a minute.** The composer, the track builder and the song forms had a list of tempo words each. They share one now (`MusicStyleProfile.perMinute`):
  «92 удара в минуту», «104 удара/мин», «в минуту 92 удара», "96 beats per minute", with any ending ("beats per minutes", «90 бпме»). A plain idea already took
  «92 удара в минуту»; the chillhop and ambient forms played 90 or 64 instead, and a workout replaced it with 128. A tempo outside 40–240 is refused as before.
- **A song that holds something back.** «Сделай песню без барабанов до припева» and "a song without drums before the chorus" open the composer.
- **A cover.** «Кавер на Hallelujah» and "a jazz cover of Metallica" ask for a new song; a title has a capital or quotes. The app doesn't know the melody.
- **A loop of a style.** "A 32 bar loop of deep house", "a 32 bar deep house loop" and «сделай луп в стиле хаус» (with a verb) are new music.
- **«До» as "to".** «От мажора до минора» named C minor. It names no key now.

The first version of the last four looked for single words and broke more than it repaired: "a cover of the Chorus" and «луп хаус вместо припева» became new
songs. Now each pattern has to fit the whole request, from the first word to the last (`AssistantRequest.plainNewSong`); anything else is read as in build 84.
Of 4,078 requests written by seven independent checks, compared with the code of build 84 as released (`2efbd9a4`), 131 are read rightly that build 84
misread, and 13 the other way: eleven are «сделай песню без … до …» itself, which can mean the open song too, and two name «до мажора» in a sentence
that makes no sense.

Left alone: a title without a capital («кавер на кукушку»), a number before the key without a comma ("drum and bass 174 G minor"), «сделай песню без барабанов»,
«сделай трек без барабанов до припева» and "make a deep house loop" without a length.
