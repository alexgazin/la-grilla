#ifndef GRILLA_KERNEL_H
#define GRILLA_KERNEL_H
#include <stdint.h>
#include "GrillaMIDI.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct LGKernel LGKernel;
typedef struct LGSampleBank LGSampleBank;
typedef struct {int32_t pitch,offset,frames,loopStart;} LGSampleZone;
// Preparation and release are control-thread operations. Audio snapshots
// retain independent references to immutable sample banks.
LGSampleBank *lg_sample_create(int32_t rate,const LGSampleZone *zones,int32_t zoneCount,const int16_t *pcm,int32_t frameCount);
LGSampleBank *lg_sample_create_with_release(int32_t rate,const LGSampleZone *zones,int32_t zoneCount,const int16_t *pcm,int32_t frameCount,int32_t ringsOut);
// I34: a pad bank of 2…4 one-shot layers (zone i has pitch i, no loop); mode 0 picks a layer by an
// equal velocity split (soft → hard), mode 1 plays them in turn (round robin).
LGSampleBank *lg_sample_create_layers(int32_t rate,const LGSampleZone *zones,int32_t zoneCount,const int16_t *pcm,int32_t frameCount,int32_t mode);
// 58 · LGS2: a melodic bank with velocity layers and variants (recorded piano v2, steel guitar).
// Zones are sorted strictly by (pitch, velocityTop, variant): pitch 0…127, velocityTop 1…127, and
// the variants of one (pitch, velocityTop) are 0, 1, 2… without gaps (at most 16). The distinct
// velocityTop values are the layers (at most 8; the highest must be 127). A hit plays the first
// layer whose velocityTop is not below its velocity, the nearest pitch within that layer (each
// layer has its own nearest[128]; a tie takes the lower zone; 59: a layer with no zone within 3
// semitones borrows the nearest layer's zone that has one) and variant = seed % that zone's
// variant count, where the seed is the per-hit seed of lg_track_feel (track identity, tick +
// seedOrigin, pitch). offset, frames and loopStart mean what they mean in LGSampleZone (frames
// 32…rate·8; a loop needs frames ≥ 1025 and loopStart ≤ frames − 1024). Up to 384 zones and
// 8 000 000 frames; flags bit 0 = rings out after note-off (as lg_sample_create_with_release,
// no loops then), other bits must be 0. The bank is copied; zone selection on the audio thread
// reads fixed tables and never allocates. The LGS1 path and its limits are unchanged. Returns
// NULL when invalid; release with lg_sample_release.
typedef struct {int32_t pitch,velocityTop,variant,offset,frames,loopStart;} LGSampleZone2;
LGSampleBank *lg_sample_create_v2(int32_t rate,const LGSampleZone2 *zones,int32_t count,const int16_t *pcm,int32_t frames,int32_t flags);
// 59 · LGS3: a bank allocated by the kernel, filled in place, sealed before use.
// lg_sample_alloc_v3 checks the zone table and returns an unsealed bank plus a writable int16 PCM
// buffer of `residentFrames` frames (× 2 samples, interleaved L R, with LG_V3_STEREO), zeroed, in
// *pcm; the caller decodes straight into it (no intermediate copies), then calls lg_sample_seal,
// which checks a streamed bank's stream covers its zones and builds the selection tables. lg_submit_*
// refuse an unsealed bank; a sealed bank is immutable (every older creator returns a sealed bank).
// Zones are sorted like LGSampleZone2 by (pitch, velocityTop, variant) within each kind (0 note,
// 1 release sample played at note-off); the kinds may interleave in the table; each kind's hardest
// layer must be 127. offset/residentFrames index the resident PCM (in frames); frames is the zone's
// full length (32…rate·60; more than residentFrames only for a streamed zone, at least 64 resident,
// never looped); fileOffset is the byte of the zone's frame 0 in the stream attached with
// lg_sample_attach_stream (GrillaStream.h; the resident head is a copy of its first frames);
// loopStart/loopEnd are frames of the zone (loopStart 0 = no loop, loopEnd 0 = the zone end; a loop
// needs loopEnd ≥ 1025 and loopStart ≤ loopEnd − 1024 and plays up to loopEnd); tuneCents (±2400) is
// added to the zone's pitch and gainDB (±12) to its level at trigger. Up to 4096 zones, 16 layers per
// kind, 16 variants, 16 000 000 resident frames, rate 8…96 kHz. Flags: RINGS_OUT as LGS2 bit 0,
// HERMITE 4-point interpolation (else the LGS2 linear read: a mono bank without tune, gain or flags
// plays bit-identically to the same LGS2 bank), KIT (pitch = pad 0…15; a pad never falls back to a
// neighbouring pad — a pad the kit lacks plays its built-in sound — and a layer a pad lacks borrows
// the nearest layer of the same pad; a choked kit pad fades over 5 ms), STREAMED (zones may be longer
// than resident), STEREO (2 interleaved channels: the mean of L and R plays on the mono track bus;
// 65: with lg_track_realism width > 0 the recorded side (L − R)/2 plays too, so the bank is heard in
// stereo at the loudness of the mean: L² + R² stays, the mono sum plays a little lower). Melodic layers follow the LGS2 rule: a layer with no zone within 3 semitones borrows the
// nearest layer's zone that has one. Release zones play at note-off (sequenced note end, live
// note-off, the start of a feel release) at the note's pitch and velocity layer, at releaseGainDB
// (lg_track_expression), scaled by min(1, held / 0.3 s). Control thread only; release with
// lg_sample_release (the last reference may be dropped on the stream reader thread).
typedef struct { int32_t pitch, velocityTop, variant, kind, offset, frames, residentFrames, loopStart, loopEnd;
                 float tuneCents, gainDB; int64_t fileOffset; } LGSampleZone3;
