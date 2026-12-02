#ifndef GRILLA_PACK_H
#define GRILLA_PACK_H
#include <stdint.h>
#include "GrillaKernel.h"
#ifdef __cplusplus
extern "C" {
#endif
// 59 · Full packs on disk (group S, PackDecode.cpp). Control or background thread only, never the
// audio thread.
//
// A pack downloads compressed (AAC on the iPhone; FLAC is accepted for Linux tests and lossless
// packs) and is decoded once, at install, into a page-aligned Int16 cache per instrument:
// Application Support/SoundPacks/<pack>/v<version>/<instrument>.lgs3 (excluded from backup).
// .lgs3 layout: header (magic "LGS3", version, rate, channels 1 or 2, zone count, headFrames,
// flags), the zone table (LGSampleZone3 fields; fileOffset 4 KiB aligned), then little-endian Int16
// PCM, interleaved L R when stereo, each zone page-aligned. The kernel streams it (GrillaStream.h).
//
// pcmSha256Hex receives the SHA-256 of the cache's PCM (every zone's frames in table order, LE
// Int16, interleaved), 64 lowercase hex digits and a NUL. For FLAC it must equal the manifest's
// pcmSha256 exactly; for AAC the decoders differ (AudioToolbox vs ffmpeg), so the installer checks
// the downloaded file's sha256 and keeps this value as the cache's own checksum (installed.json).
//
// Until group S lands these are no-op stubs that return 0 / NULL.

// FLAC (+ the instrument's zone JSON from the pack) → .lgs3. headMs: resident head per streamed
// zone (200). Returns 1 on success; a failure leaves no file at outPath.
int lg_pack_decode(const char *flacPath, const char *zoneJSONPath, const char *outPath, int headMs, char pcmSha256Hex[65]);

// PCM → .lgs3, for PCM the caller decoded (the app: AAC through AudioToolbox with an Int16
// interleaved client format; tests: WAV or FLAC). begin writes to a temporary file next to outPath;
// end renames it into place, so a crash never leaves a half cache under the final name.
typedef struct LGPackWriter LGPackWriter;
LGPackWriter *lg_pack_write_begin(const char *outPath, int32_t rate, int32_t channels, int32_t zoneCount, int32_t headMs, int32_t flags);
// zone != NULL starts the next zone (zones in table order; zone->frames is its whole length,
// offset/residentFrames/fileOffset are filled in by the writer) and appends `frames` interleaved
// frames of it; zone == NULL appends more frames to the current zone (chunked decoding). channels
// must equal begin's. Returns 1, or 0 when the data does not fit the table (the writer stays open
// for lg_pack_write_cancel).
int lg_pack_write_zone(LGPackWriter *writer, const LGSampleZone3 *zone, const int16_t *pcm, int32_t frames, int32_t channels);
// Checks every zone is complete, writes the table, fsyncs, renames into place and frees the writer.
// Returns 1 on success.
int lg_pack_write_end(LGPackWriter *writer, char pcmSha256Hex[65]);
// Deletes the temporary file and frees the writer.
void lg_pack_write_cancel(LGPackWriter *writer);

// Cheap launch check of a cache: header, zone-table bounds and file size (no PCM read).
typedef struct { int32_t version, rate, channels, zoneCount, headFrames, flags; int64_t pcmFrames, fileBytes; } LGPackInfo;
int lg_pack_check(const char *lgs3Path, LGPackInfo *info);
// Opens a cache as a playable bank: lg_sample_alloc_v3 with the header's flags plus `flags`
// (LG_V3_HERMITE, LG_V3_KIT), reads the resident PCM, attaches the stream for long zones and seals.
// NULL when the file is missing or damaged, or streaming is unavailable. Release with
// lg_sample_release; the bank keeps its own reference to the file.
LGSampleBank *lg_pack_load(const char *lgs3Path, int32_t flags);
#ifdef __cplusplus
}
#endif
#endif
