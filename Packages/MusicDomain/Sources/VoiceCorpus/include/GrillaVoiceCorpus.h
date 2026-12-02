#ifndef GRILLA_VOICE_CORPUS_H
#define GRILLA_VOICE_CORPUS_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 59 · Synthetic voice corpus for the voice → MIDI accuracy tests (group E). A test-only target:
// it is not a package product and never ships in the app. Every clip is a deterministic function
// of its spec (same spec → same samples and truth; platforms may differ in the last bits of libm),
// so tests regenerate clips instead of storing audio. Swift tests (group F) can use it through
// `import VoiceCorpus`.
//
// Kinds:
//   SUNG      sung melody: harmonic glottal source (spectral tilt, jitter, shimmer) through vowel
//             formants (a/e/i/o/u with transitions), aspiration noise at −25 dB, consonant onsets
//             (/t/ closure + burst, /s/ frication, /m/ murmur), breaths in rests, small scoops,
//             legato steps, light vibrato on long notes.
//   VIBRATO   as SUNG with delayed vibrato on every note ≥ 0.4 s (5–6.5 Hz, ±20…100 cents).
//   SLIDES    legato phrases where most notes slide in (100–300 ms) and scoops of −50…−150 cents.
//   REPEATED  groups of 2–4 notes on one pitch split by /t/, a voiced /d/ dip or a short breath.
//   HUM       nasal (/m/) source, steep tilt, legato steps and re-articulation dips.
//   WHISTLE   near-sine 0.8–2.5 kHz with breath noise, gaps and tongued dips.
//   BEATBOX   kick (150→50 Hz sweep + lip click), snare (band noise + 200 Hz tone), closed hat
//             (> 6 kHz noise, 30–60 ms), open hat (≈ 250 ms) on a 16th grid.
//   POLY      chord progressions (major/minor triads over a bass note) rendered as additive piano
//             (inharmonic, decaying partials) or strummed guitar, sometimes struck twice.
// Conditions (any kind): pink noise at snrDB, a small room reverb, a beat 20 dB under the voice
// ("bleed"), a 100 Hz high-pass (phone mic) and the peak level.
enum {
    LG_CORPUS_SUNG = 0, LG_CORPUS_VIBRATO = 1, LG_CORPUS_SLIDES = 2, LG_CORPUS_REPEATED = 3,
    LG_CORPUS_HUM = 4, LG_CORPUS_WHISTLE = 5, LG_CORPUS_BEATBOX = 6, LG_CORPUS_POLY = 7, LG_CORPUS_KIND_COUNT = 8
};
// Corpus format version (bump when a clip for a given spec changes).
int lg_corpus_version(void);

typedef struct {
    int32_t kind;        // LG_CORPUS_*
    uint32_t seed;       // any value; the clip is a deterministic function of the spec
    int32_t sampleRate;  // 8 000…96 000
    float seconds;       // approximate length, 2…300
    float snrDB;         // pink-noise SNR over the active parts; 0 = no noise
    float levelDB;       // peak level in dBFS (−40…0); 0 = −6 dBFS
    int32_t reverb;      // 1 = small room (RT60 ≈ 0.4 s, wet −10 dB)
    int32_t bleed;       // 1 = kick + hat beat 20 dB under the voice
    int32_t highPass;    // 1 = 100 Hz high-pass
    int32_t voice;       // melody kinds: 0 low voice (A2–D4), 1 high voice (A3–E5)
} LGCorpusSpec;

// Truth events. Notes: onset = start of voicing (for /m/ the murmur start; after /t/ and /s/ the
// vowel start; for legato steps and slides the moment the pitch crosses the midpoint), offset =
// end of voicing or the next legato onset, pitch = exact target MIDI. Hits: onset = attack start,
// label = LG_BEATBOX_* class (0 kick, 1 snare, 2 closed hat, 3 open hat). Chords: pitch = root
// pitch class (0 = C), label = 0 major / 1 minor.
enum { LG_CORPUS_EVENT_NOTE = 0, LG_CORPUS_EVENT_HIT = 1, LG_CORPUS_EVENT_CHORD = 2 };
// Note articulations (label of a note event).
enum { LG_CORPUS_ART_LEGATO = 0, LG_CORPUS_ART_T = 1, LG_CORPUS_ART_M = 2, LG_CORPUS_ART_S = 3,
       LG_CORPUS_ART_DIP = 4, LG_CORPUS_ART_SLIDE = 5, LG_CORPUS_ART_BREATH = 6 };