enum { LG_V3_RINGS_OUT = 1, LG_V3_HERMITE = 2, LG_V3_KIT = 4, LG_V3_STREAMED = 8, LG_V3_STEREO = 16 };
enum { LG_ZONE_NOTE = 0, LG_ZONE_RELEASE = 1 };
LGSampleBank *lg_sample_alloc_v3(int32_t rate, const LGSampleZone3 *zones, int32_t count, int32_t residentFrames,
                                 int32_t flags, int16_t **pcm);
// Validates and builds tables; returns 1 when the bank may be submitted.
int lg_sample_seal(LGSampleBank *bank);
// Bytes of PCM and tables the bank keeps in memory (resident PCM for a streamed bank); 0 for NULL.
// For the instrument memory budget (InstrumentBankCache).
int64_t lg_sample_bytes(const LGSampleBank *bank);
void lg_sample_release(LGSampleBank *bank);
int lg_sha256(const uint8_t *data, int32_t count, char *hex);
typedef struct { int32_t tick, duration, pitch, velocity, track, pad, instrument; } LGNote;
typedef struct {float gainDB,pan;int32_t audible;} LGTrackMix;
// identity is stable, nonzero and unique within a project; presetVersion is
// legacy 1, Classic 2, Warm 3 or Bright 4 (persisted with schema 11),
// instrument is harmony/drums/bass/melody (0...3), midiChannel is 0...15.
typedef struct {LGTrackMix mix;int32_t presetVersion,instrument,midiChannel;uint64_t identity;} LGProjectTrack;
typedef struct { uint64_t frame; int32_t epoch,kind,track,a,b,token; float value; } LGPerformanceEvent;
typedef struct {
    uint64_t epoch,callbacks,comparedCallbacks;
    uint64_t maxExcessNanoseconds,maxIntervalNanoseconds,baselineBufferNanoseconds;
    uint64_t nonIncreasingTimestamps,clockRateChanges;
    uint32_t baselineFrames,inheritedAnchor;
} LGOutputTiming;
LGKernel *lg_create(double sampleRate);
void lg_destroy(LGKernel *k);
int lg_submit(LGKernel *k, const LGNote *notes, int count, double bpm, int start, int end, int loop, int revision);
// A live arrangement transaction. Notes, mixer, presets and FX are adopted at
// the same musical boundary. layoutToken must change when ordered track IDs
// change; this releases old-index live MIDI/sustain and crossfades in stereo.
// Publication has one serialized control-thread owner. A seek or stopped
// transport adopts immediately; playback keeps its tick and sample clock.
int lg_submit_project(LGKernel *k,const LGNote *notes,int count,double bpm,int start,int end,int loop,int revision,uint64_t layoutToken,const LGProjectTrack *tracks,int trackCount,float masterDB,float filter,float delayWet);
// Routes are fixed-size arrays of 8 track and 16 pad bank handles (or NULL).
int lg_submit_project_samples(LGKernel *k,const LGNote *notes,int count,double bpm,int start,int end,int loop,int revision,uint64_t layoutToken,const LGProjectTrack *tracks,int trackCount,float masterDB,float filter,float delayWet,LGSampleBank *const *instruments,LGSampleBank *const *pads);
int lg_submit_samples(LGKernel *k,const LGNote *notes,int count,double bpm,int start,int end,int loop,int revision,LGSampleBank *const *instruments,LGSampleBank *const *pads);
// On the serialized publication/control thread, copy up to three slot revision
// IDs. Retain routing metadata for these generations until the next publication;
// a concurrent audio handover cannot hide its generation from this bounded set.
int lg_snapshot_generations(LGKernel *k,int32_t *revisions,int capacity);
// 4 bands for each of 8 tracks followed by the master. 0 bypass, 1 peak,
 // 2 low shelf, 3 high shelf, 4 high pass, 5 low pass.
