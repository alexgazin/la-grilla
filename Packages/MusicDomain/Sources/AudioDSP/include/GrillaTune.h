#ifndef GRILLA_TUNE_H
#define GRILLA_TUNE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 60 · Offline resynthesis (group T: TuneRender.cpp for the engines, PSOLA.cpp for the analysis):
// graph edits, harmonies and doubles rendered from the singer's own voice. Worker thread only,
// never the audio thread; renders allocate on that thread. f0 is at 100 fps, frame k at k x 10 ms of
// the source: sourceHz and voiced as lg_voice_frames gives them (GrillaVoice.h: f0, voicedProb).
//
// Engines. LG_TUNE_PSOLA, our own TD-PSOLA (the default; graph edits, harmonies and doubles; the
// formants stay within 6 % at +-3 semitones and 10 % at +-7). LG_TUNE_WORLD, WORLD's CheapTrick, D4C
// and Synthesis fed with our f0 ("studio quality"), only when it passed the build-60 gate
// (lg_tune_available). Time maps: voiced audio follows the map through the engine; consonants,
// breaths and takes without f0 are stretched by Signalsmith Stretch; slope-1 segments are copied.
// The live tune insert is LGLiveTune in GrillaKernel.h (LiveTune.hpp).
//
// Only what is edited is resynthesised: wherever a frame is unvoiced, or has no pitch change
// (< 0.5 cent), no formant shift and a slope-1 map, the output is the source (or its stretch)
// sample for sample, and edited voiced frames crossfade to the engine over one 10 ms frame. Renders
// are deterministic: the same inputs give byte-identical output on one platform.
//
// A part of a take renders the same way: pass source + k x rate / 100 frames (k whole f0 frames)
// with the f0 arrays from frame k.
enum { LG_TUNE_PSOLA = 0, LG_TUNE_WORLD = 1 };
// OR into `engine` for lg_tune_create to build an engine that did not pass its gate (gate tests
// only; the app never sets it).
enum { LG_TUNE_UNGATED = 0x100 };
typedef struct { float sourceSeconds, targetSeconds; } LGTimePoint;
typedef struct LGTuneRender LGTuneRender;
// 1 when the engine is built in and passed its gate (PSOLA: 1; WORLD: see TuneRender.cpp).
int lg_tune_available(int engine);
// rate 8 000...192 000, channels 1 or 2, maxSeconds 1...7 200 (the longest source a render takes).
// NULL on bad arguments or when the engine is not available.
LGTuneRender *lg_tune_create(double rate, int channels, int engine, int maxSeconds);
// Renders `frames` of `source` (interleaved) into `out` (interleaved, `capacity` frames).
//   sourceHz, voiced  f0Frames values each; a frame is voiced when sourceHz > 0 and voiced >= 0.5
//                     (voiced NULL = every frame with sourceHz > 0).
//   targetHz          per source f0 frame, the pitch the voice should have there; 0 = keep the
//                     source (NULL = keep everywhere). Ignored on unvoiced frames.
//   formantSemitones  per source f0 frame, -12...12 (NULL = 0).
//   timeMap           (sourceSeconds, targetSeconds) points, both strictly increasing; linear
//                     between them and slope 1 outside (NULL or 0 points = identity). One point is
//                     a pure shift.
// The output has round(map(frames)) frames (capped at capacity); target samples before map(0)
// are silent. Returns the frames written (0 on failure: bad arguments or frames > maxSeconds).
int lg_tune_render(LGTuneRender *r, const float *source, int frames, const float *sourceHz, const float *voiced, int f0Frames,
                   const float *targetHz, const float *formantSemitones, const LGTimePoint *timeMap, int timePoints,
                   float *out, int capacity);                               // targetHz 0 = keep the source there
void lg_tune_destroy(LGTuneRender *r);
// Analysis marks (sample positions), one per period of the voiced parts of the mono x: the peaks of
// x low-passed at 1.5 f0 (zero phase), anchored mid-run and stepped by the f0 track (sourceHz,
// 100 fps, 0 = unvoiced). Returns the marks written, or the count with a NULL marks.
int lg_pitch_marks(const float *x, int frames, double rate, const float *sourceHz, int f0Frames, int32_t *marks, int capacity);
// F1 and F2 (Hz, pairs) per 10 ms frame (frame k at k x 10 ms) from LPC order 18 at 16 kHz (30 ms
// Hamming window, pre-emphasis 0.97, 100 Hz Gaussian lag window; poles above 150 Hz with a
// bandwidth under 400 Hz; 0, 0 when quieter than about -60 dBFS or fewer than two poles): a formant
// proxy for tests and the graph, reliable while f0 stays well under F1. Returns the pairs written,
// or the frame count with a NULL f1f2.
int lg_formants(const float *x, int frames, double rate, float *f1f2, int capacity);  // LPC proxy, for tests and the graph
#ifdef __cplusplus
}
#endif
#endif
