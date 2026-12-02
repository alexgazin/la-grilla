#ifndef GRILLA_VOICE_H
#define GRILLA_VOICE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 59 · Voice → MIDI v2 frame-level DSP (group E, VoiceDSP.cpp, BasicPitch.cpp). Musical decisions
// (final segmentation, expression, velocity, key, tempo, snapping, beatbox calibration, chord HMM)
// are made in Swift (group F). No CoreML and no Apple AI: everything here is plain C++ signal
// processing plus, for the polyphonic note draft, a C++ port of Spotify's Basic Pitch
// (Apache-2.0; the NOTICE is in BasicPitch.cpp and scripts/voice/BASIC_PITCH_NOTICE.txt).
//
// Threads and memory. Every call except create/destroy is for ONE worker thread (never the audio
// thread). create allocates everything for maxSeconds; push, finish and the readers never
// allocate, lock or do I/O. Results are deterministic: the same samples give byte-identical
// results whatever the push chunk sizes.
//
// Time base. All times are seconds from the first pushed sample. The analyzer resamples the input
// to 16 kHz with a linear-phase filter whose delay is compensated, so times do not depend on the
// input rate.

// LG_VOICE_CHORDS_LITE is chords mode without Basic Pitch: the non-NN poly draft (Klapuri) only,
// for a cheaper analysis (≈ 2 % of real time instead of ≈ 5 %) and for testing the fallback.
enum { LG_VOICE_MELODY = 0, LG_VOICE_BEATBOX = 1, LG_VOICE_CHORDS = 2, LG_VOICE_CHORDS_LITE = 3 };
// The analysis rate, frame hop and limits.
// 60: takes are analysed up to 600 s (10-minute vocal takes; ≈ 14 MB for a melody analyzer).
enum { LG_VOICE_RATE = 16000, LG_VOICE_HOP = 160, LG_VOICE_MAX_SECONDS = 600 };
#define LG_VOICE_FRAME_SECONDS 0.01

typedef struct LGVoiceAnalyzer LGVoiceAnalyzer;

// One analysis frame. Frame k describes time k × 10 ms exactly (100 frames per second, frame 0 at
// the first sample). The frame count after finish is floor((samples16k − 1) / 160) + 1.
//   time       seconds, = k × 0.01.
//   f0         Hz, the decoded pitch; 0 = unvoiced. pYIN candidates (YIN over a 64 ms window,
//              threshold Beta prior with mean 0.15) are decoded by an HMM (360 pitch states of
//              20 cents from 55 Hz to 3.52 kHz × voiced/unvoiced, ±25-state jump prior per frame,
//              voicing switch 0.01) with a fixed lag of 1 s; the value is then refined to the
//              chosen candidate's exact frequency (parabolic YIN lag, or the interpolated spectral
//              peak for whistles), so cents are accurate to well under 1 cent on clean tones.
//              MIDI = 69 + 12·log2(f0/440).
//   voicedProb 0…1, the pYIN voiced probability of the frame: the total probability mass of the
//              YIN candidates under the threshold prior, gated by level (frames below −60 dBFS
//              read 0). It is the per-frame confidence; it is reported for unvoiced frames too.
//              Clean singing reads 0.8–1, breathy or noisy voice 0.3–0.7, noise < 0.2.
//   rms        linear RMS (full-scale sine = 0.707) of the 16 kHz signal (DC removed) over the
//              32 ms centred on the frame. dBFS = 20·log10(rms).
//   flux       the SuperFlux onset function (log-filtered spectral flux with a 3-band maximum
//              filter, 24 bands per octave, lag 10 ms), the larger of the two 5 ms values at the
//              frame. ≥ 0, unbounded; compare within a take.
//   centroid   Hz, the spectral centroid of the 32 ms frame (0 when silent).
//   lowRatio   share of the frame power below 150 Hz, 0…1.
//   highRatio  share of the frame power above 5 kHz, 0…1.
//   flatness   spectral flatness (geometric / arithmetic mean of power, 100 Hz–7.5 kHz), 0…1:
//              ≈ 0 for a pure tone, ≈ 0.5–0.9 for noise.
typedef struct { float time, f0, voicedProb, rms, flux, centroid, lowRatio, highRatio, flatness; } LGVoiceFrame;