typedef struct {int32_t kind;float frequency,gainDB,q;} LGEQBand;
int lg_submit_project_eq(LGKernel*,const LGNote*,int,double,int,int,int,int,uint64_t,const LGProjectTrack*,int,float,float,float,LGSampleBank *const *,LGSampleBank *const *,const LGEQBand*);
int lg_submit_samples_eq(LGKernel*,const LGNote*,int,double,int,int,int,int,LGSampleBank *const *,LGSampleBank *const *,const LGEQBand*);
int lg_mix_revision_eq(LGKernel*,const LGTrackMix*,int,float,float,float,int,const LGEQBand*);
double lg_eq_response(const LGEQBand*,double rate,double frequency);
void lg_countin(LGKernel *k, int frames);
int lg_countremaining(LGKernel *k);
void lg_play(LGKernel *k, int play);
void lg_restart(LGKernel *k);
void lg_seek(LGKernel *k, int tick);
int lg_pad(LGKernel *k, int pad, int velocity);
// I3 note repeat: while set, the pad retriggers on the transport grid every
// stepTicks (120, 160, 240, 320 or 480) after the current tick; with the
// transport stopped it free-runs at the current tempo. pad -1 stops.
int lg_pad_repeat(LGKernel *k, int pad, int stepTicks, int velocity);
// I82: send MIDI clock (24 PPQN) with Start/Continue (+ Song Position) and
// Stop to the selected MIDI output, sample-timed with the transport.
void lg_midi_clock_out(LGKernel *k, int enabled);
// I36: master filter sweeps over tick ranges (up to 32, sorted, no overlap):
// the filter moves linearly from `from` to `to` (-1 low-pass ... 0 open ... 1
// high-pass) while the transport is inside a ramp, then returns to the mixer
// value. count 0 removes them (bit-identical to never setting any).
typedef struct { int32_t start, end; float from, to; } LGFilterRamp;
// I55: a subtractive synth for a melodic track's built-in voices (imported
// instruments keep their samples): wave 0 saw, 1 square, 2 triangle
// (band-limited), resonant low-pass (cutoff 0...1 = 80 Hz...16 kHz,
// resonance 0...0.9) and an ADSR envelope in seconds. NULL turns it off.
typedef struct { int32_t wave; float cutoff, resonance, attack, decay, sustain, release; } LGSynthPatch;
int lg_synth(LGKernel *k, int track, const LGSynthPatch *patch);
/// Beat machine: seconds an overlapping note slides on a sampled melodic track (0 = no slide).
int lg_glide(LGKernel *k, int track, float seconds);
// I54: MPE — with it on, pitch bend on MIDI channels 2…16 bends only that channel's note by up to
// ±48 semitones and channel pressure shapes its loudness; channel 1 and MPE off bend ±2.
void lg_mpe(LGKernel *k, int enabled);
int lg_filter_automation(LGKernel *k, const LGFilterRamp *ramps, int count);
// I37: one automation lane of a track — parameter 0 is level in dB (−60…+6), 1 is pan (−1…1);
// up to 64 points with strictly increasing ticks, linear between them, held outside. 0 clears.
// While playing, the lane reads over the mixer value; a muted track stays silent.
typedef struct { int32_t tick; float value; } LGAutomationPoint;
int lg_track_automation(LGKernel *k, int track, int parameter, const LGAutomationPoint *points, int count);
// I16: live pitch bend (-12...+12 semitones) and modulation (0...1 = vibrato
// up to ±0.5 semitone at 5.5 Hz) for the voices of the track with `identity`.
// Zero for both leaves every voice bit-identical.
void lg_pitch_bend(LGKernel *k, uint64_t identity, float semitones, float modulation);
// I15 live arpeggiator for the track with `identity`: up to 16 held pitches
// (in the order played), stepTicks 120/160/240/320/480, mode 0 up, 1 down,
// 2 up-down, 3 as played, over 1...3 octaves. The first note sounds at once;
// later notes follow the transport grid (free-running when stopped). Updating
// the held notes keeps the timing; count 0 stops.
int lg_arp(LGKernel *k, uint64_t identity, const int32_t *pitches, int count, int stepTicks, int mode, int octaves, int velocity);
// I29: custom arpeggio pattern for mode 4 — each step is a held-note index (0…15) + 16 × octave
// (0…2), or −1 for a rest; 1…16 steps (0 clears). Returns 0 on invalid steps.
int lg_arp_pattern(LGKernel *k, const int32_t *steps, int count);
// 55: share of each arpeggio step that sounds, 0.1…1 (default 0.8). Mode 5 plays the held notes in a
// random order; step 960 (a quarter note) is accepted alongside 480/320/240/160/120.
int lg_arp_gate(LGKernel *k, float gate);
void lg_preview(LGKernel *k, int pitch);
void lg_note_preview(LGKernel *k, int pitch, int track, int instrument);
// Resolve a stable LGProjectTrack identity after audio-boundary adoption.
// Deleted/absent tracks are ignored rather than playing through a reused index.
int lg_note_preview_track(LGKernel *k,int pitch,uint64_t identity);
void lg_mix(LGKernel *k, int track, float db, float pan, int audible);
// Publish a complete mixer transaction; the audio callback adopts it once at a
// buffer boundary. Individual setters remain available for paused/offline setup.
int lg_mix_snapshot(LGKernel *k,const LGTrackMix *tracks,int count,float masterDB,float filter,float delayWet);
// Stage a mixer update for an exact lg_submit[_project] musical generation.
// Future-generation updates wait; stale-generation updates are discarded.
int lg_mix_snapshot_for_revision(LGKernel *k,const LGTrackMix *tracks,int count,float masterDB,float filter,float delayWet,int revision);
uint64_t lg_mix_revision(LGKernel *k);
int lg_preset_version(LGKernel *k,int track,int version);
void lg_master(LGKernel *k, float db);
void lg_effects(LGKernel *k, float filter, float delayWet);
void lg_panic(LGKernel *k);
/// 0 = refused (no such part, or a limit over the longest song at the slowest tempo); nothing starts then.
int lg_perform_begin(LGKernel *k, int token, int epoch, int recording, uint64_t limitFrames);
int lg_perform_replay_submit(LGKernel *k, const LGPerformanceEvent *events, int count, uint64_t durationFrames, int epoch);
uint64_t lg_perform_queue(LGKernel *k, int kind, float value, int start, int end, int token);
uint64_t lg_perform_ack(LGKernel *k);
int lg_perform_pop(LGKernel *k, LGPerformanceEvent *events, int capacity);
void lg_perform_record_stop(LGKernel *k);
int lg_perform_mode(LGKernel *k);
int lg_perform_recording(LGKernel *k);
int lg_perform_epoch(LGKernel *k);
int lg_perform_active_token(LGKernel *k);
int lg_perform_pending_token(LGKernel *k);
int lg_perform_repeat(LGKernel *k);
int lg_perform_error(LGKernel *k);
int lg_perform_warning(LGKernel *k);
uint64_t lg_perform_clock(LGKernel *k);
uint64_t lg_perform_duration(LGKernel *k);
void lg_perform_finalize_paused(LGKernel *k);
float lg_gain_target(LGKernel *k, int track);
float lg_pan_target(LGKernel *k, int track);
float lg_filter_target(LGKernel *k);
float lg_delay_target(LGKernel *k);
void lg_tail_on_end(LGKernel *k, int enabled);
void lg_metronome(LGKernel *k, int enabled);
// I10: metronome level (-24...+6 dB), downbeat accent (0/1) and sound
// (0 beep, 1 high, 2 low). The defaults (0, 1, 0) are the original click.
// Applies to the count-in too. Returns 0 for invalid values.
int lg_metronome_config(LGKernel *k, float gainDB, int accent, int sound);
// Ideas I5, I56, I57, I59: per-track choke groups (0 = none; pads in the same
// group silence each other), sidechain ducking from the kick pad (0...12 dB),
// saturation drive (0...1) and bit depth (0 off, else 4...16); a master
// look-ahead limiter (ceiling -12...0 dBFS). All-zero tracks and a disabled
// limiter leave the output bit-identical. Index order follows the project
// tracks; values are adopted at the next sample. Returns 0 if invalid.
// reverbSend (0...1, I58) feeds a shared room reverb returned to the master.
typedef struct { int32_t choke[16]; float sidechainDB, drive; int32_t crushBits; float reverbSend; } LGTrackDynamics;
int lg_dynamics(LGKernel *k, const LGTrackDynamics *tracks, int count, int limiter, float ceilingDB);
// I33: the space on the shared send — 0 the classic room (I58), 1 room, 2 hall, 3 plate, 4 spring:
// impulse responses generated on the device (≤ 2 s), partitioned FFT convolution, 512 frames late.
// The first use of a space prepares it on the calling (control) thread. Returns 0 if invalid.
int lg_space(LGKernel *k, int space);
// 58 · Per-track feel, index order following the project tracks (up to 8; tracks past `count`
// are all zero). Every field 0 = the classic behaviour of that stage:
// - releaseSeconds (0…4): a sampled melodic voice keeps sounding after note-off and decays over
//   this time (a smooth (1 + u)·e^−u curve: −6 dB 100 ms into a 0.6 s release, below −60 dB over
//   its last 8 %, −66 dB where the voice stops) instead of the 8 ms fade (piano 0.6, guitars
//   0.25). Banks that ring out are unchanged; a played-out one-shot zone ends its voice.
//   Voices in release (or fading) are stolen first, the quietest of them.
// - sameNoteFadeMs (0…500): a new hit of the same pitch (the same pad on a drum track) fades the
//   previous voice over this time (40) and retires any older one: at most 2 voices per
//   (track, pitch).
// - velocityCurve (0…4): gain = (velocity/100)^γ · 100/127 (γ 1.8 for LGS1 and synths, 1.2 for
//   LGS2), so velocity 100 is unchanged; 0 keeps the linear velocity/127.
// - velocityTone (0…1): depth of the per-voice one-pole low-pass that darkens soft notes. Its
//   cutoff sits 1 + 9·(velocity/127)² octaves above the note (above 120 Hz on pads); depth 1
//   gives that, smaller depths move it up; velocity 127 is open. Built-in v3/v4 kit pads keep
//   their own tone.
// - pitchCents (0…50), gainDB (0…6), toneSpread (0…0.5): per-hit spread ranges (±5 cents,
//   ±1.5 dB, ±0.10 of the tone cutoff), seeded by (identity, tick + seedOrigin, pitch); live
//   notes without a tick use a per-track counter. The tone spread needs velocityTone > 0.
// - loopReleaseSeconds (0…1): on the loop seam this track's voices release over this time
//   instead of the 3 ms silence() (0.15).
// - seedOrigin (≥ 0): ticks added to the seed so a range export hears the same spread as the song.
// - identity: the stable track identity in the seed (0 = the track index); live and export pass
//   the same value, so both hear the same spread.
// count 0 or all-zero tracks leave the output bit-identical to never calling it. Control thread;
// adopted at the next block, at once for all tracks. Returns 0 if invalid (non-finite, negative
// or out-of-range values, count > 8).
typedef struct { float releaseSeconds, sameNoteFadeMs, velocityCurve, velocityTone,
                 pitchCents, gainDB, toneSpread, loopReleaseSeconds; int32_t seedOrigin; uint64_t identity; } LGTrackFeel;
