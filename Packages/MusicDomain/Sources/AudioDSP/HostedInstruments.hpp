#pragma once
// 61 · Hosted instrument slots inside the kernel (BUILD61_ARCHITECT §A3.2; group A owns this file,
// HostedInstruments.cpp, GrillaHosted.h and the hooks in GrillaKernel.cpp).
//
// GrillaKernel.cpp owns a `Slots *` (made in lg_create, freed in lg_destroy) and calls the functions below;
// the C API of GrillaHosted.h forwards to them. Every render-thread call except blockStart and safePoint is
// gated by the kernel's `hostedOn`, which is what blockStart (or safePoint) answered: false while no slot is
// attached, so the classic path runs bit-identically. Render-thread functions never allocate, lock or do I/O;
// the rings are allocated by attach on the control thread before the render thread can see the slot.
//
// Per sample, while hostedOn, the kernel runs:
//
//     trigger / midiEvent of an owned track  → noteOn / midi           (no voice is made)
//     after the sequencer of the frame       → transport (first frame of a sub-block)
//     every 64 frames                        → control (pitch bend, CC1 of each owned track)
//     before the track dynamics              → strips: each slot's output, read 128 + Lmax − L frames late,
//                                              into its track bus (mid) and `side`; the routed-track mask
//     in the dynamics                        → sidechain: the kick envelope D frames late for routed tracks
//     at the room stage                      → mix: the internal sum (left, right, room send, delay send and
//                                              the metronome cue) D frames late, then the routed strips
//     at the end of the frame                → subBlock: on a 128-frame boundary, each slot's render call
#include "GrillaHosted.h"
#include <cstdint>

namespace grilla::hosted {

struct Slots;

// Control thread (one caller at a time per kernel, like every other control API).
Slots *create(double sampleRate);
void destroy(Slots *slots);
int attach(Slots *slots, int32_t slot, uint64_t identity, int32_t latencyFrames, int32_t tailFrames, LGHostedRender render, void *context);
int detach(Slots *slots, int32_t slot);
int released(const Slots *slots, int32_t slot);
int compensation(const Slots *slots);
int stats(const Slots *slots, int32_t slot, LGHostedStats *out);
// lg_hosted_tracks: the identity of each track index for snapshots without project tracks (exports).
int tracks(Slots *slots, const uint64_t *identities, int32_t count);

// Render thread, at block start: adopts attaches and detaches and maps each slot's identity to a track index.
// `identities`/`count` are the track keys of the adopted project (nullptr: the lg_hosted_tracks table). A change of
// D (and a slot that needs one) is adopted only while `stopped` (then on any frame of the block, see mix), when the
// block starts with a `seek`, or at a loop seam. True while a slot is attached or D is still fading.
bool blockStart(Slots *slots, const uint64_t *identities, int count, bool stopped, bool seek, int64_t rendered);
// Render thread, at a loop seam: a safe point inside the block (same answer as blockStart).
bool safePoint(Slots *slots, const uint64_t *identities, int count, int64_t rendered);
// Render thread, while hostedOn: the adopted project changed (another snapshot): re-map identities to tracks.
void remap(Slots *slots, const uint64_t *identities, int count);
// Render thread, while hostedOn: whether `track` plays through an active slot (no voice is made for it then).
bool owns(const Slots *slots, int track);
// Render thread, while hostedOn: a note for an owned track (sequencer, arpeggio, previews, pads as GM notes on
// channel 10), its note-off `durationSeconds` later from the fixed off table; `rendered` is the frame.
void noteOn(Slots *slots, int track, int pitch, int pad, int velocity, double durationSeconds, int64_t rendered);
// Live MIDI for an owned track (note on/off, pitch bend, CC64, CC1, …) as it is, at the frame it is due.
void midi(Slots *slots, int track, uint8_t status, uint8_t data1, uint8_t data2, int64_t rendered);
// The track's pitch bend (14-bit, 8192 = none) and modulation (CC1, 0…127); sent only when they change.
void control(Slots *slots, int track, int bend, int modulation, int64_t rendered);
// All notes off at `rendered`: `everything` (stop, panic, a new layout) also releases live notes and the
// sustain pedal; otherwise (seek, start, a new snapshot, the loop seam) the sequenced notes only.
void allNotesOff(Slots *slots, bool everything, int64_t rendered);
// Whether the transport of the sub-block holding `rendered` still has to be captured.
bool wantsTransport(const Slots *slots, int64_t rendered);
void transport(Slots *slots, const LGHostedTransport &transport, int64_t rendered);
// Per sample, before the dynamics: adds each slot's output (mid) to its track's bus and writes the side;
// returns the mask of the tracks whose strips go to the hosted sum.
int strips(Slots *slots, float *buses, float *side, int64_t rendered);
// Per sample, in the dynamics: records the kick envelope and answers it D frames late.
float sidechain(Slots *slots, float envelope, int64_t rendered);
// Per sample at the room stage: the internal sum, its sends and the cue wait D frames (10 ms crossfade when D
// changes), then the hosted strips (`hostedLeft/Right/Send`) join.
void mix(Slots *slots, float &left, float &right, float &send, float &delaySend, float &cue,
         float hostedLeft, float hostedRight, float hostedSend, int64_t rendered);
// After sample `rendered` was produced: on a sub-block boundary ((rendered + 1) % LG_HOSTED_SUBBLOCK == 0)
// calls every playing slot's render function with the sub-block's events and transport.
void subBlock(Slots *slots, int64_t rendered);

}
