#ifndef GRILLA_STREAM_H
#define GRILLA_STREAM_H
#include <stdint.h>
#include "GrillaKernel.h"
#ifdef __cplusplus
extern "C" {
#endif
// 59 · Disk streaming for full packs (StreamEngine.cpp; the voice ↔ slot hooks live in
// GrillaKernel.cpp).
//
// A streamed LGS3 bank keeps a resident head of every long zone (200 ms; zones of at most 1 s stay
// whole) and reads the rest of the zone from its .lgs3 cache with pread on one reader thread, into
// fixed SPSC rings (one slot per streamed voice, preallocated by lg_stream_config). The audio
// thread only does atomic loads and stores and indexed reads; it never blocks, allocates, frees or
// does I/O: a streamed voice takes a bank reference at trigger and hands it back to the reader,
// which releases it. A 49th stream steals a streamed voice (one in its release first, then the
// quietest). An underrun fades the voice out over 5 ms from its last sample and retires it (never a
// stutter). Offline rendering (lg_stream_start(k, 0)) fills synchronously on the render thread:
// deterministic, never underruns, byte-identical to a live render without underruns. Without
// lg_stream_config/lg_stream_start a streamed voice plays its resident head and then fades.

typedef struct LGStreamFile LGStreamFile;
// A read-only, reference-counted handle on a .lgs3 cache (control thread). Close drops the
// caller's reference; banks that attached it keep theirs. POSIX keeps an unlinked open file
// readable, so a pack removed while it plays never breaks a read.
LGStreamFile *lg_stream_open(const char *path);
void lg_stream_close(LGStreamFile *file);
// Before lg_sample_seal, on a bank allocated with LG_V3_STREAMED. Returns 1 on success.
int lg_sample_attach_stream(LGSampleBank *bank, LGStreamFile *file);
// Stream slots (1…64), ring and refill chunk in frames (powers of two; chunk ≤ ring / 2): 48, 32768,
// 8192. Allocates the rings (stereo capacity, 6 MB for the defaults, touched only when used); control
// thread, before rendering. Configuring again only succeeds with the same values. Returns 0 if
// invalid or unavailable.
int lg_stream_config(LGKernel *k, int maxStreams, int ringFrames, int chunkFrames);
// 1: a live reader thread (polls every 2 ms while a stream is active, else every 10 ms); 0:
// synchronous (offline export: the render thread reads what it needs, so never call it on a live
// audio thread). Control thread, before rendering. Returns 1 when streaming is available.
int lg_stream_start(LGKernel *k, int threaded);
// underruns: voices cut because the ring was empty; requests: streams started; bytesRead: bytes
// the filler read; active / peak: streams sounding at the end of the last block / at most;
// worstMarginMs: the smallest lead the live reader kept over a playing stream (0 until measured).
typedef struct { uint64_t underruns, requests, bytesRead; uint32_t active, peak; float worstMarginMs; } LGStreamStats;
// Counters since lg_stream_config (any thread, lock-free). Returns 1 and fills *stats (zeros
// without a stream engine).
int lg_stream_stats(LGKernel *k, LGStreamStats *stats);
// Tests only (fault injection): the reader waits readDelayMicroseconds before each pass over the
// slots, as if every read took that long; failReads 1 makes every read fail (a damaged cache).
// 0, 0 is the normal behaviour. Returns 0 without a stream engine or for invalid values.
int lg_stream_debug(LGKernel *k, int readDelayMicroseconds, int failReads);
#ifdef __cplusplus
}
#endif
#endif