int lg_track_feel(LGKernel *k, const LGTrackFeel *tracks, int count);
// 59 · Per-track expression, index order following the project tracks (up to 8; tracks past
// `count` are all zero). Every field 0 = the classic behaviour, so count 0 or all-zero tracks
// leave the output bit-identical:
// - vibratoRateHz (0…12; 0 = 5.5 Hz), vibratoCents (0…200), vibratoDelaySeconds (0…4): a per-voice
//   vibrato LFO on melodic voices (rate ±3 % per voice and phase, seeded) ramping in over 0.25 s
//   after the delay; tremoloDB (0…6) its loudness wobble (same LFO);
// - mono (0/1): one voice at a time on the track (other voices fade over 10 ms);
// - legatoSeconds (0…0.2): with mono, a note that starts while the previous one still sounds, or
//   less than this after it ended, slurs: with portamentoSeconds (0…2) the sounding voice glides to
//   the new pitch (no new voice, no new attack); else it crossfades into the new voice over 40 ms
//   (equal power) and the new voice starts attackSkipSeconds (0…0.2) into its zone;
// - releaseGainDB (−60…12): level of release samples (LGS3 kind 1 zones) triggered at note-off;
// - chokeFadeMs (0…500): a choked pad (hats, lg_dynamics choke groups) fades over this time instead
//   of the 3 ms cut (LGS3 kit pads fade over 5 ms when it is 0).
// Control thread; adopted at the next block. Returns 0 if invalid.
typedef struct { float vibratoRateHz, vibratoCents, vibratoDelaySeconds, tremoloDB, legatoSeconds,
                 attackSkipSeconds, portamentoSeconds, releaseGainDB, chokeFadeMs; int32_t mono; } LGTrackExpression;