// inputRate 8 000…96 000 Hz (rounded to whole Hz); mode LG_VOICE_*; maxSeconds 1…600 (the take
// limit; the app uses 120, 600 for 60 vocal takes). Returns NULL on bad arguments or if memory is short. Memory (measured):
// ≈ 0.6 MB + 23 KB per second of maxSeconds (3.4 MB for 120 s); LG_VOICE_CHORDS with Basic Pitch
// adds ≈ 10 MB + 0.12 MB per second (27 MB in all for 120 s). CPU on this repo's Linux box: melody and
// beatbox ≈ 1 % of real time, chords-lite ≈ 2 %, chords with Basic Pitch ≈ 5 %; all of it runs
// inside push while recording, so the result is ready ≈ 0.1 s after finish.
LGVoiceAnalyzer *lg_voice_create(double inputRate, int mode, int maxSeconds);
// Mono input at inputRate (non-finite samples count as 0). Analysis runs inside push, so results
// for audio up to about 1.1 s ago are final while recording (the HMM's fixed lag). Returns 1, or 0
// once maxSeconds is exceeded (the excess is dropped) or after finish.
int lg_voice_push(LGVoiceAnalyzer *a, const float *mono, int frames);
// Flushes the resampler, the onset picker and the HMM. Returns 1 (also when called twice).
int lg_voice_finish(LGVoiceAnalyzer *a);
// Readers. Each copies at most capacity items and returns the number written; with a NULL output
// it returns the number available. Before finish they return what is final so far.
int lg_voice_frames(LGVoiceAnalyzer *a, LGVoiceFrame *out, int capacity);
// Onsets, in time order, at least 60 ms (melody, chords) or 40 ms (beatbox) apart: peaks of the
// SuperFlux function above an adaptive threshold (1.5 × the local median + 0.5 × the mean of the
// previous 100 ms + a floor) with a ≥ 4 dB energy rise, and within 35 dB (beatbox: 26 dB) of the
// loudest moment so far. times are seconds (5 ms resolution; the peak lands within ≈ 1 ms of a
// percussive attack, mean −1 ms on the beatbox corpus; for sung notes after /t/ or /s/ it marks
// the consonant, up to ≈ 15 ms before the vowel). strengths are the peak minus that threshold
// (> 0; same units as LGVoiceFrame.flux). Beatbox mode uses a lower floor so soft hats count.
int lg_voice_onsets(LGVoiceAnalyzer *a, float *times, float *strengths, int capacity);
// Chroma, one 12-bin vector (C, C♯ … B) per analysis frame (so it lines up with
// lg_voice_frames). Each vector folds a log-frequency spectrum (256 ms Hann window, A = 440 Hz,
// 55 Hz–4.2 kHz, log-compressed magnitude) into pitch classes and is L∞-normalised (max bin 1);
// all zeros when the window is below −60 dBFS. Computed every 40 ms and held for the 4 frames.
// capacity counts frames (out12 holds 12 × capacity floats).
int lg_voice_chroma(LGVoiceAnalyzer *a, float *out12, int capacity);
// Beat-synchronous chroma: the mean chroma of each segment [bounds[i], bounds[i+1]) (seconds,
// rising), L∞-normalised. Writes count − 1 vectors (12 floats each) and returns that number.
int lg_voice_chroma_sync(LGVoiceAnalyzer *a, const float *bounds, int count, float *out12);

