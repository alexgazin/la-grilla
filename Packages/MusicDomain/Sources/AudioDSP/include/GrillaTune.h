#ifndef GRILLA_TUNE_H
#define GRILLA_TUNE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// 60 · Offline resynthesis (TuneRender.cpp, group T): graph edits, harmonies and doubles rendered
// from the singer's own voice. Worker thread only, never the audio thread; create allocates for
// maxSeconds, render never allocates. f0 is at 100 fps from lg_voice_frames (GrillaVoice.h).
//
// Engines: LG_TUNE_PSOLA, our own TD-PSOLA (the default, within +-5 semitones), and LG_TUNE_WORLD,
// WORLD's CheapTrick, D4C and Synthesis fed with our f0 ("studio quality": larger shifts and formant
// edits) behind the day-5 gate. Note-length edits use Signalsmith Stretch through the time map.
// The live tune insert is LGLiveTune in GrillaKernel.h.
enum { LG_TUNE_PSOLA = 0, LG_TUNE_WORLD = 1 };
typedef struct { float sourceSeconds, targetSeconds; } LGTimePoint;
typedef struct LGTuneRender LGTuneRender;
// 1 when the engine is built in and passed its gate. Step 0: 0 for both.
int lg_tune_available(int engine);
// NULL on bad arguments or when the engine is not available. Step 0: NULL.
LGTuneRender *lg_tune_create(double rate, int channels, int engine, int maxSeconds);
// Renders `frames` of `source` (interleaved) into `out` with the pitch following targetHz (per f0
// frame; 0 = keep the source there), formantSemitones per f0 frame (NULL = 0) and the monotonic time
// map (NULL, 0 = identity). Returns the frames written (0 on failure).
int lg_tune_render(LGTuneRender *r, const float *source, int frames, const float *sourceHz, const float *voiced, int f0Frames,
                   const float *targetHz, const float *formantSemitones, const LGTimePoint *timeMap, int timePoints,
                   float *out, int capacity);                               // targetHz 0 = keep the source there
void lg_tune_destroy(LGTuneRender *r);
// Analysis marks, one per period of the voiced parts (frames), for tests and the graph.
int lg_pitch_marks(const float *x, int frames, double rate, const float *sourceHz, int f0Frames, int32_t *marks, int capacity);
// F1 and F2 (Hz, pairs) per 10 ms frame from LPC order 18 at 16 kHz: a formant proxy for tests and
// the graph. Returns the pairs written.
int lg_formants(const float *x, int frames, double rate, float *f1f2, int capacity);  // LPC proxy, for tests and the graph
#ifdef __cplusplus
}
#endif
#endif
