// 60 · Voice 2.0 (group G, architect A11.7): the guide singer. A source–filter formant synth (LF glottal pulse
// with jitter, shimmer and breath; 5 cascaded formants; nasal anti-formant; frication and burst noise for
// consonants), no samples and no AI. It sings syllables on the guide melody so the musician can learn it.
// Offline, on a worker thread: renders one phrase into a buffer.
#ifndef GRILLA_SING_H
#define GRILLA_SING_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The phone set (Russian and English singing). Vowels are LG_PH_A…LG_PH_AO.
enum {
    LG_PH_SIL = 0,
    LG_PH_A, LG_PH_E, LG_PH_I, LG_PH_O, LG_PH_U, LG_PH_Y, LG_PH_AE, LG_PH_AH, LG_PH_AX, LG_PH_ER, LG_PH_IH, LG_PH_UH, LG_PH_AO,
    LG_PH_P, LG_PH_B, LG_PH_T, LG_PH_D, LG_PH_K, LG_PH_G, LG_PH_F, LG_PH_V, LG_PH_S, LG_PH_Z, LG_PH_SH, LG_PH_ZH, LG_PH_H,
    LG_PH_CH, LG_PH_TS, LG_PH_SCH, LG_PH_M, LG_PH_N, LG_PH_NG, LG_PH_L, LG_PH_R, LG_PH_J, LG_PH_W, LG_PH_TH, LG_PH_DH, LG_PH_JH,
    LG_PH_COUNT
};
/// Where a phone sits in its syllable: onset consonants come before the note's tick, the vowel lands on it,
/// coda consonants close the note.
enum { LG_SING_ONSET = 0, LG_SING_NUCLEUS = 1, LG_SING_CODA = 2 };
typedef struct { int32_t phone, soft, role; } LGSingPhone;   // soft: palatalised (Russian)

/// preset: 0 low soft, 1 low bright, 2 high soft, 3 high bright ("Guide · soft/bright", low and high voices).
/// level: peak target in dBFS (≤ -1). seed: jitter, breath noise, vibrato and drift (same seed, same output).
/// vibratoCents, vibratoHz: the vibrato's depth and centre rate (it wanders around them); 0 = 25 cents, 5.6 Hz.
typedef struct { int32_t preset; float level, breath, vibratoCents, vibratoHz; uint32_t seed; } LGSingVoice;

/// One note: start and length in seconds from the start of the buffer, MIDI pitch (fractional allowed), 0…1
/// velocity, and its syllable's phones [firstPhone, firstPhone + phoneCount). phoneCount 0 = melisma (the
/// previous vowel is held onto this note). bendCents: a glide from this offset to the note over its first 80 ms.
typedef struct { double start, duration; float pitch, velocity, bendCents; int32_t firstPhone, phoneCount; } LGSingNote;

/// Renders the notes (in time order) into `out` (mono, `rate`, zeroed first). Onset consonants start 40–120 ms
/// before their note; the first note should start at least 0.15 s into the buffer. 66: the singer breathes in
/// before a note that follows at least 0.3 s of silence (the buffer's start counts), ending the breath 40 ms
/// before the note's first consonant; legato notes glide, longer notes get vibrato, a phrase's last note decays.
/// Returns the frames written (the buffer length needed, at most `capacity`), or -1 on bad input.
int lg_sing_render(const LGSingVoice *voice, const LGSingNote *notes, int noteCount, const LGSingPhone *phones, int phoneCount,
                   double rate, float *out, int capacity);

/// 66 · Seconds a syllable's onset consonants start before its note when `lg_sing_render` has room for them: their
/// natural lengths squeezed into 40–120 ms (0 without onsets). Leave the previous note this much room and the
/// consonants sound in full while the vowel lands on the beat.
double lg_sing_onset_lead(const LGSingPhone *phones, int count);

/// The vowel table: F1, F2, F3 in Hz of a vowel phone for a preset (for tests). Returns 1, or 0 for a non-vowel.
int lg_sing_vowel_formants(int preset, int phone, float *f1f2f3);

/// The synth's version: part of the guide cache key, so a change re-renders every phrase.
int lg_sing_version(void);

#ifdef __cplusplus
}
#endif

#endif