// Per-onset features for beatbox (computed for every onset, in every mode). Window = the first
// 50 ms after the onset.
//   time, strength  as lg_voice_onsets.
//   peakDB     peak 10 ms RMS in the window, dBFS (velocity source).
//   lowRatio   power share below 150 Hz; centroid Hz; flatness 0…1; highRatio share above 5 kHz.
//   zcr        zero crossings per second of the 16 kHz signal in the window.
//   decay      seconds from the 5 ms envelope peak until it falls 12 dB below it (capped at 0.6 s
//              and at the next onset; open hats read > 0.08 s, closed hats < 0.05 s).
//   kind       the rule-based default class: LG_BEATBOX_* (kick, snare, closed hat, open hat).
//              Rim is only found through the app's per-user calibration (nearest centroid on
//              z-scored features, group F).
//   confidence 0…1, margin of the rule that decided kind.
enum { LG_BEATBOX_KICK = 0, LG_BEATBOX_SNARE = 1, LG_BEATBOX_CLOSED_HAT = 2, LG_BEATBOX_OPEN_HAT = 3, LG_BEATBOX_RIM = 4 };
typedef struct { float time, strength, peakDB, lowRatio, centroid, flatness, highRatio, zcr, decay; int32_t kind; float confidence; } LGVoiceOnset;
int lg_voice_onset_features(LGVoiceAnalyzer *a, LGVoiceOnset *out, int capacity);

// Notes. lg_voice_notes is the reference monophonic segmentation (architect B1) that the accuracy
// tests score; the app may use it directly or re-segment the frames itself. A boundary is an
// unvoiced gap > 30 ms (shorter blips inside a note are bridged), an energy dip ≥ 6 dB inside a
// voiced run, an onset that follows a ≥ 3 dB dip and rises ≥ 3 dB (a re-articulation; a murmur
// leading into its vowel never splits), or a change between stable pitch cores (the contour is
// median-smoothed over ±100 ms, so vibrato does not split; slides are not cores). A slide's or a
// legato step's boundary is where the raw pitch crosses the midpoint. Notes are ≥ 60 ms.
//   onset, duration  seconds.
//   pitch      fractional MIDI: median of the note's stable middle (first 40 ms and last 30 ms
//              excluded); round it for the key.
//   confidence 0…1, mean voicedProb of the note's frames.
//   peakRMS    peak frame rms in the first 150 ms (linear), for velocity.
typedef struct { float onset, duration, pitch, confidence, peakRMS; } LGVoiceNote;
int lg_voice_notes(LGVoiceAnalyzer *a, LGVoiceNote *out, int capacity);
// Polyphonic note draft (chords modes only, complete after finish; 0 in other modes).
// LG_VOICE_CHORDS uses Basic Pitch when it is built in (lg_basic_pitch_available);
// LG_VOICE_CHORDS_LITE, or no Basic Pitch, uses Klapuri-style iterative harmonic subtraction on the
// chroma spectrum (≤ 4 voices every 40 ms, notes ≥ 80 ms, onsets snapped to lg_voice_onsets).
// pitch is an integer MIDI note stored as float; confidence is the mean activation (Basic Pitch)
// or the normalised salience (Klapuri); peakRMS is 0. The lowest note sounding in a beat is the
// bass for a slash chord.
int lg_voice_poly_notes(LGVoiceAnalyzer *a, LGVoiceNote *out, int capacity);
// Which engine made the poly notes: 0 none, 1 Klapuri, 2 Basic Pitch.
enum { LG_VOICE_POLY_NONE = 0, LG_VOICE_POLY_KLAPURI = 1, LG_VOICE_POLY_BASIC_PITCH = 2 };
int lg_voice_poly_engine(LGVoiceAnalyzer *a);
void lg_voice_destroy(LGVoiceAnalyzer *a);

