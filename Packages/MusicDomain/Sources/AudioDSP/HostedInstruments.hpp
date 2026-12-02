#pragma once
// 61 · Hosted instrument slots inside the kernel (BUILD61_ARCHITECT §A3.2; group A owns this file,
// HostedInstruments.cpp, GrillaHosted.h and the hooks in GrillaKernel.cpp).
//
// GrillaKernel.cpp owns a `Slots *` (made in lg_create, freed in lg_destroy) and calls the functions below;
// the C API of GrillaHosted.h forwards to them. Every render-thread call is gated by the kernel's `hostedOn`,
// which is what blockStart returned for the block: false while no slot is attached, so the classic path runs
// bit-identically. Render-thread functions never allocate, lock or do I/O.
//
// Step 0: create returns nullptr (no slot can attach), blockStart answers false, the rest do nothing.
#include "GrillaHosted.h"
#include <cstdint>

namespace grilla::hosted {

struct Slots;

// Control thread.
Slots *create(double sampleRate);
void destroy(Slots *slots);
int attach(Slots *slots, int32_t slot, uint64_t identity, int32_t latencyFrames, int32_t tailFrames, LGHostedRender render, void *context);
int detach(Slots *slots, int32_t slot);
int released(const Slots *slots, int32_t slot);
int compensation(const Slots *slots);
int stats(const Slots *slots, int32_t slot, LGHostedStats *out);

// Render thread, at block start: adopts attaches and detaches and maps each slot's identity to a track index
// (`identities[t]` = the track keys of the adopted project, `count` of them). True while a slot is attached.
bool blockStart(Slots *slots, const uint64_t *identities, int count);
// Render thread, while hostedOn: whether `track` plays through a slot (no voice is made for it then).
bool owns(const Slots *slots, int track);
// Render thread, while hostedOn: a note for a hosted track (sequencer, arpeggio, previews, pads as GM notes),
// its note-off `durationSeconds` later from the fixed off table; `rendered` is the kernel's frame counter.
void noteOn(Slots *slots, int track, int pitch, int pad, int velocity, double durationSeconds, int64_t rendered);
// Live MIDI for a hosted track (note on/off, pitch bend, CC64, CC1), at the frame it is due.
void midi(Slots *slots, int track, uint8_t status, uint8_t data1, uint8_t data2, int64_t rendered);
// All notes off on stop, seek, loop seam, panic and detach.
void allNotesOff(Slots *slots);
// After sample `rendered` was produced: on a sub-block boundary ((rendered + 1) % LG_HOSTED_SUBBLOCK == 0)
// calls every attached slot's render function with the sub-block's events and `transport`.
void subBlock(Slots *slots, const LGHostedTransport &transport, int64_t rendered);
// Per sample at the room/master stage: delays the internal sum (left, right and the reverb send) by
// D = LG_HOSTED_SUBBLOCK + the largest latency, then adds the hosted strips (read 128 + Lmax − L frames late).
void mix(Slots *slots, float &left, float &right, float &send);

}
