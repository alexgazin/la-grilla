#ifndef GRILLA_STREAM_H
#define GRILLA_STREAM_H
#include <stdint.h>
#include "GrillaKernel.h"
#ifdef __cplusplus
extern "C" {
#endif
// 59 · Disk streaming for full packs (group S, StreamEngine.cpp; the voice ↔ slot hooks inside
// GrillaKernel.cpp are implemented by group A).
//
// A streamed LGS3 bank keeps a resident head of every long zone (200 ms) and reads the rest of the
// zone from its .lgs3 cache with pread on one reader thread, into fixed SPSC rings (one slot per
// voice, preallocated by lg_stream_config). The audio thread only does atomic loads and stores and
// indexed reads; it never blocks, allocates or does I/O. An underrun fades the voice out over
// 5 ms and retires it. Offline rendering (lg_stream_start(k, 0)) fills synchronously on the render
// thread: deterministic, never underruns, byte-identical to a live render without underruns.
//
// Until group S lands these are no-op stubs: open returns NULL, attach/config/start return 0 and
// stats report zeros, so callers keep the resident (core) tier.

typedef struct LGStreamFile LGStreamFile;
// A read-only, reference-counted handle on a .lgs3 cache (control thread). Close drops the
// caller's reference; banks that attached it keep theirs. POSIX keeps an unlinked open file
// readable, so a pack removed while it plays never breaks a read.
LGStreamFile *lg_stream_open(const char *path);
void lg_stream_close(LGStreamFile *file);
// Before lg_sample_seal, on a bank allocated with LG_V3_STREAMED. Returns 1 on success.
int lg_sample_attach_stream(LGSampleBank *bank, LGStreamFile *file);
// Stream slots, ring and refill chunk in frames: 48, 32768, 8192. Allocates; control thread, before
// lg_stream_start. Returns 0 if invalid or unavailable.
int lg_stream_config(LGKernel *k, int maxStreams, int ringFrames, int chunkFrames);
// 1: a live reader thread (polls every 2 ms while a stream is active); 0: synchronous (offline).
// Returns 1 when streaming is available.
int lg_stream_start(LGKernel *k, int threaded);
typedef struct { uint64_t underruns, requests, bytesRead; uint32_t active, peak; float worstMarginMs; } LGStreamStats;
// Counters since lg_stream_start (any thread, lock-free). Returns 1 and fills *stats.
int lg_stream_stats(LGKernel *k, LGStreamStats *stats);
#ifdef __cplusplus
}
#endif
#endif
