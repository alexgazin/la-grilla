"""Core banks: mono 32 kHz AAC-LC 128 kbps streams in Resources/Instruments/core/.

Per recipe: regions → zone choice (pick.core_zones) → decode each zone with ffmpeg → lgs_lab prep
(onset trim, tail, loop search with a baked equal-power crossfade, f0, loudness) → one gain per
instrument so its reference zone matches piano-v2's level → concat with 2,048-frame gaps → AAC →
decode again and check every zone (round-trip error, loop seams) → `<id>.m4a` + `<id>.json`.
"""
from __future__ import annotations

import json
import math
import shutil
import subprocess
import tempfile
from pathlib import Path

import audio
import formats
import pick
import recipes
import regions as regions_mod
import sources

REPO = Path(__file__).resolve().parents[2]
OUT = REPO / "Resources" / "Instruments"
CORE = OUT / "core"
RATE = 32_000
BITRATE = "128k"
CODEC = "aac-lc 128k mono"
PEAK_CEILING_DB = -1.0
MAKEUP_LIMIT_DB = 3.0
AUTOTUNE_LIMIT_CENTS = 30.0
# AAC round trip per zone: a misplaced priming or a broken stream comes out near 0 dB or above.
# Waveform error of noisy material (cymbals, breath, muted strings) at 128 kbps reaches about
# −9 dB, so −6 dB is the alignment proof; the digest keeps every zone's value.
MAX_ZONE_ERROR_DB = {"melodic": -6.0, "kit": -6.0, "texture": -6.0}
REFERENCE = {"id": "piano-v2", "pitch": 61, "velocityTop": 104, "window": 1.0}
_reference_cache: dict | None = None


def reference_level() -> dict:
    """K-weighted loudness of piano-v2's C♯4 zone, middle layer, first second (velocity 100 plays it)."""
    global _reference_cache
    if _reference_cache:
        return _reference_cache
    factory = REPO / "Resources" / "FactoryInstruments"
    entry = json.loads((factory / "manifest.json").read_text())["v2"]["piano-v2"]
    zone = next(z for z in entry["zones"] if z["pitch"] == REFERENCE["pitch"] and z["top"] == REFERENCE["velocityTop"])
    with tempfile.TemporaryDirectory() as folder:
        raw = Path(folder) / "piano.raw"
        audio.decode_m4a(factory / entry["file"], raw, entry["rate"], 1)
        data = raw.read_bytes()[zone["start"] * 2:(zone["start"] + zone["frames"]) * 2]
        cut = Path(folder) / "zone.raw"
        cut.write_bytes(data)
        level = audio.lab("measure", cut, 1, entry["rate"], "from=0", f"seconds={REFERENCE['window']}")
    _reference_cache = dict(REFERENCE, lufs=level["lufs"], sha256=entry["sha256"])
    return _reference_cache


def legacy_level(rid: str, pitch: int) -> float:
    """K-weighted first-second loudness of a build-58 bank's zone nearest `pitch` (layer 104)."""
    factory = REPO / "Resources" / "FactoryInstruments"
    entry = json.loads((factory / "manifest.json").read_text())["v2"][rid]
    middle = [z for z in entry["zones"] if z["top"] == 104 and z["variant"] == 0]
    zone = min(middle, key=lambda z: (abs(z["pitch"] - pitch), z["pitch"]))
    with tempfile.TemporaryDirectory() as folder:
        raw = Path(folder) / "bank.raw"
        audio.decode_m4a(factory / entry["file"], raw, entry["rate"], 1)
        cut = Path(folder) / "zone.raw"
        cut.write_bytes(raw.read_bytes()[zone["start"] * 2:(zone["start"] + zone["frames"]) * 2])
        return audio.lab("measure", cut, 1, entry["rate"], "from=0", f"seconds={REFERENCE['window']}")["lufs"]


