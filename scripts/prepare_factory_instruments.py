#!/usr/bin/env python3
"""Prepare the bundled CC0 sample packs from pinned recordings.

v1 (build 30): one velocity layer per instrument as mono 32 kHz LGS1 (`piano.lgpcm`,
`nylon-guitar.lgpcm`), copied into a project when a track uses it.

v2 (build 58): recorded studio instruments with velocity layers (LGS2). One AAC-LC 128 kbps
mono stream per instrument (`piano-v2.m4a`, `steel-guitar.m4a`; ALAC for the piano with
`--piano-codec alac`) plus its zone table in the manifest's "v2" section. Zones are separated by
2048 frames of silence so the codec's overlap never reaches a neighbour. The app decodes the
stream once, drops the encoder priming the manifest records and builds the bank on the device.

Usage:
  scripts/prepare_factory_instruments.py            # build v2, keep the v1 files and keys
  scripts/prepare_factory_instruments.py --v1       # also rebuild v1
  scripts/prepare_factory_instruments.py --verify   # rebuild everything in a temporary folder
                                                    # and compare with the manifest; no writes
Needs network access to raw.githubusercontent.com, ffmpeg and ffprobe.
"""
import argparse
import array
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request

SOURCE_COMMIT = "514c926efecdb3c7812bf00eedf8e5c8d61dd681"
SOURCE = f"https://raw.githubusercontent.com/facebookincubator/Meta-open-sound/{SOURCE_COMMIT}/systems/instruments"
LICENSE = "CC0-1.0"
RATE = 32_000
PITCHES = {"C": 0, "Cs": 1, "D": 2, "Ds": 3, "E": 4, "F": 5, "Fs": 6, "G": 7, "Gs": 8, "A": 9, "As": 10, "B": 11}
STRING_OPEN = {"LowE": 40, "A": 45, "D": 50, "G": 55, "B": 59, "HighE": 64}
GAP = 2048            # silent frames before the first zone and after every zone
FADE = 0.030          # seconds of fade at the truncated end of a v2 zone
LAYER_VELOCITY = 88   # v2's middle layer at this velocity matches v1's level (±0.5 dB)
MAX_ZONE_ERROR_DB = -20  # round trip: worse than this means the stream and its zones disagree
_cache = None


def fetch(collection, path):
    if _cache:
        cached = _cache / collection / path
        if cached.exists():
            return cached.read_bytes()
    with urllib.request.urlopen(f"{SOURCE}/{collection}/{path}", timeout=35) as response:
        data = response.read(8_000_001)
    if len(data) > 8_000_000:
        raise ValueError(f"Recording too large: {collection}/{path}")
    if _cache:
        cached.parent.mkdir(parents=True, exist_ok=True)
        cached.write_bytes(data)
    return data


def source_index(collection):
    """The collection's sample list and checksums, after checking its licence."""
    manifest = json.loads(fetch(collection, "manifest.json"))
    if manifest["license"] != LICENSE:
        raise ValueError(f"Unexpected license for {collection}")
    checksums = {path: digest for digest, path in map(str.split, fetch(collection, "SHA256SUMS").decode().splitlines())}
    return manifest, checksums


def note_number(filename):
    match = re.search(r"_(?P<note>[A-G]s?)(?P<octave>\d)_01\.wav$", filename)
    return (int(match["octave"]) + 1) * 12 + PITCHES[match["note"]] if match else None


def decode(media, seconds):
    pcm = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", "pipe:0", "-t", str(seconds), "-ac", "1", "-ar", str(RATE),
        "-f", "s16le", "pipe:1"
    ], input=media)
    values = array.array("h")
    values.frombytes(pcm)
    if sys.byteorder != "little":
        values.byteswap()
    return values


def verified(collection, path, digest):
    media = fetch(collection, path)
    if hashlib.sha256(media).hexdigest() != digest:
        raise ValueError(f"Incorrect recording checksum: {path}")
    return media


# MARK: v1 (unchanged: a rerun gives the sha256 in the manifest)

def samples(collection, wanted):
    manifest, checksums = source_index(collection)
    choices = {}
    for sample in manifest["samples"]:
        filename = sample["file"]
        midi = note_number(filename)
        if midi is None or midi not in wanted:
            continue
        if collection == "meta-piano":
            if "_Vel02_" not in filename:
                continue
            distance = 0
        else:
            string = re.search(r"_String(\w+?)_Vel01Finger_", filename)
            if not string:
                continue
            distance = midi - STRING_OPEN[string[1]]
            if distance < 0:
                continue
        path = "ogg/" + filename.replace(".wav", ".ogg")
        if path in checksums and (midi not in choices or distance < choices[midi][0]):
            choices[midi] = (distance, path, checksums[path])
    if set(choices) != set(wanted):
        raise ValueError(f"Missing notes for {collection}: {set(wanted) - set(choices)}")
    return choices


