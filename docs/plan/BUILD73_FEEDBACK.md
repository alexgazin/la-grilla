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

## Not done
- Per-part instruments in the plan itself (the schema still has one instrument per track); `IntroLead` covers the case
  musicians ask for, an instrument for the opening part.
- Real recorded palm-mute and power-chord samples: the riff is written with note lengths and velocities, played by the
  overdrive guitar's own samples.
