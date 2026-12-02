#ifndef GRILLA_VOICE_CORPUS_H
#define GRILLA_VOICE_CORPUS_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 59 · Synthetic voice corpus for the voice → MIDI accuracy tests (group E). A test-only target:
// it is not a package product and never ships in the app. Clips are deterministic per seed: sung
// (glottal source, formants, vibrato, scoops, slides, consonant onsets), hummed, whistled, beatbox
// and polyphonic renders through the kernel, under noise, reverb and beat bleed, with their truth
// notes. Group E defines the clip and metrics API here; step 0 only reserves the target.
// Corpus format version (0 until group E lands).
int lg_corpus_version(void);
#ifdef __cplusplus
}
#endif
#endif