def prepare(collection, name, wanted, duration, output):
    chunks = []
    zones = []
    for midi, (_, path, digest) in sorted(samples(collection, wanted).items()):
        values = decode(verified(collection, path, digest), duration)
        if len(values) < 32 or max(map(abs, values)) < 100:
            raise ValueError(f"Empty recording: {path}")
        chunks.append(values)
        zones.append(dict(pitch=midi, frames=len(values), source=path, sha256=digest))

    gain = min(4, 0.32 * 32767 / max(abs(value) for chunk in chunks for value in chunk))
    stream = bytearray(b"LGS1" + struct.pack("<II", RATE, len(chunks)))
    for zone, chunk in zip(zones, chunks):
        for index, value in enumerate(chunk):
            # Gentle fade at the truncated end of a naturally decaying note.
            tail = min(1, (len(chunk) - index - 1) / 768)
            chunk[index] = round(value * gain * tail)
        if sys.byteorder != "little":
            chunk.byteswap()
        stream.extend(struct.pack("<III", zone["pitch"], zone["frames"], 0))
        stream.extend(chunk.tobytes())
    target = output / (name + ".lgpcm")
    target.write_bytes(stream)
    return dict(source=collection, rate=RATE, zones=zones, sha256=hashlib.sha256(stream).hexdigest())


def prepare_v1(output):
    piano = prepare("meta-piano", "piano", range(24, 105, 4), 2.4, output)
    guitar = prepare("meta-nylon-guitar", "nylon-guitar", [*range(40, 83, 3), 83], 2.0, output)
    return piano, guitar


# MARK: v2 (build 58)

def piano_seconds(midi):
    """Below C3 6 s, C3–C5 4 s, above 2.5 s (the hardest layer; softer layers are shorter)."""
    return 6.0 if midi < 48 else 4.0 if midi <= 72 else 2.5


def steel_seconds(midi):
    """3.0 s on the low E down to 2.0 s at the top zone."""
    return round(3.0 - (midi - 40) / (82 - 40), 3)


V2 = {
    "piano-v2": dict(
        collection="meta-piano", fallback="piano", reference="piano.lgpcm",
        layers=[("Vel01", 60), ("Vel02", 104), ("Vel04", 127)], scale=[0.6, 0.8, 1.0],
        pitches=list(range(21, 106, 4)), seconds=piano_seconds),
    "steel-guitar": dict(
        collection="meta-steel-guitar", fallback="nylon-guitar", reference="nylon-guitar.lgpcm",
        layers=[("Vel01", 60), ("Vel02", 104), ("Vel03", 127)], scale=[0.7, 0.85, 1.0],
        pitches=list(range(40, 83, 3)), seconds=steel_seconds),
}


def samples_v2(collection, layers, wanted):
    """{(midi, layer): (path, sha256)}. Guitars take the string with the lowest fret that has
    every layer of that note, so the layers of one zone come from one string."""
    manifest, checksums = source_index(collection)
    found = {}
    for sample in manifest["samples"]:
        filename = sample["file"]
        midi = note_number(filename)
        if midi is None or midi not in wanted:
            continue
        layer = next((name for name, _ in layers if f"_{name}_" in filename), None)
        path = "ogg/" + filename.replace(".wav", ".ogg")
        if layer is None or path not in checksums:
            continue
        string = re.search(r"_String(\w+?)_Vel", filename)
        fret = midi - STRING_OPEN[string[1]] if string else 0
        if fret < 0:
            continue
        found.setdefault((midi, string[1] if string else ""), {})[layer] = (fret, path, checksums[path])
    choices = {}
    for midi in wanted:
        options = [(next(iter(by_layer.values()))[0], by_layer) for (note, _), by_layer in found.items()
                   if note == midi and len(by_layer) == len(layers)]
        if not options:
            raise ValueError(f"Missing layers for {collection} note {midi}")
        _, by_layer = min(options, key=lambda option: option[0])
        for name, _ in layers:
            _, path, digest = by_layer[name]
            choices[(midi, name)] = (path, digest)
    return choices


def rms_db(values, count):
    window = values[:count]
    if not window:
        return -200.0
    return 10 * math.log10(max(1e-12, sum(v * v for v in window) / len(window)))


