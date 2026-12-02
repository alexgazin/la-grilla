#ifndef GRILLA_HOSTED_H
#define GRILLA_HOSTED_H
#include <stdint.h>
#include "GrillaKernel.h"
#ifdef __cplusplus
extern "C" {
#endif
// 61 · Hosted instruments (AUv3) played by the kernel's sequencer (BUILD61_ARCHITECT §A3.2; group A owns
// this header, HostedInstruments.hpp/.cpp and their hooks in GrillaKernel.cpp; group U hosts the units).
//
// A track with an attached slot creates no voices: the kernel records its note-ons and note-offs (from the
// sequencer, the arpeggio, previews, pads as GM notes and live MIDI), pitch bend, CC64 and CC1 for the
// current sub-block and, every LG_HOSTED_SUBBLOCK frames counted from the start of the render, calls the
// slot's render function. While any slot is attached every other source is delayed by
// D = LG_HOSTED_SUBBLOCK + the largest attached latency, so all of them line up; with no slot attached
// D = 0 and the kernel renders bit-identically to build 60.
//
// Step 0: every function below is a stub that refuses (returns 0) except where the call asks for the
// classic path: lg_hosted_compensation answers 0, lg_hosted_released answers 1 for a slot that was never
// attached, lg_tempo_trim accepts exactly 1. Group A replaces the stubs.
enum { LG_HOSTED_SUBBLOCK = 128, LG_HOSTED_SLOTS = 4, LG_HOSTED_EVENTS = 512, LG_HOSTED_MAX_LATENCY = 8192 };

// One MIDI 1.0 event of the sub-block: frame 0…127 inside it; status with the channel; cable 0.
typedef struct { int32_t frame; uint8_t status, data1, data2, cable; } LGHostedEvent;

// The transport at the sub-block's first frame (the trampoline turns it into the unit's
// musicalContextBlock and transportStateBlock). sampleTime is monotonic from the start of the render;
// `changed` is 1 on the first sub-block after a start, stop, seek or loop seam.
typedef struct { double bpm, beat, loopStartBeat, loopEndBeat; int64_t sampleTime; int32_t playing, looping, changed; } LGHostedTransport;

// Rendering thread; once per sub-block per attached slot, after the kernel sequenced it. Writes `frames`
// samples (silence on failure) and returns 1, or 0 on failure (counted). No allocation, locks or I/O.
typedef int (*LGHostedRender)(void *context, int32_t slot, const LGHostedTransport *transport,
                              const LGHostedEvent *events, int32_t count, float *left, float *right, int32_t frames);

// Control thread. The slot plays the track with `identity` (the identity of LGProjectTrack);
// latency and tail in frames (0…LG_HOSTED_MAX_LATENCY). While any slot is attached every other source is
// delayed by D = LG_HOSTED_SUBBLOCK + the largest latency (0 = bit-identical). Returns 1, or 0 when the
// slot, identity or values are invalid.
int lg_hosted_attach(LGKernel *k, int32_t slot, uint64_t identity, int32_t latencyFrames, int32_t tailFrames,
                     LGHostedRender render, void *context);
// Sends all-notes-off first; the render thread lets go of the context at its next block.
int lg_hosted_detach(LGKernel *k, int32_t slot);
// 1 once the render thread no longer uses the slot's context (then the control thread may free it).
int lg_hosted_released(LGKernel *k, int32_t slot);
// D in frames (0 while no slot is attached).
int lg_hosted_compensation(LGKernel *k);
typedef struct { uint64_t calls, failures, events, dropped, sleeps; uint32_t worstMicroseconds; } LGHostedStats;
int lg_hosted_stats(LGKernel *k, int32_t slot, LGHostedStats *stats);

// Tempo trim for the room (0.998…1.002, re-based at the next block without a tick jump; 1 = bit-identical)
// and a lock-free sample of where the transport was at the last block start (host time of that block, the
// tick it started on, whether it was playing).
int lg_tempo_trim(LGKernel *k, double ratio);
typedef struct { uint64_t hostTime; double tick; int32_t playing; } LGTransportSample;
int lg_transport_sample(LGKernel *k, LGTransportSample *sample);
#ifdef __cplusplus
}
#endif
#endif