int lg_track_expression(LGKernel *k, const LGTrackExpression *tracks, int count);
// 65 · Per-track instrument realism, index order following the project tracks (up to 8; tracks
// past `count` are all zero). Every field 0 = the classic behaviour, so count 0 or all-zero tracks
// leave the output bit-identical (until 65 every track bus was mono and a stereo bank played as the
// mean of its channels). The stereo fields add a side signal (L−R)/2 to the track after its pan and
// take its energy from the centre (constant power): the track's energy over both channels, L² + R²,
// and so its loudness, stays what it was without them; the mono sum L+R plays at 1/√(1 + side²/mid²)
// of it (a voice's, the highs' for the ensemble). Off the centre the side turns the track's pan
// position (L = mid·panL + side·panR, R = mid·panR − side·panL), so this holds at any pan. The side
// follows the track's fader, equalizer, sidechain duck and performance repeat:
// - width (0…1): an LGS3 stereo bank keeps this share of its recorded side (1 = as recorded), mid
//   and side scaled together to the energy of the voice's mean (its zone's side energy and side–mid
//   correlation over the first 250 ms, measured at seal). A zone with sound in one channel only is a mono
//   recording (84): it has no side and plays in the centre at the same energy;
// - keySpread (−1…1): melodic sample voices sit across the stereo field by pitch, as a piano or a
//   harp is heard from the player's seat: the side is the voice × keySpread × clamp((64 − pitch) / 36,
//   −1, 1) (positive: low left, high right; negative: high left, as a string section from the hall),
//   a constant-power pan (mid and side × 1/√(1 + position²));
// - ensemble (0…1): a section's width, a decorrelated copy of the track (two allpasses, the lows
//   under 250 Hz kept in the centre) in the side at ensemble / √(1 + ensemble²) of the track, its
//   highs in the centre at 1/√(1 + ensemble²) (the lows and the room send keep their level);
// - borrow (0…4 semitones): a single-variant LGS3 note zone gets round robin from its neighbours:
//   about half the hits (seeded per hit as lg_track_feel) play the nearest zone of the same layer at
//   another pitch within this distance of the note, transposed to it and played at the level of the
//   note's own zone (RMS of the first 250 ms, within ±6 dB); an unlooped neighbour that would ring
//   less than 80% as long as the note's own zone, or whose brightness (RMS frequency of its first
//   250 ms, transposed to the note) is more than 300 cents from the own zone's, is never used.
//   Changes the mono sum;
// - damp (0…2 s): a melodic voice of a ringing bank (LG_V3_RINGS_OUT: guitars, basses, plucked strings)
//   that still sounds at its note-off fades over this time (the feel's release ramp) instead of ringing
//   its sample out, as a player's hand stops the string. Changes the mono sum.
// Control thread; adopted at the next block. Returns 0 if invalid (non-finite or out of range,
// count > 8).
typedef struct { float width, keySpread, ensemble, borrow, damp; } LGTrackRealism;
int lg_track_realism(LGKernel *k, const LGTrackRealism *tracks, int count);
// 59 · Per-note curves (bends and vibrato from the voice, drawn bends), keyed by (track, tick,
// pitch) of the final performed notes, strictly sorted by that key. A curve's points are
// points[first ..< first + count]: seconds from the note start (0…3600, not decreasing), cents
// (±2400) and gainDB (−60…12), linear between points, the first value before it and the last held
// after it (evaluated every 8 frames); its vibrato fields (rate 0…12, 0 = 5.5 Hz; cents 0…200;
// delay 0…4 s) override the track's when vibratoCents > 0. Staged like lg_mix_snapshot_for_revision:
// a table waits for the music snapshot whose revision equals `revision` (an older one is dropped)
// and voices already sounding pick up their curve when it is adopted; count 0 clears
// (bit-identical; a kernel never given curves allocates nothing, the first table allocates 2.8 MB
// on the calling thread). Up to 4096 curves and 65536 points. A note started mid-way offsets its
// curve time. Control thread. Returns 0 if invalid.
typedef struct { int32_t track, tick, pitch, first, count; float vibratoRateHz, vibratoCents, vibratoDelaySeconds; } LGNoteCurve;
typedef struct { float seconds, cents, gainDB; } LGCurvePoint;
int lg_note_curves(LGKernel *k, const LGNoteCurve *curves, int count, const LGCurvePoint *points, int pointCount, int revision);
// 58 · Voices sounding at the end of the last rendered block on a track (0…7), or on all buses
// for -1 (at most 64). A diagnostic for tests and the stress fixtures.
int lg_voices(LGKernel *k, int track);
// 58 · Master glue compressor on the mix bus, after the master EQ and ahead of the master fader
// and the limiter (the metronome is not compressed): a stereo-linked RMS detector (attack 20 ms,
// release 250 ms), 2:1 with a 6 dB soft knee against a threshold 3 dB under the mix's own slow
// loudness (attack 0.4 s, release 3 s, never under −60 dBFS), at most 4 dB of reduction, no
// make-up gain. The reduction follows the music rather than the song's level: about 2 dB off the
// reference mix, a quiet song as much as a loud one. Turning it off releases the reduction over
// 250 ms and then bypasses. 0 (the default) leaves the output bit-identical. Returns 0 if
// invalid. A master-only stage: stems leave it off.
int lg_glue(LGKernel *k, int enabled);
// I32: offline voice treatment of a mono sound in place (control thread) — preset 1 Podcast,
// 2 Vocal, 3 Warm: low cut and tone EQ, compressor, de-esser, peak kept under −1 dBFS.
int lg_voice_treat(float *samples, int frames, int rate, int preset);
// The stages on their own, for references: a peak-envelope compressor and a dynamic-shelf de-esser.
int lg_voice_compress(float *samples, int frames, int rate, float thresholdDB, float ratio, float attackMs, float releaseMs, float makeupDB);
int lg_voice_deess(float *samples, int frames, int rate, float frequency, float thresholdDB, float maxReductionDB);
// Frames of look-ahead delay the limiter adds while enabled (0 when off).
int lg_limiter_latency(LGKernel *k);
void lg_render(LGKernel *k, float *left, float *right, int frames);
void lg_render_midi(LGKernel *k,LGMIDIHub *hub,uint64_t hostTime,double hostTicksPerSecond,float *left,float *right,int frames);
// Serialized control owner: request a fresh measurement, adopted by the next
// valid host-timestamped output callback. The previous callback anchor survives
// epoch changes, so a first post-restart gap is included. Zero-host offline
// rendering is ignored. Wait until read.epoch matches the returned nonzero ID.
uint64_t lg_output_timing_begin(LGKernel *k);
// Bounded coherent read; returns 0 if busy/invalid and leaves *timing untouched.
// Excess is callback spacing minus the PREVIOUS callback's frame duration.
// baselineFrames/baselineBufferNanoseconds describe that initial expected span;
// inheritedAnchor indicates whether the epoch retained a prior real callback.
// These timestamp diagnostics do not prove physical output has no dropouts.
int lg_output_timing_read(LGKernel *k,LGOutputTiming *timing);
double lg_tick(LGKernel *k);
uint64_t lg_clock(LGKernel *k);
int lg_playing(LGKernel *k);
int lg_revision(LGKernel *k);
float lg_meter(LGKernel *k, int track);
/// U37 · How many times a pad (0…15) has sounded since the kernel started (wraps).
uint32_t lg_pad_hits(LGKernel *k, int pad);
// 54 · Audio tracks: recorded takes played from memory at song positions. Buffers are
// immutable and reference-counted (create and release on the control thread); a submit
// replaces every clip at once and the audio thread adopts it at the next block. Clips keep
// their recorded speed when the tempo changes.
typedef struct LGAudioBuffer LGAudioBuffer;
typedef struct { int32_t lane; double startTick, endTick, offsetSeconds; float gainDB, fadeInSeconds, fadeOutSeconds; } LGAudioClip;
LGAudioBuffer *lg_audio_create(const float *mono, int32_t frames, int32_t sampleRate);
void lg_audio_release(LGAudioBuffer *buffer);
int lg_audio_submit(LGKernel *k, const LGAudioClip *clips, LGAudioBuffer *const *buffers, int32_t count, const LGTrackMix *lanes, int32_t laneCount);
float lg_audio_meter(LGKernel *k, int lane);
// 60 · Audio tracks 2.0 (group K). Up to LG_MAX_AUDIO_LANES lanes and LG_MAX_AUDIO_CLIPS clips for
// lg_audio_submit as well (54 kept 4 and 128; a layout within those limits renders exactly as before).
// Each lane becomes a stereo strip: clips -> high-pass -> [live tune] -> [vocoder] -> 4-band EQ ->
// de-esser -> compressor -> saturation -> fader and pan, with post-fader, pre-pan sends to the shared
// room (lg_space) and a tempo delay (lg_send_delay). A lane whose LGAudioLane is zero except
// gain/pan/audible, with only LGAudioBuffer clips and zero 60 clip fields, no live tune, no vocoder and
// no monitored input, renders the 54 path bit-identically (lg_audio_submit maps here). Coefficients
// are designed on the control thread and published through a triple slot; the render thread never
// allocates, locks or does I/O.
// - Stages: highPassHz 0 (off) or 20...1000 (RBJ, Q 0.707); eq as lg_submit_project_eq's bands (the
//   58 four-band model, crossfaded over 8 ms on a change); de-esser at deessHz 1...16 kHz, threshold
//   -80...0 dB, at most deessMaxDB 0 (off)...24 (the voiceDeess law with a detector linked across both
//   channels); compressor with compRatio <= 1 (off) or 1...40, threshold -80...0 dB, attack 0.01...500
//   ms, release 1...5000 ms, soft knee 0...24 dB, makeup -24...24 dB (an RMS detector linked across
//   both channels, gain computed every 8 frames and interpolated); saturation 0...1 (tanh with
//   first-order anti-aliasing at 2x; 23 frames of delay the lane's clips read ahead of, so a saturated
//   lane stays aligned); sendRoom and sendDelay 0...1.
// - stereo 1: clips keep a stereo take's image and place a mono take with their pan (equal power);
//   the lane pan is a balance. stereo 0: a stereo take plays as (L + R) / 2 and the lane pan is the
//   54 equal-power law; clip pan is ignored.
// - Clips: fadeShape 1 bends the clip envelope (the 2 ms edges and the fades) into sin(pi/2 * ramp),
//   so a fade-out and a fade-in of the same length that overlap exactly keep the power. ADT
//   (adtCents 0...50, adtDelayMs 0...60): the clip reads through a delay of adtDelayMs plus a seeded
//   wander (three sines of 0.3...1.2 Hz of the clip's own position, never more than adtCents of
//   detune), so a range export hears the same double as the song.
// - Takes (LGTakeFile, GrillaTake.h) stream from disk through the take stream slots; streams are
//   posted 0.5 s ahead of every clip (across the loop seam too), and on Play or a seek the transport
//   waits until the clips under the playhead hold 50 ms (at most 60 ms; then a late clip fades in over
//   5 ms). Offline (lg_stream_start(k, 0)) fills synchronously, so live equals export.
enum { LG_MAX_AUDIO_LANES = 8, LG_MAX_AUDIO_CLIPS = 1024 };
typedef struct LGTakeFile LGTakeFile;                                     // GrillaTake.h
typedef struct { int32_t lane; double startTick, endTick, offsetSeconds; float gainDB, fadeInSeconds, fadeOutSeconds;
                 float pan; int32_t fadeShape;                            // 0 linear (54), 1 equal power
                 float adtCents, adtDelayMs; uint64_t seed; } LGAudioClip2; // ADT 0 = off; seed = the clip's identity
