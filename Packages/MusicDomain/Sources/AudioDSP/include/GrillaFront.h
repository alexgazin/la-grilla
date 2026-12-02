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
// A NULL front, or one with nothing scheduled, practice off and 0 dB, calls lg_render_midi straight through:
// bit-identical to build 60.
//
// Names: the speech front of SpeechDSP already owns lg_front_* (GrillaSpeech.h), so the render front is
// LGRenderFront / lg_render_front_* (the architect's lg_front_* names, renamed in step 0).
//
// Practice in detail (group P):
// - the front pulls rate × frames from the kernel per block (a fractional accumulator keeps the long-term rate
//   exact) and stretches them to `frames`; both set-ups (a 0.16 s block, 4× overlap; the cheaper one for A13: 0.12 s,
//   3× overlap) are made in lg_render_front_create, so nothing is allocated while rendering;
// - a play start, a seek (lg_render_front_seek) or a jump of the transport fades the old sound out (10 ms),
//   pre-rolls the stretcher from the new place (Signalsmith's outputSeek, pulling up to 4 × frames per block
//   meanwhile) and fades in, so the music resumes at the new place without a click; the loop seam is ordinary
//   continuous input;
// - turning the stretch on or off crossfades (10 ms) between the direct and the stretched sound;
// - the click (lg_render_front_practice click 1) is the front's own, written at output rate on the beats it
//   hears (the kernel metronome stays off), and "count-in before each loop" re-arms lg_countin exactly at the
//   loop seam (lg_render_front_transport);
// - MIDI input and output keep running through the hub on the kernel's timeline; the app pauses MIDI clock out
//   while practising.
typedef struct LGRenderFront LGRenderFront;
// Control thread. maxFrames: the largest block the audio callback renders (4096 at most).
LGRenderFront *lg_render_front_create(double sampleRate, int maxFrames);
// Room start/stop at a host time (mach_absolute_time units): play 1 seeks to `tick` and starts there,
// play 0 stops there. A time already past applies at the next block's first frame. Returns 1 when scheduled.
int lg_render_front_schedule(LGRenderFront *f, uint64_t hostTime, double tick, int play);
// Practice: rate 0.5…1 and semitones −6…+6; click 1 writes the front's own metronome at output rate (it needs
// the tempo from lg_render_front_transport); cheaper 1 picks the cheaper set-up (A13). rate 1 with
// semitones 0 is no stretch (and, without click or count-in, practice off). Returns 1; 0 = refused (the
// previous settings stay).
int lg_render_front_practice(LGRenderFront *f, float rate, float semitones, int click, int cheaper);
// Practice transport facts (control thread): the song's tempo (0 = no grid: no click, no count-in), the loop the
// studio plays in ticks (end <= start: none) and "count-in before each loop" (one 4/4 bar at the seam).
// Returns 1; 0 = refused.
int lg_render_front_transport(LGRenderFront *f, double bpm, double loopStartTick, double loopEndTick, int countIn);
// A seek through the front (control thread): with the stretch on, the old sound fades out, the kernel seeks and
// the stretcher pre-rolls from `tick`; otherwise it is lg_seek at the next block. Returns 1 when queued.
int lg_render_front_seek(LGRenderFront *f, double tick);
// "Sound on host only": guests mute their output (−inf … 0 dB; 0 = as is, bit-identical).
int lg_render_front_gain(LGRenderFront *f, float gainDB);
// The tick heard now: the kernel's tick with the stretcher's latency removed (lg_tick when idle).
double lg_render_front_position(LGRenderFront *f, LGKernel *k);
// Output frames between the kernel and the speaker while stretching (input latency / rate + output latency of the
// active preset at the current rate); 0 when the stretch is off.
int lg_render_front_latency(LGRenderFront *f);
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
