#ifndef GRILLA_VOICE_H
#define GRILLA_VOICE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 59 · Voice → MIDI v2 frame-level DSP (group E, VoiceDSP.cpp). Musical decisions (segmentation,
// expression, key, tempo, snapping) are made in Swift (group F). No neural network is required;
// no CoreML and no Apple AI.
//
// Analyzer (a worker thread, never the audio thread): resample to 16 kHz, pYIN candidates with a
// fixed-lag (1 s) HMM Viterbi pitch track and voicing, spectral-flux onsets, per-frame features for
// beatbox, CQT chroma for chords. Frames are 10 ms apart. Push while recording (memory stays
// bounded), finish after Stop, then read the results.
//
// Until group E lands these are no-op stubs: lg_voice_create returns NULL, so callers keep the
// build-58 VoiceAnalyzer.

enum { LG_VOICE_MELODY = 0, LG_VOICE_BEATBOX = 1, LG_VOICE_CHORDS = 2 };
typedef struct LGVoiceAnalyzer LGVoiceAnalyzer;
// time in seconds from the take start; f0 in Hz (0 = unvoiced); voicedProb 0…1; rms linear; flux
// the onset function; centroid in Hz; lowRatio (< 150 Hz) and highRatio (> 5 kHz) energy shares;
// flatness 0…1.
typedef struct { float time, f0, voicedProb, rms, flux, centroid, lowRatio, highRatio, flatness; } LGVoiceFrame;
// inputRate 8 000…96 000; mode LG_VOICE_*; maxSeconds 1…120 (the take limit).
LGVoiceAnalyzer *lg_voice_create(double inputRate, int mode, int maxSeconds);
// Mono input at inputRate. Returns 1, or 0 past maxSeconds or after finish.
int lg_voice_push(LGVoiceAnalyzer *a, const float *mono, int frames);
// Flushes the decoder. Returns 1.
int lg_voice_finish(LGVoiceAnalyzer *a);
// Copy results; each returns the number written (at most capacity). With out == NULL it returns
// the number available.
int lg_voice_frames(LGVoiceAnalyzer *a, LGVoiceFrame *out, int capacity);
int lg_voice_onsets(LGVoiceAnalyzer *a, float *times, float *strengths, int capacity);
// 12 chroma bins per analysis frame; capacity counts frames (out holds 12 × capacity floats).
int lg_voice_chroma(LGVoiceAnalyzer *a, float *out12, int capacity);
void lg_voice_destroy(LGVoiceAnalyzer *a);

// Live follower ("Hear the instrument while I sing"): causal YIN at 16 kHz (512 window, hop 64)
// with hysteresis onsets, run by a worker at a 4 ms cadence on mic PCM (from lg_input_pop). Each
// push returns the note on, note off and bend events found so far, for the monitor only (the app
// sends them with lg_midi_push on an MPE connection bound to the target track); the recorded result
// still comes from the offline analyzer. Returns the number of events written. Stub: NULL.
enum { LG_VOICE_EVENT_ON = 0, LG_VOICE_EVENT_OFF = 1, LG_VOICE_EVENT_BEND = 2 };
typedef struct { float time; int32_t kind, pitch, velocity; float cents; } LGVoiceEvent;
typedef struct LGVoiceFollower LGVoiceFollower;
LGVoiceFollower *lg_voice_follow_create(double inputRate);
int lg_voice_follow_push(LGVoiceFollower *f, const float *mono, int frames, LGVoiceEvent *events, int capacity);
void lg_voice_follow_destroy(LGVoiceFollower *f);
#ifdef __cplusplus
}
#endif
#endif