typedef struct { float gainDB, pan; int32_t audible, stereo; float highPassHz; LGEQBand eq[4];
                 float deessHz, deessThresholdDB, deessMaxDB;             // deessMaxDB 0 = off
                 float compThresholdDB, compRatio, compAttackMs, compReleaseMs, compKneeDB, compMakeupDB; // ratio <= 1 = off
                 float saturation, sendRoom, sendDelay; } LGAudioLane;
// Per clip a buffer or a take (exactly one of them; `takes` may be NULL when every clip has a buffer).
// The kernel keeps its own references. Control thread; the audio thread adopts the layout at the next
// block. Returns 0 if invalid (and changes nothing).
int lg_audio_submit2(LGKernel *k, const LGAudioClip2 *clips, LGAudioBuffer *const *buffers, LGTakeFile *const *takes,
                     int32_t count, const LGAudioLane *lanes, int32_t laneCount);
// The tempo delay the lanes' sendDelay feeds: division 0 dotted eighth, 1 quarter; feedback
// 0...0.7; highCutHz 200...20000 on the repeats. Returned to the master before the master FX.
// Defaults before any call: 0, 0.35, 6000. Returns 0 if invalid.
int lg_send_delay(LGKernel *k, int division, float feedback, float highCutHz);
// Peak L/R of the lane after its fader and pan, and the gain the compressor and de-esser take (dB <= 0),
// for the strip UI; peaks decay over 120 ms like lg_audio_meter. Lock-free; returns 1, or 0 and zeros
// for an unknown lane.
typedef struct { float peakL, peakR, compGainDB, deessGainDB; } LGLaneMeter;
int lg_audio_lane_meter(LGKernel *k, int lane, LGLaneMeter *out);
// Live input (monitor ring): push from the input real-time callback; atomics and a bounded copy only.
// The monitored input enters the armed lane's strip ahead of the high-pass, so the musician hears
// the chain and the tune, while the transport plays or not. lg_monitor_config allocates the ring
// (channels 1 or 2; ringFrames a power of two, 1024...65536; 8192 is plenty) on the control thread;
// returns 1. lg_monitor_push takes 1 or 2 planar channels (a mono push fills both channels of a stereo
// ring; more channels keep the first two) stamped with the host time of the first frame, and returns
// the frames taken (0 without a ring).
// Route: lane 0...7; gainDB -60...12 on the input; with punchIn < 0 the input is heard all the time and
// the lane's own playback only with hearLane 1; with punchIn >= 0 (ticks, and punchOut > punchIn or -1
// = to the end) the lane's playback crossfades to the input over crossfadeMs (0.5...100, equal power)
// centred on punchIn, and back centred on punchOut, sample-exact at those ticks (the comp seam of
// AudioComp). While the transport is stopped the input is heard. enabled 0 (or NULL) turns it off.
// Reading adapts a cushion to the observed order of the input and output callbacks: 0 to start, one
// output block more after an underrun, back down after 2 s without needing it; a reader more than two
// blocks behind skips ahead (an overrun). latencyMs is the input's age when it is heard (host times
// when both callbacks have them, else frames).
int lg_monitor_config(LGKernel *k, int channels, int ringFrames);                     // control thread, while stopped
uint32_t lg_monitor_push(LGKernel *k, const float *const *channels, uint32_t channelCount, uint32_t frames, uint64_t hostTime);
typedef struct { int32_t lane, enabled; float gainDB; int32_t punchIn, punchOut; float crossfadeMs; int32_t hearLane; } LGMonitorRoute;
int lg_monitor_route(LGKernel *k, const LGMonitorRoute *route);
typedef struct { uint32_t cushionFrames, underruns, overruns; float latencyMs; } LGMonitorStats;
int lg_monitor_stats(LGKernel *k, LGMonitorStats *out);
// Live tune insert (implementation LiveTune.hpp, group T; wired by group K). NULL turns it off;
// disabled = bit-identical. pitchClassMask: bit n = pitch class n allowed (C = bit 0); followChords
// snaps to the chord tones of lg_tune_chords instead. retuneMs 0 = robot ... 400 = natural.
// The insert runs after the high-pass on playback (applyOnPlayback) or, on the monitored lane, on the
// lane's input (applyOnMonitor); clips on a lane tuned on playback read the tune's latency early, so
// the lane stays aligned. Ranges (LiveTune.hpp): retuneMs 0...2000 (< 1 robot), keepVibrato 0...1,
// minHz 0 (= 100) or 50...400, maxHz 0 (= 1000) or above minHz up to 1600, formantSemitones -12...12,
// mix 0...1, referenceHz 0 (= 440) or 400...480. The first enabled tune on a lane allocates its insert
// (about 0.45 MB) on the calling (control) thread. lg_tune_latency is ceil(rate / minHz) for an
// enabled lane, else 0. A build without LiveTune.hpp refuses an enabled tune (0) and reports 0.
typedef struct { int32_t enabled, applyOnPlayback, applyOnMonitor, pitchClassMask, followChords;
                 float retuneMs, keepVibrato, minHz, maxHz, formantSemitones, mix, referenceHz; } LGLiveTune;