def load_regions(recipe: dict) -> list[regions_mod.Region]:
    known = sources.load_sources()
    out, per_spec = [], []
    for spec in recipes.parse_specs(recipe):
        source = known[spec["collection"]]
        root = sources.source_dir(source)
        found = regions_mod.load(root, spec)
        for region in found:
            region.extra["collection"] = spec["collection"]
            if "tune" in spec:
                region.tune += float(spec["tune"])
            if "volume" in spec:
                region.volume += float(spec["volume"])
            if "layerOffset" in spec:
                region.layer += int(spec["layerOffset"])
        if not found:
            raise ValueError(f"{recipe['id']}: no regions from {spec['collection']} {spec.get('program') or spec.get('root')}")
        if spec.get("detectPitch"):
            detect_pitches(source, found)
        per_spec.append((spec, found))
        out += found
    # Range splits (ensembles) join sections recorded at different numbers of dynamics: stretch
    # each section's layers over the largest count so the layers line up across the split.
    if len(per_spec) > 1 and not any("layerOffset" in spec for spec, _ in per_spec) and recipe["kind"] != "kit":
        most = max(max(r.layer for r in found) + 1 for _, found in per_spec)
        for _, found in per_spec:
            count = max(r.layer for r in found) + 1
            if count != most:
                for region in found:
                    region.layer = round(region.layer * (most - 1) / (count - 1)) if count > 1 else most - 1
    if recipe["kind"] != "kit":
        lo, hi = recipe["range"]
        margin = int(recipe.get("_core", {}).get("step", 3)) + 2
        out = [r for r in out if lo - margin <= r.pitch <= hi + margin] or out
    return out


def nominal_hz(pitch: int) -> float:
    return 440.0 * 2 ** ((pitch - 69) / 12)


def _pitch_cache() -> Path:
    import os
    folder = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "la-grilla"
    folder.mkdir(parents=True, exist_ok=True)
    return folder / "detected-pitch.json"


def detect_pitches(source: dict, found: list) -> None:
    """Files without note names (timpani, drones, kalimba keys): pitch = the nearest MIDI note to
    the YIN f0 of the first second. Cached by source file sha256. Unvoiced files are dropped."""
    cache_path = _pitch_cache()
    cache = json.loads(cache_path.read_text()) if cache_path.exists() else {}
    keep = []
    with tempfile.TemporaryDirectory() as folder:
        for region in found:
            sha = sources.file_sha(source, region.file)
            if sha not in cache:
                raw = Path(folder) / "probe.raw"
                out = Path(folder) / "probe.out"
                audio.decode(sources.source_dir(source) / region.file, raw, RATE, 1, start=region.offset, max_seconds=1.6)
                stats = audio.lab("prep", raw, out, 1, RATE, "max=1.5")
                cache[sha] = stats["f0"]
            f0 = cache[sha]
            if f0 and f0 > 20:
                region.pitch = int(round(69 + 12 * math.log2(f0 / 440)))
                region.lokey = region.hikey = region.pitch
                region.tune = -round(1200 * math.log2(f0 / nominal_hz(region.pitch)), 1)
                keep.append(region)
    cache_path.write_text(json.dumps(cache, indent=0, sort_keys=True))
    found[:] = keep
    regions_mod._renumber(found)


def _prep_zone(work: Path, index: int, region, recipe: dict, seconds: float, rate: int, channels: int) -> dict:
    known = sources.load_sources()
    source = known[region.extra["collection"]]
    path = sources.source_dir(source) / region.file
    raw = work / f"src{index}.raw"
    try:
        info = audio.probe(path if not region.extra.get("stack") else sources.source_dir(source) / region.extra["stack"][0]["file"])
    except subprocess.CalledProcessError:
        # A broken source file (the B&G set has one) is reported and treated as silent: the
        # build excludes it and picks another zone.
        print(f"  unreadable source file {region.file}")
        return {"path": None, "frames": 0, "sourcePeakDB": -200.0, "peakDB": -200.0, "lufs": -120.0, "f0": 0.0,
                "loopStart": 0, "loopEnd": 0, "seam": -1, "sourceRate": 0}
    loop_mode = recipe.get("loop", False) and region.kind == 0
    window = seconds + (0.6 if loop_mode else 0.25)
    if region.extra.get("stack"):
        audio.decode_stack(sources.source_dir(source), region.extra["stack"], raw, rate, channels, max_seconds=window + 0.5)
    else:
        audio.decode(path, raw, rate, channels, start=region.offset, end=region.end, max_seconds=window + 0.5)
    args = [f"max={seconds:.3f}", f"fade={recipe.get('fadeMs', 30)}", f"pitch={1 if region.pitched else 0}"]
    if loop_mode:
        args += ["mode=sustain", f"minLoop={recipe.get('minLoop', 0.35)}", f"maxLoop={recipe.get('maxLoop', 2.5)}",
                 f"attack={recipe.get('attack', 0.25)}", f"xfade={recipe.get('xfadeMs', 80)}"]
        if region.loop and region.loop[0] > 0:
            scale = rate / info["rate"]
            args += [f"loopStart={round((region.loop[0] - region.offset) * scale)}",
                     f"loopEnd={round((region.loop[1] - region.offset) * scale)}"]
    if recipe.get("noTrim"):
        args.append("trim=0")
    out = work / f"zone{index}.raw"
    stats = audio.lab("prep", raw, out, channels, rate, *args)
    raw.unlink()
    stats["path"] = out
    stats["sourceRate"] = info["rate"]
    return stats


