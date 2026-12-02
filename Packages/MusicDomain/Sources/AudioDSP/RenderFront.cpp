// 61 · Step 0 render front (GrillaFront.h; group P replaces the body with the scheduled start/stop and the
// Signalsmith practice stretch). Every front is idle: lg_render_front_render is the straight-through
// lg_render_midi call, bit-identical to build 60.
#include "GrillaFront.h"
#include <cmath>
#include <new>

struct LGRenderFront {
    double sampleRate;
    int maxFrames;
};

extern "C" {

LGRenderFront *lg_render_front_create(double sampleRate, int maxFrames) {
    if (!std::isfinite(sampleRate) || sampleRate < 8000 || sampleRate > 192000 || maxFrames < 1 || maxFrames > 4096) return nullptr;
    return new (std::nothrow) LGRenderFront{sampleRate, maxFrames};
}

int lg_render_front_schedule(LGRenderFront *, uint64_t, double, int) { return 0; }

int lg_render_front_practice(LGRenderFront *f, float rate, float semitones, int, int) { return f && rate == 1.f && semitones == 0.f ? 1 : 0; }

int lg_render_front_gain(LGRenderFront *f, float gainDB) { return f && gainDB == 0.f ? 1 : 0; }

double lg_render_front_position(LGRenderFront *, LGKernel *k) { return k ? lg_tick(k) : 0; }

void lg_render_front_render(LGRenderFront *, LGKernel *k, LGMIDIHub *hub, uint64_t hostTime, double hostTicksPerSecond, float *left, float *right, int frames) {
    lg_render_midi(k, hub, hostTime, hostTicksPerSecond, left, right, frames);
}

void lg_render_front_destroy(LGRenderFront *f) { delete f; }

}