int lg_audio_tune(LGKernel *k, int lane, const LGLiveTune *tune);
// Up to 1024 chords sorted by tick, staged with the music revision like lg_note_curves (count 0 clears).
typedef struct { int32_t tick, duration, pitchClassMask; } LGTuneChord;
int lg_tune_chords(LGKernel *k, const LGTuneChord *chords, int count, int revision); // staged like lg_note_curves
int lg_tune_latency(LGKernel *k, int lane);                                          // frames (= ceil(rate / minHz))
// 60 · Vocoder and talkbox insert (architect A11.8, C1b; DSP Vocoder.hpp, group K; domain and UI group G).
// After the live tune, before the EQ. mode 0 channel vocoder (bands 8...32), 1 talkbox (causal LPC of
// order rate / 1090, 44 at 48 kHz, every 10 ms; no added latency).
// carrier 0: the pitches the kernel plays on project track `sourceTrack` (0...7, live keys included;
// an export must then send that track's notes even when it is muted), 1: the chord tones of
// lg_tune_chords voiced from C3, 2: `fixedPitch` (24...96, "robot"). wave 0 saw, 1 pulse, 2 supersaw,
// 3 warm pad (supersaw with an 80 ms attack); six voices. formantShift -12...12 semitones (band
// remapping), sibilance 0...1 (the high-passed voice while it is unvoiced), mix 0...1 (dry/wet),
// attackMs 0.1...200, releaseMs 1...1000 (band followers). brightness -1...1 tilts the carrier (0 =
// as is, -1 = darker, 1 = brighter); glideMs 0...1000 slides a new carrier note from the last released
// one (0 = none). NULL or disabled = bit-identical. Returns 0 if invalid.
typedef struct { int32_t enabled, mode, bands, carrier, sourceTrack, fixedPitch, wave;
                 float formantShift, sibilance, mix, attackMs, releaseMs, brightness, glideMs; } LGVocoder;