def lgs1_level(path, seconds=1.0):
    """Mean level of the first second of every zone of a v1 LGS1 file."""
    data = path.read_bytes()
    rate, count = struct.unpack_from("<II", data, 4)
    offset, levels = 12, []
    for _ in range(count):
        _, frames, _ = struct.unpack_from("<III", data, offset)
        offset += 12
        values = array.array("h")
        values.frombytes(data[offset:offset + frames * 2])
        if sys.byteorder != "little":
            values.byteswap()
        offset += frames * 2
        levels.append(rms_db(values, int(seconds * rate)))
    return sum(levels) / len(levels)


def encoder_version():
    first = subprocess.check_output(["ffmpeg", "-version"]).decode().splitlines()[0]
    return " ".join(first.split()[:3])


def encode(stream, target, codec):
    """Encodes s16le PCM; returns (priming frames, decoded PCM after priming)."""
    with tempfile.TemporaryDirectory() as folder:
        raw = Path(folder) / "stream.raw"
        raw.write_bytes(stream.tobytes() if sys.byteorder == "little" else _swapped(stream))
        settings = ["-c:a", "aac", "-b:a", "128k"] if codec == "aac" else ["-c:a", "alac"]
        subprocess.check_call(["ffmpeg", "-v", "error", "-y", "-f", "s16le", "-ar", str(RATE), "-ac", "1", "-i", str(raw),
                               *settings, "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                               "-movflags", "+faststart", str(target)])
    packets = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "a", "-show_entries", "packet=pts",
                                       "-of", "csv=p=0", "-read_intervals", "%+#1", str(target)]).decode().split()
    priming = max(0, -int(packets[0].strip(","))) if packets else 0
    # ffmpeg honours the edit list (drops the priming) and keeps the last frame's padding.
    decoded = subprocess.check_output(["ffmpeg", "-v", "error", "-i", str(target), "-f", "s16le", "-ac", "1",
                                       "-ar", str(RATE), "pipe:1"])
    values = array.array("h")
    values.frombytes(decoded)
    if sys.byteorder != "little":
        values.byteswap()
    return priming, values


def _swapped(values):
    copy = array.array("h", values)
    copy.byteswap()
    return copy.tobytes()


def prepare_v2(name, output, codec="aac", reference_folder=None):
    spec = V2[name]
    collection, layers = spec["collection"], spec["layers"]
    choices = samples_v2(collection, layers, spec["pitches"])
    zones, chunks = [], []
    for midi in spec["pitches"]:
        for (layer, top), scale in zip(layers, spec["scale"]):
            path, digest = choices[(midi, layer)]
            seconds = round(spec["seconds"](midi) * scale, 3)
            values = decode(verified(collection, path, digest), seconds)
            if len(values) < 32 or max(map(abs, values)) < 100:
                raise ValueError(f"Empty recording: {path}")
            zones.append(dict(pitch=midi, top=top, variant=0, frames=len(values), file=path, sha256=digest, layer=layer))
            chunks.append(values)

    # One gain for every layer keeps their level differences. The middle layer at velocity 88
    # (LGS2 curve γ 1.2) matches v1 at velocity 88 (linear) within ±0.5 dB.
    middle = layers[1][0]
    v2_level = sum(rms_db(c, RATE) for z, c in zip(zones, chunks) if z["layer"] == middle) / len(spec["pitches"])
    reference = (reference_folder or output) / spec["reference"]
    v1_level = lgs1_level(reference)
    curve = 20 * math.log10((LAYER_VELOCITY / 127) / ((LAYER_VELOCITY / 100) ** 1.2 * 100 / 127))
    gain_db = v1_level - v2_level + curve
    peak = max(abs(value) for chunk in chunks for value in chunk)
    ceiling_db = 20 * math.log10(0.97 * 32767 / peak)
    applied_db = min(gain_db, ceiling_db)
    gain = 10 ** (applied_db / 20)

    stream = array.array("h", [0] * GAP)
    fade = int(FADE * RATE)
    for zone, chunk in zip(zones, chunks):
        zone["start"] = len(stream)
        count = len(chunk)
        stream.extend(round(value * gain * min(1, (count - index - 1) / fade)) for index, value in enumerate(chunk))
        stream.extend([0] * GAP)
    frames = len(stream)
    if sum(z["frames"] for z in zones) > 8_000_000 or len(zones) > 384:
        raise ValueError(f"{name} is beyond the LGS2 limits")

    target = output / (name + ".m4a")
    priming, decoded = encode(stream, target, codec)
    if len(decoded) < frames:
        raise ValueError(f"{name}: decoded {len(decoded)} frames, expected {frames}")
    worst = -200.0
    for zone in zones:
        start, count = zone["start"], zone["frames"]
        original, back = stream[start:start + count], decoded[start:start + count]
        signal = sum(v * v for v in original)
        noise = sum((a - b) ** 2 for a, b in zip(original, back))
        zone["errorDB"] = round(10 * math.log10(max(noise, 1) / max(signal, 1)), 1)
        worst = max(worst, zone["errorDB"])
    # The decoded stream must line up with the zone table. AAC at 128 kbps keeps the waveform
    # within about −30 dB in the top octaves (−40…−50 dB below C5); a misplaced priming or a
    # damaged file comes out near 0 dB. ALAC is lossless.
    if worst > MAX_ZONE_ERROR_DB:
        raise ValueError(f"{name}: the decoded stream is off by {worst} dB in a zone")
    media = target.read_bytes()
    entry = dict(
        format="LGS2", file=target.name,
        codec="aac-lc 128k mono" if codec == "aac" else "alac mono 16-bit",
        encoder=encoder_version(), rate=RATE, priming=priming, frames=frames,
        bytes=len(media), sha256=hashlib.sha256(media).hexdigest(), fallback=spec["fallback"],
        source=dict(collection=collection, commit=SOURCE_COMMIT, license=LICENSE),
        level=dict(reference=spec["reference"], velocity=LAYER_VELOCITY, gainDB=round(applied_db, 2),
                   offsetDB=round(applied_db - gain_db, 2), worstZoneErrorDB=worst),
        layers=[dict(source=layer, top=top) for layer, top in layers],
        zones=[{key: zone[key] for key in ("pitch", "top", "variant", "start", "frames", "file", "sha256", "errorDB")} for zone in zones],
    )
    return entry


