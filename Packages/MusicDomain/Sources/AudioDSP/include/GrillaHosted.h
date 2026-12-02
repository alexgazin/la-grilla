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
// A track with a playing slot creates no voices: the kernel records its note-ons and note-offs (from the
// sequencer, the arpeggio, previews, pads as GM notes on channel 10 and live MIDI as it comes), pitch bend
// and CC1 (the track bend, note curves on mono tracks; at most one each per 64 frames), CC64 (live MIDI) and,
// every LG_HOSTED_SUBBLOCK frames counted from the start of the render (frames 128n … 128n + 127), calls the
// slot's render function once with that sub-block's events. While any slot plays, every other source (the
// tracks without a slot, the audio lanes after their strips, the reverb and delay sends and the metronome)
// is delayed by D = LG_HOSTED_SUBBLOCK + the largest latency, and each slot's output is read
// LG_HOSTED_SUBBLOCK + Lmax − L frames after its sub-block, so all of them line up. The slot's stereo output
// goes through its track: the mid (L+R)/2 through the track's chain (sidechain read D frames late, drive,
// crush, performance FX, EQ, fader, automation, pan, room send), the side (L−R)/2 × the fader × √½ added after
// the pan. With no slot attached D = 0 and the kernel renders bit-identically to build 60.
//
// Live = export: the sub-block grid is absolute (render frames), so blocks of any size give the same calls;
// OfflineRenderer attaches offline instances with the same identities and drops lg_hosted_compensation frames.
//
// Fallback F1 (BUILD61 §3: the engine-level mix, volume and pan only, when calling the unit from the render
// callback fails its check) uses the same slots: attach with latencyFrames = the I/O buffer + the unit's latency −
// LG_HOSTED_SUBBLOCK (at least 0) and a render function that hands each event to the unit's AVAudioUnit node at
// sample time transport->sampleTime + event.frame + the I/O buffer, writes silence and returns 1. The track then
// makes no voices, the internal mix waits D frames on the same line, and the node (on the main mixer) lines up.
//
// When a change of D is heard: while the transport is stopped, on the first rendered frame if the mix (before
// the room) has been silent since the slot was attached, else once the kernel's internal line holds D frames (it
// starts filling when a slot is attached: at most 8,320 frames, 173 ms at 48 kHz), on an exact frame whatever the
// block size; while it plays, at the next seek (lg_seek) or loop seam; always with a 10 ms crossfade between the
// two delays. So an export that attaches while stopped and renders at least 10 ms before lg_play (OfflineRenderer
// renders 50 ms) has D in force, crossfade over, at the song's first frame.
// A slot whose latency fits under the D in force starts at once (at the next block); one that needs a larger D
// waits, and its track plays its built-in stand-in until then. A detached slot gets all notes off, fades out
// over 10 ms while its unit still renders, then the render thread lets go of its context.
enum { LG_HOSTED_SUBBLOCK = 128, LG_HOSTED_SLOTS = 4, LG_HOSTED_EVENTS = 512, LG_HOSTED_MAX_LATENCY = 8192 };

// One MIDI 1.0 event of the sub-block: frame 0…127 inside it, in time order (at one frame, the due note-offs
// first); status with the channel; cable 0.
typedef struct { int32_t frame; uint8_t status, data1, data2, cable; } LGHostedEvent;

// The transport at the sub-block's first frame (the trampoline turns it into the unit's
// musicalContextBlock and transportStateBlock). bpm includes the room's tempo trim; beat = tick / 960;
// sampleTime = the sub-block's first render frame (monotonic, 128n); playing is 0 during a count-in;
// `changed` is 1 on the first sub-block after a start, stop, seek or loop seam, and on a slot's first call.
typedef struct { double bpm, beat, loopStartBeat, loopEndBeat; int64_t sampleTime; int32_t playing, looping, changed; } LGHostedTransport;

// Rendering thread; once per sub-block per playing slot, after the kernel sequenced it. Writes `frames` (128)
// samples into left and right and returns 1, or 0 on failure (the kernel then writes silence and counts it;
// non-finite samples count as a failure too). No allocation, locks or I/O. A slot that holds no notes, gets no
// events and has been silent (≤ −120 dBFS) for max(tail, 2048) frames sleeps: the kernel skips the call and
// writes zeros (stats.sleeps) until the next event or transport change; sampleTime stays absolute.
typedef int (*LGHostedRender)(void *context, int32_t slot, const LGHostedTransport *transport,
                              const LGHostedEvent *events, int32_t count, float *left, float *right, int32_t frames);

// Control thread (calls on one kernel are serialized, like every other control API). The slot plays the
// track with `identity`: the identity of its LGProjectTrack (live), or the lg_hosted_tracks entry (exports);
// latency and tail in frames (latency 0…LG_HOSTED_MAX_LATENCY). Returns 1, or 0 when the slot is out of
// range, still attached or not yet released, the identity is 0 or another attached slot's, the latency is out
// of range, the render function is NULL, or the rings could not be allocated.
int lg_hosted_attach(LGKernel *k, int32_t slot, uint64_t identity, int32_t latencyFrames, int32_t tailFrames,
                     LGHostedRender render, void *context);
// Sends all notes off (CC64 0, CC123 and an off for every held key) and fades the slot out; the render thread
// lets go of the context about 10 ms later. A slot the render thread never adopted is released at once.
// Returns 1, or 0 for a slot that is not attached.
int lg_hosted_detach(LGKernel *k, int32_t slot);
// 1 once the render thread no longer uses the slot's context (then the control thread may free it). A slot
// never attached answers 1. While the audio callback is not running the answer cannot change.
int lg_hosted_released(LGKernel *k, int32_t slot);
// D in frames that the attached slots ask for (0 while none is attached); OfflineRenderer drops this many
// frames at the start. Recording live play subtracts it (the notes land where they were heard).
int lg_hosted_compensation(LGKernel *k);
// Per slot since its attach: render calls, failed calls, events delivered, events dropped (queue or note-off
// table full), sleeping sub-blocks, the slowest call, calls slower than half a sub-block (the host's overload
// rule) and the total time of all calls (Δtotal / Δcalls = the mean over any window).
typedef struct { uint64_t calls, failures, events, dropped, sleeps; uint32_t worstMicroseconds; uint64_t slow, totalMicroseconds; } LGHostedStats;
int lg_hosted_stats(LGKernel *k, int32_t slot, LGHostedStats *stats);
// The identity of each track index (LGNote.track) for snapshots submitted without project tracks (lg_submit,
// lg_submit_samples*: the export path). A snapshot with project tracks names its tracks itself. count 0…8.
int lg_hosted_tracks(LGKernel *k, const uint64_t *identities, int32_t count);

// Tempo trim for the room (0.998…1.002, re-based at the next block without a tick jump; 1 = bit-identical):
// the transport, note starts, the arpeggio and repeat grids, the MIDI clock and the audio clips follow the trimmed
// tempo (note lengths stay in seconds: 0.2 % at most); the slots see bpm × trim.
// Returns 0 for any other ratio. And a lock-free sample of where the transport was at the last block start
// (host time of that block, the tick it started on, whether it was playing).
int lg_tempo_trim(LGKernel *k, double ratio);
typedef struct { uint64_t hostTime; double tick; int32_t playing; } LGTransportSample;
int lg_transport_sample(LGKernel *k, LGTransportSample *sample);
#ifdef __cplusplus
}
#endif
#endif
