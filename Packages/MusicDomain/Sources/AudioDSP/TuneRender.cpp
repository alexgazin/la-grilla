// 60 · Offline resynthesis (GrillaTune.h, group T): TD-PSOLA, WORLD behind its gate and Signalsmith
// Stretch for note lengths. Step-0 stubs: no engine is available yet, so callers keep the dry take.
#include "GrillaTune.h"

int lg_tune_available(int) { return 0; }
LGTuneRender *lg_tune_create(double, int, int, int) { return nullptr; }
int lg_tune_render(LGTuneRender *, const float *, int, const float *, const float *, int, const float *, const float *, const LGTimePoint *, int,
                   float *, int) { return 0; }
void lg_tune_destroy(LGTuneRender *) {}
int lg_pitch_marks(const float *, int, double, const float *, int, int32_t *, int) { return 0; }
int lg_formants(const float *, int, double, float *, int) { return 0; }