def main():
    global _cache
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--v1", action="store_true", help="also rebuild the v1 packs")
    parser.add_argument("--verify", action="store_true", help="rebuild in a temporary folder and compare with the manifest")
    parser.add_argument("--piano-codec", choices=["aac", "alac"], default="aac", help="ALAC if AAC smears the piano's attacks")
    parser.add_argument("--only", choices=sorted(V2), action="append", help="build only these v2 instruments")
    parser.add_argument("--cache", type=Path, help="keep downloaded recordings in this folder")
    args = parser.parse_args()
    _cache = args.cache
    resources = Path(__file__).resolve().parents[1] / "Resources" / "FactoryInstruments"
    resources.mkdir(parents=True, exist_ok=True)
    manifest_path = resources / "manifest.json"
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {}
    names = args.only or list(V2)

    if args.verify:
        failures = []
        with tempfile.TemporaryDirectory() as folder:
            scratch = Path(folder)
            piano, guitar = prepare_v1(scratch)
            for key, built in (("piano", piano), ("guitar", guitar)):
                if manifest.get(key, {}).get("sha256") != built["sha256"]:
                    failures.append(f"v1 {key}: {built['sha256']} differs from the manifest")
            for name in names:
                codec = args.piano_codec if name == "piano-v2" else "aac"
                built = prepare_v2(name, scratch, codec, reference_folder=resources)
                known = manifest.get("v2", {}).get(name, {})
                if known.get("sha256") != built["sha256"]:
                    failures.append(f"v2 {name}: {built['sha256']} differs from the manifest ({built['encoder']})")
                bundled = resources / built["file"]
                if not bundled.exists() or hashlib.sha256(bundled.read_bytes()).hexdigest() != known.get("sha256"):
                    failures.append(f"v2 {name}: the bundled file does not match the manifest")
        print("\n".join(failures) or "Every pack matches the manifest.")
        return 1 if failures else 0

    if args.v1:
        piano, guitar = prepare_v1(resources)
        manifest.update(sourceCommit=SOURCE_COMMIT, piano=piano, guitar=guitar)
        (resources / "LICENSE-CC0.txt").write_bytes(fetch("meta-piano", "LICENSE"))
    manifest.setdefault("sourceCommit", SOURCE_COMMIT)
    section = manifest.setdefault("v2", {})
    for name in names:
        codec = args.piano_codec if name == "piano-v2" else "aac"
        entry = prepare_v2(name, resources, codec)
        section[name] = entry
        level = entry["level"]
        print(f"{name}: {len(entry['zones'])} zones × {len(entry['layers'])} layers, {entry['frames']} frames, "
              f"{entry['bytes'] / 1e6:.2f} MB {entry['codec']}, priming {entry['priming']}, "
              f"gain {level['gainDB']} dB (offset {level['offsetDB']}), worst zone error {level['worstZoneErrorDB']} dB")
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")
    total = sum(entry["bytes"] for entry in section.values())
    print(f"v2 total {total / 1e6:.2f} MB.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