int lg_audio_vocoder(LGKernel *k, int lane, const LGVocoder *vocoder);
// Latency lab, touch stamps, render load, low-latency mode.
// lg_latency_probe plays `repeats` (1...32; 0 cancels) probes (LG_PROBE_*) `intervalFrames` (at least
// the probe's length, at most 10 s) apart at levelDB (-60...0) on the output after the master chain,
// whatever the transport does, and stamps the frame (lg_clock count) and host time of each one's first
// sample. A new probe replaces a running one. lg_probe_signal writes the exact probe at peak 1 and
// returns its length (with out NULL: the length; 0 when capacity is too small). The shapes are defined
// once in LatencyProbe.hpp (group L): LG_PROBE_CHIRP is a 40 ms logarithmic sweep from 200 Hz to 8 kHz
// with 2 ms raised-cosine edges, LG_PROBE_CLICK a 2 ms Ricker pulse at 3 kHz.
enum { LG_PROBE_CHIRP = 0, LG_PROBE_CLICK = 1 };
int lg_latency_probe(LGKernel *k, int kind, float levelDB, int repeats, int intervalFrames);
typedef struct { int32_t count, done; uint64_t frame[32], hostTime[32]; } LGProbeStamps;
int lg_latency_probe_read(LGKernel *k, LGProbeStamps *out);
int lg_probe_signal(int kind, double rate, float *out, int capacity);                // the exact probe, for matching
// lg_pad with the touch's host time: the kernel stamps the host time and frame the hit sounds at
// (lg_touch_stamps, newest first, the last 64). Scheduling is the same as lg_pad.
int lg_pad_at(LGKernel *k, int pad, int velocity, uint64_t touchHostTime);
typedef struct { uint64_t touchHostTime, triggerHostTime, triggerFrame; int32_t pad; } LGTouchStamp;
int lg_touch_stamps(LGKernel *k, LGTouchStamp *out, int capacity);
// Block duration against buffer duration (steady clock inside render): blocks rendered, blocks over
// budget and near misses (> 80 %), worst and mean ratio, the last block's frames. reset 1 clears the
// counters after the read. Returns 1 and fills *out.
typedef struct { uint64_t blocks, overBudget, nearMiss; float worstRatio, meanRatio; uint32_t lastFrames; } LGRenderLoad;
int lg_render_load(LGKernel *k, LGRenderLoad *out, int reset);
// 1 while the I/O buffer is 64 or 128 frames: only the stream poll changes (the reader wakes every
// 1 ms instead of 2 while streams play; the room keeps its 512-frame partitions, so exports still
// equal live). 0 is bit-identical. Returns 1 (0 for a bad value).
int lg_low_latency(LGKernel *k, int enabled);
// I63: copy the latest `count` (<= 4096) mono master samples for a spectrum
// view. Lock-free; a concurrent block may tear the copy, which only affects
// the picture. Returns the number of samples written.
int lg_scope_read(LGKernel *k, float *out, int count);
int lg_overflows(LGKernel *k);
#ifdef __cplusplus
}
#endif
#endif
