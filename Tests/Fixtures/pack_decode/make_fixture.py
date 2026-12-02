#!/usr/bin/env python3
"""Writes the pack_decode_test fixtures: mono.flac / mono.json and stereo.flac / stereo.json.

The PCM is integer-only (a triangle per zone and channel plus a sparse one-step LCG noise), so
Tests/pack_decode_test.cpp regenerates it exactly and checks the decoded cache sample for sample.
The zone table deliberately lists the mono release zone before the note it follows in the stream,
so the decoder has to seek. pcmSha256 is the SHA-256 of the zones' frames in table order
(little-endian Int16, interleaved), as GrillaPack.h defines it.

Usage: python3 -I Tests/Fixtures/pack_decode/make_fixture.py  (needs ffmpeg; output is committed)
"""
import hashlib
import json
import pathlib
import struct
import subprocess
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
INCREMENTS = [137, 177, 91, 231]


def zone_pcm(zone, frames, channels):
    states = [12345 + zone * 1000 + c for c in range(channels)]
    out = []
    for n in range(frames):
        for c in range(channels):
            phase = (n * (INCREMENTS[zone] + c * 9)) & 0xFFFF
            u = phase if phase < 32768 else 65535 - phase
            value = ((u * 9) >> 4) - 9216
            states[c] = (states[c] * 1103515245 + 12345) & 0x7FFFFFFF
            out.append(value + (((states[c] >> 16) & 255) == 0))
    return out


def write(name, rate, channels, zones, extra):
    # zones: (table entry dict without start, stream order index, frames)
    stream_order = sorted(range(len(zones)), key=lambda i: zones[i]["streamIndex"])
    pcm_by_zone = {}
    start = 0
    for i in stream_order:
        z = zones[i]
        pcm_by_zone[i] = zone_pcm(z["pcm"], z["frames"], channels)
        z["start"] = start
        start += z["frames"]
    stream = []
    for i in stream_order:
        stream += pcm_by_zone[i]
    table_order = []
    for i in range(len(zones)):
        table_order += pcm_by_zone[i]
    sha = hashlib.sha256(struct.pack("<%dh" % len(table_order), *table_order)).hexdigest()
    with tempfile.TemporaryDirectory() as folder:
        raw = pathlib.Path(folder) / "in.pcm"
        raw.write_bytes(struct.pack("<%dh" % len(stream), *stream))
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "s16le", "-ar", str(rate), "-ac", str(channels),
                        "-i", str(raw), "-c:a", "flac", "-compression_level", "8", "-bitexact",
                        str(HERE / (name + ".flac"))], check=True)
    table = []
    for z in zones:
        entry = {k: v for k, v in z.items() if k not in ("streamIndex", "pcm")}
        table.append(entry)
    manifest = dict(extra)
    manifest.update({"rate": rate, "channels": channels, "frames": start, "pcmSha256": sha, "zones": table})
    (HERE / (name + ".json")).write_text(json.dumps(manifest, indent=1) + "\n")


write("mono", 48000, 1, [
    {"pitch": 60, "top": 127, "variant": 0, "kind": 0, "frames": 9600, "streamIndex": 0, "pcm": 0},
    {"pitch": 64, "top": 127, "variant": 0, "kind": 1, "frames": 14400, "streamIndex": 2, "pcm": 2, "gainDB": -3.0},
    {"pitch": 64, "top": 127, "variant": 0, "kind": 0, "frames": 52800, "streamIndex": 1, "pcm": 1, "tuneCents": 4.5},
    {"pitch": 72, "top": 127, "variant": 0, "kind": 0, "frames": 30000, "streamIndex": 3, "pcm": 3,
     "loopStart": 8000, "loopEnd": 26000},
], {"id": "fixture-mono", "codec": "flac", "source": {"collection": "synthetic", "licence": "CC0-1.0"},
    "digest": [{"peakDB": -1.5}, {"peakDB": -2.0}], "note": "café \"quoted\""})

write("stereo", 22050, 2, [
    {"pitch": 50, "velocityTop": 127, "variant": 0, "kind": "note", "frames": 8820, "streamIndex": 0, "pcm": 0},
    {"pitch": 55, "velocityTop": 127, "variant": 0, "kind": "note", "frames": 23153, "streamIndex": 1, "pcm": 1},
], {"id": "fixture-stereo", "hermite": True})
