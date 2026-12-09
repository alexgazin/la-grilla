#ifndef GRILLA_PACK_H
#define GRILLA_PACK_H
#include <stdint.h>
#include "GrillaKernel.h"
#ifdef __cplusplus
extern "C" {
#endif
// 59 · Full packs on disk (PackDecode.cpp). Control or background thread only, never the audio
// thread.
//
// A pack downloads compressed (AAC on the iPhone; FLAC is accepted for Linux tests and lossless
// packs) and is decoded once, at install, into a page-aligned Int16 cache per instrument:
// Application Support/SoundPacks/<pack>/v<version>/<instrument>.lgs3 (excluded from backup).
// .lgs3 v1 layout (little-endian): a 64-byte header (magic "LGS3", u32 version 1, rate, channels 1
// or 2, zone count, headFrames, flags, table offset 64, u64 pcmFrames, residentFrames, fileBytes,
// u32 FNV-1a of the header's first 56 bytes and the table), the zone table at 64 (64 bytes per
// zone: the LGSampleZone3 fields, offset = resident frames before the zone, fileOffset 4 KiB
// aligned), then Int16 PCM, interleaved L R when stereo, every zone starting on a 4 KiB page. A zone
// of at most 1 s (or with a loop) stays whole in memory; a longer zone keeps a headMs head and
// streams the rest (GrillaStream.h).
//
// pcmSha256Hex receives the SHA-256 of the cache's PCM (every zone's frames in table order, LE
// Int16, interleaved), 64 lowercase hex digits and a NUL. For FLAC it must equal the manifest's
// pcmSha256 exactly (the whole stream when, as the pipeline writes them, the zones are its
// consecutive pieces in table order); for AAC the decoders differ (AudioToolbox vs ffmpeg), so the
// installer checks the downloaded file's sha256 and keeps this value as the cache's own checksum
// (installed.json).

// FLAC (16-bit mono or stereo, 8…96 kHz) + the instrument's zone JSON → .lgs3. The JSON is the
// pipeline's manifest: "zones" (required) is an array of objects with "pitch", "top" (or
// "velocityTop"), "start" (or "offset": the zone's first frame in the FLAC stream), "frames", and
// optionally "variant", "kind" (0/1 or "note"/"release"), "loopStart", "loopEnd", "tuneCents",
// "gainDB"; optional top-level "rate" and "channels" must match the FLAC; "flags" (the LG_V3_* bits
// 1, 2, 4; 16 and 8 are decided by the FLAC and the writer) or "kit", "hermite",
// "ringsOut" (true) or "interpolation": "hermite" set the bank flags. Other keys are ignored.
// headMs: resident head per streamed zone (200). Returns 1 on success; a failure leaves no file at
// outPath.
int lg_pack_decode(const char *flacPath, const char *zoneJSONPath, const char *outPath, int headMs, char pcmSha256Hex[65]);

// PCM → .lgs3, for PCM the caller decoded (the app: AAC through AudioToolbox with an Int16
// interleaved client format; tests: WAV or FLAC). begin writes to a temporary file next to outPath;
// end renames it into place, so a crash never leaves a half cache under the final name.
// flags: LG_V3_RINGS_OUT, LG_V3_HERMITE, LG_V3_KIT (STREAMED and STEREO are set by the writer). NULL
// for invalid values or when the temporary file cannot be created (e.g. a missing folder).
typedef struct LGPackWriter LGPackWriter;
LGPackWriter *lg_pack_write_begin(const char *outPath, int32_t rate, int32_t channels, int32_t zoneCount, int32_t headMs, int32_t flags);
// zone != NULL starts the next zone (zones in table order; zone->frames is its whole length,
// offset/residentFrames/fileOffset are filled in by the writer) and appends `frames` interleaved
// frames of it; zone == NULL appends more frames to the current zone (chunked decoding). channels
// must equal begin's. Returns 1, or 0 when the data does not fit the table (the writer stays open
// for lg_pack_write_cancel).
int lg_pack_write_zone(LGPackWriter *writer, const LGSampleZone3 *zone, const int16_t *pcm, int32_t frames, int32_t channels);
// Checks every zone is complete and the table follows the LGS3 rules (lg_sample_alloc_v3), writes
// the table, fsyncs, renames into place and frees the writer. Returns 1 on success; on failure the
// temporary file is deleted and the writer freed too.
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