// Live follower ("Hear the instrument while I sing"): causal YIN at 16 kHz (512 window, hop 64 =
// 4 ms) with hysteresis onsets, run by a worker at a 4 ms cadence on mic PCM (from lg_input_pop).
// Each push returns the note on, note off and bend events found in that audio, for the monitor
// only (the app sends them with lg_midi_push on an MPE connection bound to the target track); the
// recorded result still comes from the offline analyzer. Returns the number of events written
// (events beyond capacity are dropped; 8 is always enough for a 4 ms push).
//   time      seconds of input consumed when the event was decided (the latest sample the
//             decision saw). Algorithmic latency from a sung onset to its ON event on the
//             synthetic corpus: median ≈ 18 ms, p95 ≈ 28 ms, max ≈ 31 ms (the causal window fills,
//             then two agreeing 4 ms hops confirm). Add the I/O and render latencies of architect
//             §B5 for the total (≈ 45–60 ms).
//   kind      LG_VOICE_EVENT_ON / OFF / BEND.
//   pitch     the MIDI note (ON, OFF; BEND repeats the sounding note).
//   velocity  30…120 from the onset level (−45…−6 dBFS) on ON, else 0.
//   cents     bend from pitch, ±4 800 (BEND; ON carries the starting bend, within ±50). A BEND is
//             sent when the bend moved ≥ 3 cents, at most every 7.5 ms, so slides and vibrato
//             are bends on one note. A jump (faster than 0.8 semitone in 8 ms) holds the bend
//             until it settles, then re-attacks (OFF then ON) if it landed ≥ 0.75 semitone away.
//             A dip ≥ 9 dB under the note's level followed by a rise re-attacks the same pitch.
// Silence (< −50 dBFS) or 40 ms of unvoiced hops ends a note; a note starts above −45 dBFS.
enum { LG_VOICE_EVENT_ON = 0, LG_VOICE_EVENT_OFF = 1, LG_VOICE_EVENT_BEND = 2 };
typedef struct { float time; int32_t kind, pitch, velocity; float cents; } LGVoiceEvent;
typedef struct LGVoiceFollower LGVoiceFollower;
// inputRate 8 000…96 000. NULL on bad arguments.
LGVoiceFollower *lg_voice_follow_create(double inputRate);
int lg_voice_follow_push(LGVoiceFollower *f, const float *mono, int frames, LGVoiceEvent *events, int capacity);
void lg_voice_follow_destroy(LGVoiceFollower *f);

// Basic Pitch (Spotify, Apache-2.0) C++ port: the reference model's CQT (exported kernels), its
// six Conv2D layers and its note decoding (onset 0.5, frame 0.3, min 11 frames, melodia trick),
// on 22.05 kHz audio in 2 s windows with 30 frames of overlap, as the reference inference does.
// Posteriorgram frame i is at (256·i − 188·floor(i / 142)) / 22050 s: frames are 256 samples
// apart, but each 2 s window keeps 142 frames while windows start 36 164 samples apart. Note times
// use the reference's own model_frames_to_time (within ≈ 10 ms of that) so the notes match it.
// Posteriorgrams: 0 onset (88 keys from A0), 1 note (88), 2 contour (264 bins, 3 per semitone
// from A0), values 0…1 (≈ 0.1 baseline). lg_basic_pitch_available() is 0 when the weights are not compiled in;
// then create returns NULL.
typedef struct LGBasicPitch LGBasicPitch;
int lg_basic_pitch_available(void);
// keepContour 1 stores the contour posteriorgram too (tests); the analyzer passes 0.
LGBasicPitch *lg_basic_pitch_create(double inputRate, int maxSeconds, int keepContour);
int lg_basic_pitch_push(LGBasicPitch *b, const float *mono, int frames);
int lg_basic_pitch_finish(LGBasicPitch *b);
// Number of posteriorgram frames (after finish: the reference's count for the pushed length).
int lg_basic_pitch_frame_count(LGBasicPitch *b);
// Copies frames × bins floats (bins = 88, 88 or 264) and returns frames copied.
int lg_basic_pitch_posteriorgram(LGBasicPitch *b, int which, float *out, int capacityFrames);
// Notes after the reference decoding, sorted by onset then pitch. pitch is MIDI (21…108).
int lg_basic_pitch_notes(LGBasicPitch *b, LGVoiceNote *out, int capacity);
void lg_basic_pitch_destroy(LGBasicPitch *b);
#ifdef __cplusplus
}
#endif
#endif