def build(recipe: dict, out_dir: Path = CORE, keep_work: bool = False) -> dict:
    """Builds one core bank; returns its zone table (also written to out_dir/<id>.json)."""
    rid = recipe["id"]
    core = recipe["_core"]
    kit = recipe["kind"] == "kit"
    range_ = tuple(recipe["range"])
    all_regions = load_regions(recipe)
    disk_cap = recipes.TIERS[recipe["tier"]][1] * 1e6
    known = sources.load_sources()
    work = Path(tempfile.mkdtemp(prefix=f"lg-core-{rid}-"))
    try:
        excluded: set[str] = set()
        scale = 1.0
        for _ in range(3):
            # Silent or broken source files never become zones: they are excluded and the zones
            # picked again, so a neighbouring note (or layer) takes their place.
            chosen = pick.core_zones([r for r in all_regions if r.file not in excluded], core, range_, kit)
            for attempt in range(4):
                stats = []
                for index, (region, top, variant) in enumerate(chosen):
                    seconds = recipes.seconds_for(core, region.pitch, range_) * scale
                    if region.layer < max(r.layer for r, _, _ in chosen) and not kit and core.get("softScale", 0.85) < 1:
                        seconds *= core.get("softScale", 0.85)
                    stats.append(_prep_zone(work, index, region, recipe, max(0.12, seconds), RATE, 1))
                frames = sum(s["frames"] + formats.GAP_FRAMES for s in stats) + formats.GAP_FRAMES
                estimate = frames / RATE * 12_500 + 4000   # measured: ≈ 12.5 kB/s (tails and gaps code cheaply)
                if estimate <= disk_cap or attempt == 3:
                    break
                scale *= (disk_cap / estimate) * 0.97
            silent = {chosen[i][0].file for i, s in enumerate(stats) if s["sourcePeakDB"] < -55 or s["frames"] < 64}
            if not silent:
                break
            excluded |= silent
            print(f"  {rid}: excluded silent source files {sorted(silent)}")
        # Level: the zone velocity 100 plays, nearest the level pitch, matches the reference.
        reference = reference_level()
        tops = sorted({top for _, top, _ in chosen})
        level_top = next(t for t in tops if t >= 100)
        level_pitch = recipe.get("level", {}).get("pitch")
        if kit:
            level_pads = recipe.get("level", {}).get("pads", [0, 1])
            candidates = [i for i, (r, t, v) in enumerate(chosen) if r.pitch in level_pads and t == level_top and v == 0]
            if not candidates:
                candidates = [i for i, (r, t, v) in enumerate(chosen) if t == level_top and v == 0]
        else:
            if level_pitch is None:
                lo, hi = recipe.get("comfortable", recipe["range"])
                level_pitch = (lo + hi) // 2
            in_layer = [i for i, (r, t, v) in enumerate(chosen) if t == level_top and v == 0]
            candidates = [min(in_layer, key=lambda i: (abs(chosen[i][0].pitch - level_pitch), chosen[i][0].pitch))]
        # SFZ `volume` rides on each zone (applied in concat), so it counts in the measurement.
        measured = 10 * math.log10(sum(10 ** ((stats[i]["lufs"] + chosen[i][0].volume) / 10) for i in candidates) / len(candidates))
        trim = float(recipe.get("level", {}).get("trimDB", 0))
        wanted_db = reference["lufs"] - measured + trim
        peak_db = max(s["peakDB"] + region.volume for s, (region, _, _) in zip(stats, chosen))
        applied_db = min(wanted_db, PEAK_CEILING_DB - peak_db)
        # When the PCM ceiling holds a loud instrument back, the rest comes back as zone gainDB
        # (applied in float by the v3 kernel), at most MAKEUP_LIMIT_DB.
        makeup_db = round(min(MAKEUP_LIMIT_DB, max(0.0, wanted_db - applied_db)), 2)
        # Concatenate with the gain (zone volume trims from SFZ `volume` ride on top).
        listing = work / "list.txt"
        listing.write_text("".join(f"{s['path']} {10 ** ((applied_db + region.volume) / 20):.6f}\n"
                                   for s, (region, _, _) in zip(stats, chosen)))
        stream = work / "stream.raw"
        concat = audio.lab("concat", listing, stream, 1, f"gap={formats.GAP_FRAMES}")
        target = out_dir / f"{rid}.m4a"
        out_dir.mkdir(parents=True, exist_ok=True)
        priming = audio.encode_aac(stream, target, RATE, 1, BITRATE)
        decoded = work / "decoded.raw"
        audio.decode_m4a(target, decoded, RATE, 1)
        zone_list = work / "zones.txt"
        zone_list.write_text("".join(f"{start} {s['frames']} {s['loopStart']} {s['loopEnd']}\n"
                                     for start, s in zip(concat["starts"], stats)))
        check = audio.lab("compare", stream, decoded, 1, zone_list, RATE)["zones"]
        decoded_frames = decoded.stat().st_size // 2
        if decoded_frames < concat["frames"]:
            raise ValueError(f"{rid}: decoded {decoded_frames} frames, expected {concat['frames']}")
        # Waveform error means something only where there is a waveform: zones quieter than −45 dBFS
        # (breath, string noise) are judged by the loud ones of the same stream.
        worst = max((c["errorDB"] for c, s in zip(check, stats) if s["peakDB"] + applied_db > -45), default=-99.0)
        if worst > MAX_ZONE_ERROR_DB[recipe["kind"]]:
            raise ValueError(f"{rid}: AAC round trip off by {worst} dB in a zone")
        zones, provenance, digest_zones = [], [], []
        deviations = []
        for (region, top, variant), s, start, c in zip(chosen, stats, concat["starts"], check):
            source = known[region.extra["collection"]]
            sha = sources.file_sha(source, region.file)
            measured_cents = None
            if region.pitched and s["f0"] > 0 and not kit:
                measured_cents = 1200 * math.log2(s["f0"] / nominal_hz(region.pitch))
                deviations.append(measured_cents)
            tune = region.tune
            # Measured tuning is applied only where the library gives none, the error is small
            # enough to be a tuning error (not a misread partial) and above the 3-cent threshold.
            if (measured_cents is not None and recipe.get("autoTune", True) and region.tune == 0
                    and 3 < abs(measured_cents) <= AUTOTUNE_LIMIT_CENTS):
                tune = -measured_cents
            zones.append(formats.zone(region.pitch, top, variant, formats.KIND_NOTE, start, s["frames"],
                                      s["loopStart"], s["loopEnd"] if s["loopEnd"] else 0, tune, makeup_db,
                                      source=region.file, source_sha256=sha, collection=source["id"]))
            provenance.append({"collection": source["id"], "path": region.file, "sha256": sha})
            digest_zones.append({"peakDB": round(s["peakDB"] + applied_db + region.volume, 2),
                                 "lufs": round(s["lufs"] + applied_db + region.volume, 2),
                                 "f0": round(s["f0"], 2), "measuredCents": None if measured_cents is None else round(measured_cents, 1),
                                 "seam": s["seam"], "errorDB": c["errorDB"], "seamBurstDB": c["seamBurstDB"], "seamJump": c["seamJump"],
                                 "seamDipDB": c["seamDipDB"]})
        flags = formats.FLAG_HERMITE | (formats.FLAG_KIT if kit else 0) | (formats.FLAG_RINGS_OUT if recipe.get("ringsOut") else 0)
        level = {"reference": reference["id"], "referencePitch": reference["pitch"], "referenceTop": reference["velocityTop"],
                 "referenceLUFS": round(reference["lufs"], 2), "measuredLUFS": round(measured + applied_db + makeup_db, 2),
                 "gainDB": round(applied_db, 2), "makeupDB": makeup_db,
                 "offsetDB": round(applied_db + makeup_db - wanted_db, 2), "levelTop": level_top,
                 "levelZones": [zones[i]["pitch"] for i in candidates], "window": reference["window"]}
        octave_hint = None
        if deviations:
            ordered = sorted(deviations)
            median = ordered[len(ordered) // 2]
            octave_hint = round(median / 1200 * 12)
        digest = {"zones": digest_zones, "worstErrorDB": worst, "medianSemitoneOffset": octave_hint,
                  "clipped": concat["clipped"], "timeScale": round(scale, 3)}
        table = formats.zone_table(
            instrument_id=rid, file=target.name, codec=CODEC, encoder=audio.encoder_version(), rate=RATE, channels=1,
            priming=priming, frames=concat["frames"], bytes_=target.stat().st_size, sha256=audio.sha256(target),
            pcm_sha256=audio.sha256(stream), flags=flags, layers=tops, zones=zones, tier=recipe["tier"], kind=recipe["kind"],
            level=level, digest=digest)
        formats.write_json(out_dir / f"{rid}.json", table)
        return table
    finally:
        if not keep_work:
            shutil.rmtree(work, ignore_errors=True)