typedef struct {
    float onset, offset;              // seconds
    float pitch;                      // MIDI (notes), 0 (hits), root pitch class (chords)
    float velocity;                   // 0…1
    float vibratoRate, vibratoCents;  // Hz and peak deviation in cents (0 = none)
    int32_t type;                     // LG_CORPUS_EVENT_*
    int32_t label;                    // articulation, beatbox class or chord quality
} LGCorpusEvent;

// Length of the clip in frames at spec->sampleRate (0 for a bad spec).
int lg_corpus_length(const LGCorpusSpec *spec);
// Renders the clip into audio (at most capacity frames; returns the frames written, 0 on a bad
// spec). events (optional) receives up to eventCapacity truth events in time order and
// *eventCount the total number. f0 (optional) receives the true f0 in Hz (0 = unvoiced) at
// t = k × 10 ms for k < f0Capacity (monophonic kinds; zeros for beatbox and poly); frames where a
// note is still in its attack (< 30 % of its level) or inside a consonant read 0.
int lg_corpus_render(const LGCorpusSpec *spec, float *audio, int capacity, LGCorpusEvent *events, int eventCapacity,
                     int *eventCount, float *f0, int f0Capacity);
// Number of 10 ms truth frames for the clip: ceil(seconds / 0.01).
int lg_corpus_f0_frames(const LGCorpusSpec *spec);

// --- Metrics (mir_eval-equivalent, one-to-one maximum matching) -------------------------------
typedef struct {
    int32_t reference, estimate, matched;
    float precision, recall, f1;
    float meanOnsetError;  // mean |onset error| of the matched pairs, seconds
} LGCorpusScore;
// Note transcription: a pair matches when the onsets are within onsetTolerance (0.05) and the
// pitches within pitchCents (50); with withOffsets also the offsets within max(0.05, 0.2 ×
// reference duration). Only events of type NOTE count (on both sides).
LGCorpusScore lg_corpus_note_score(const LGCorpusEvent *reference, int referenceCount, const LGCorpusEvent *estimate,
                                   int estimateCount, float onsetTolerance, float pitchCents, int withOffsets);
// Onset detection: times within tolerance.
LGCorpusScore lg_corpus_onset_score(const float *reference, int referenceCount, const float *estimate, int estimateCount,
                                    float tolerance);
// Frame-level melody metrics over min(lengths) frames (Hz, 0 = unvoiced).
typedef struct {
    float rawPitchAccuracy;   // reference-voiced frames with an estimate within tolerance / reference-voiced
    float rawChromaAccuracy;  // the same, octave errors forgiven
    float voicingRecall;      // reference-voiced frames estimated voiced
    float voicingFalseAlarm;  // reference-unvoiced frames estimated voiced
    float octaveErrors;       // reference-voiced frames off by a whole number (≠ 0) of octaves
    float meanAbsCents;       // mean |error| in cents over the frames counted correct
    int32_t voicedFrames;
} LGCorpusPitchScore;
LGCorpusPitchScore lg_corpus_pitch_score(const float *referenceF0, const float *estimateF0, int frames, float toleranceCents);
// Beatbox: estimates (type HIT, label = class) are matched to the reference hits by onset; the
// accuracy is correct matched classes / reference hits (unmatched hits count as wrong).
// confusion (optional, 5 × 6 ints, row = reference class, column = estimated class, column 5 =
// missed) is filled.
float lg_corpus_class_accuracy(const LGCorpusEvent *reference, int referenceCount, const LGCorpusEvent *estimate,
                               int estimateCount, float tolerance, int32_t *confusion);
// Chords: the share of reference chord time where the estimate (type CHORD, same root pitch class
// and quality) agrees ("majmin").
float lg_corpus_chord_overlap(const LGCorpusEvent *reference, int referenceCount, const LGCorpusEvent *estimate, int estimateCount);
#ifdef __cplusplus
}
#endif
#endif
