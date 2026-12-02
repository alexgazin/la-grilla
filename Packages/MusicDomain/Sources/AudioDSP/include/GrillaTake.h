#ifndef GRILLA_TAKE_H
#define GRILLA_TAKE_H
#include <stdint.h>
#include "GrillaKernel.h"
#ifdef __cplusplus
extern "C" {
#endif
// 60 · Take files and streaming SHA-256 (TakeFile.cpp and AssetHash.cpp, group K). Control and
// worker threads; the stream reader thread streams the takes a submit names (lg_audio_submit2).
//
// Build-60 takes are CAF LPCM, Int24 packed or Float32, little- or big-endian, 1 or 2 channels
// interleaved, 44.1 or 48 kHz, up to 600.25 s. They play from disk through the take stream slots
// (lg_take_stream_config): nothing new is held in RAM. Build 54/59 takes (mono Float32, at most
// 120.25 s) keep their in-memory path (lg_audio_create).

// Header only: rate, channels (1 or 2), bits (16, 24 or 32), isFloat, bigEndian, frames and the byte
// offset of frame 0. Returns 1 for a playable take file, 0 for anything else (missing, damaged,
// truncated, compressed, more than 2 channels, frames beyond the data). Step 0: implemented.
typedef struct { int32_t rate, channels, bits, isFloat, bigEndian; int64_t frames, dataOffset; } LGTakeInfo;
int lg_take_check(const char *path, LGTakeInfo *info);                      // header only
// A read-only, reference-counted handle (as LGStreamFile): close drops the caller's reference; a
// submitted clip keeps its own, released by the reader thread. Step 0: open checks the header and
// keeps the file open; nothing streams it yet.
LGTakeFile *lg_take_open(const char *path, LGTakeInfo *info); void lg_take_close(LGTakeFile *file);
// Take stream slots, ring and refill chunk in frames (48, 16384, 4096): float rings, stereo
// capacity, the reader thread and the synchronous offline mode of GrillaStream.h. Control thread,
// before rendering. Step 0: returns 0 (not available yet).
int lg_take_stream_config(LGKernel *k, int slots, int ringFrames, int chunkFrames);   // 48, 16384, 4096
// Streaming SHA-256 for files too large to read at once (the digest equals lg_sha256 of the same
// bytes). begin allocates; end writes 64 lowercase hex digits and a NUL, frees the state and
// returns 1 (0 for a NULL digest buffer; the state is freed either way). Step 0: implemented.
typedef struct LGSha256 LGSha256;
LGSha256 *lg_sha256_begin(void); int lg_sha256_update(LGSha256 *s, const uint8_t *data, int32_t count); int lg_sha256_end(LGSha256 *s, char hex[65]);
// Float32 CAF renders (tune renders, harmonies), little-endian: written to `path`.partial and
// renamed into place by end, which also gives the file's SHA-256; cancel removes the partial file.
// 1 or 2 channels, 8...192 kHz. Step 0: implemented.
typedef struct LGTakeWriter LGTakeWriter;                                  // Float32 CAF renders; temp file + rename
LGTakeWriter *lg_take_write_begin(const char *path, int32_t rate, int32_t channels);
int lg_take_write(LGTakeWriter *w, const float *interleaved, int32_t frames);
int lg_take_write_end(LGTakeWriter *w, char sha256Hex[65]); void lg_take_write_cancel(LGTakeWriter *w);
#ifdef __cplusplus
}
#endif
#endif
