#ifndef GRILLA_FRONT_H
#define GRILLA_FRONT_H
#include <stdint.h>
#include "GrillaKernel.h"
#ifdef __cplusplus
extern "C" {
#endif
// 61 · The render front (BUILD61_ARCHITECT §A1.8, §A2.6; group P owns this header and RenderFront.cpp, group J
// schedules the room's start and stop through it). It sits between the audio callback and the kernel and
// does two things, both outside GrillaKernel.cpp:
// - a scheduled start or stop at a host time: the block is split at that exact frame and lg_seek/lg_play are
//   called between the two lg_render_midi calls (the kernel adopts commands at block start, so the start is
//   sample-exact);
// - practice: the whole studio output time-stretched (rate 0.5…1, transpose −6…+6 semitones) with
//   Signalsmith Stretch, so MIDI parts follow the speed and audio keeps its pitch. Never written to the
//   project, its history or an export.
// A NULL front, or one with nothing scheduled and practice off, calls lg_render_midi straight through:
// bit-identical to build 60.
//
// Names: the speech front of SpeechDSP already owns lg_front_* (GrillaSpeech.h), so the render front is
// LGRenderFront / lg_render_front_* (the architect's lg_front_* names, renamed in step 0).
//
// Step 0: lg_render_front_create allocates the front; every front is idle (lg_render_front_schedule and
// lg_render_front_practice refuse anything but "off", lg_render_front_gain accepts only 0 dB), so lg_render_front_render
// is always the straight-through path. Group P replaces the body of RenderFront.cpp.
typedef struct LGRenderFront LGRenderFront;
// Control thread. maxFrames: the largest block the audio callback renders (4096 at most).
LGRenderFront *lg_render_front_create(double sampleRate, int maxFrames);
// Room start/stop at a host time (mach_absolute_time units): play 1 seeks to `tick` and starts there,
// play 0 stops there. Returns 1 when scheduled.
int lg_render_front_schedule(LGRenderFront *f, uint64_t hostTime, double tick, int play);
// Practice: rate 0.5…1 and semitones −6…+6; click 1 writes the front's own metronome at output rate;
// cheaper 1 picks Signalsmith's cheaper preset (A13). rate 1 with semitones 0 turns practice off.
// Returns 1, 0 = refused (off).
int lg_render_front_practice(LGRenderFront *f, float rate, float semitones, int click, int cheaper);
// "Sound on host only": guests mute their output (−inf … 0 dB; 0 = as is, bit-identical).
int lg_render_front_gain(LGRenderFront *f, float gainDB);
// The tick heard now: the kernel's tick with the stretcher's input latency removed (lg_tick when idle).
double lg_render_front_position(LGRenderFront *f, LGKernel *k);
// Rendering thread. NULL or idle → lg_render_midi(k, hub, hostTime, hostTicksPerSecond, left, right,
// frames), bit-identical. No allocation, locks or I/O.
void lg_render_front_render(LGRenderFront *f, LGKernel *k, LGMIDIHub *hub, uint64_t hostTime, double hostTicksPerSecond,
                     float *left, float *right, int frames);
// Control thread, once the audio callback no longer renders through it.
void lg_render_front_destroy(LGRenderFront *f);
#ifdef __cplusplus
}
#endif
#endif
