"""Full packs: every note, layer, round robin and release sample, at the source rate.

Per pack (pack_plan.json): for each instrument, all source regions → lgs_lab prep (onset trim, tail
to −60 dB or `maxSeconds`, loop search on sustains) → one AAC stream (stereo 256 kbps where the
source is stereo, mono 128 kbps otherwise) + its LGS3 zone table → `pack.json` → one uncompressed
ustar archive `<packID>-v<version>.tar` in $LG_SOUND_PACKS (default /home/user/sound-packs).
`packs.json` (the remote catalog, also committed as Resources/Instruments/packs.json) lists every
pack's file, size and sha256. Packs are never committed.

65 · A plan entry may set `"codec": "flac"` (with its own `minAppBuild` and `version`): the zones are
fitted to the kernel first, then only the kept zones are joined gaplessly (no priming, no gaps) into one
16-bit FLAC stream at the source rate and channel count. Its table and pack.json entry carry `pcmSha256`
(every zone's frames in table order, Int16 LE interleaved), which the installer checks against the cache
lg_pack_decode writes (build 59's FLAC path: no format change, old packs load as before). A licence whose
evidence is a PDF is shipped as a generated text notice; the licence member's sha256 is that of the bytes
written. Pack-only instruments still need a committed preview (`build.py previews <id>`; 84: made from the pack itself
where it is in $LG_SOUND_PACKS, so that it sounds as the pack plays).
"""
from __future__ import annotations

import hashlib
import json
import math
import os
import shutil
import tarfile
import tempfile
from pathlib import Path

import audio
import core
import formats
import pick
import recipes
import sources

HERE = Path(__file__).resolve().parent
PLAN = HERE / "pack_plan.json"
REPO = HERE.parents[1]
COMMITTED_CATALOG = REPO / "Resources" / "Instruments" / "packs.json"
MIN_APP_BUILD = 59
MAX_PACK_BYTES = 250_000_000
# The kernel's limits for one LGS3 bank (GrillaKernel.cpp checkZones3, PackDecode.cpp's writer): frames held in
# memory (looped zones and zones up to a second whole, the rest as a `headMs` head) at most V3MaxResident.
RESIDENT_LIMIT = 16_000_000
RESIDENT_TARGET = 15_500_000
MAX_LAYERS = 16
# 65: a pack plan entry chooses its codec: "aac" (the default, every pack up to build 64) or "flac" (lossless 16-bit).
CODECS = {"aac", "flac"}
MAX_VARIANTS = 16
MAX_GAIN_DB, MAX_TUNE_CENTS = 12, 2400
MAX_APART_CENTS = 10   # 84: how far a take's tuning may lie from the same take's in the app's bank
DEFAULT_HEAD_MS = 200


def resident_frames(table: dict, head_ms: int = DEFAULT_HEAD_MS) -> int:
    """The frames the installer's writer keeps resident for this table (PackDecode.cpp lg_pack_write_zone)."""
    rate = table["rate"]
    head = max(32, rate * head_ms // 1000)
    return sum(z["frames"] if z["frames"] <= rate or z.get("loopStart", 0) > 0 else min(z["frames"], head) for z in table["zones"])


def kernel_problems(table: dict, head_ms: int = DEFAULT_HEAD_MS) -> list[str]:
    """What the kernel refuses when the installer writes this table (checkZones3): per kind, (pitch, velocityTop)
    never decreasing and the variants of a group 0, 1, 2…; at most 16 layers and variants; the hardest layer of
    each kind at 127; resident frames within the limit. An empty list: the cache it writes always loads."""
    problems, previous, tops = [], {}, {0: set(), 1: set()}
    for index, z in enumerate(table["zones"]):
        kind = z["kind"]
        if kind not in (0, 1) or not 0 <= z["variant"] < MAX_VARIANTS:
            problems.append(f"zone {index}: kind {kind} or variant {z['variant']} out of range")
            continue
        last = previous.get(kind)
        if last is None:
            if z["variant"] != 0:
                problems.append(f"zone {index}: the first {'release' if kind else 'note'} zone has variant {z['variant']}")
        else:
            if (z["pitch"], z["velocityTop"]) < (last["pitch"], last["velocityTop"]):
                problems.append(f"zone {index}: out of order")
            same = (z["pitch"], z["velocityTop"]) == (last["pitch"], last["velocityTop"])
            if z["variant"] != (last["variant"] + 1 if same else 0):
                problems.append(f"zone {index}: variant {z['variant']} after {last['variant']} (pitch {z['pitch']}, top {z['velocityTop']})")
        if abs(z.get("gainDB", 0)) > MAX_GAIN_DB or abs(z.get("tuneCents", 0)) > MAX_TUNE_CENTS:
            problems.append(f"zone {index}: {z.get('gainDB')} dB and {z.get('tuneCents')} cents (at most ±{MAX_GAIN_DB} dB, ±{MAX_TUNE_CENTS} cents)")
        previous[kind] = z
        tops[kind].add(z["velocityTop"])
    for kind, name in ((0, "note"), (1, "release")):
        if len(tops[kind]) > MAX_LAYERS:
            problems.append(f"{len(tops[kind])} {name} layers (at most {MAX_LAYERS})")
        if tops[kind] and max(tops[kind]) != 127:
            problems.append(f"the hardest {name} layer tops at {max(tops[kind])}, not 127")
    if not tops[0]:
        problems.append("no note zones")
    resident = resident_frames(table, head_ms)
    if resident > RESIDENT_LIMIT:
        problems.append(f"{resident} resident frames (at most {RESIDENT_LIMIT})")
    return problems


def fit_table(table: dict, head_ms: int = DEFAULT_HEAD_MS) -> tuple[dict, list[str]]:
    """The table the kernel accepts, with the least audible changes, and what changed:
    1. variants renumbered 0, 1, 2… inside each (kind, pitch, velocityTop) group (a missing source take left gaps);
    2. over the resident limit: the last round robin of every note goes, while there are round robins;
    3. still over: every other pitch of the softest note layer goes (that layer's notes then play the neighbouring
       sample, a semitone away; louder layers keep every pitch), then of the next layer.
    Audio is untouched: zones only point into the same stream."""
    zones = [dict(z) for z in table["zones"]]
    changes = []
    renumbered, counters = 0, {}
    for z in zones:
        key = (z["kind"], z["pitch"], z["velocityTop"])
        variant = counters.get(key, 0)
        counters[key] = variant + 1
        if z["variant"] != variant:
            z["variant"] = variant
            renumbered += 1
    if renumbered:
        changes.append(f"{renumbered} variants renumbered")
    fitted = dict(table, zones=zones)
    dropped_takes = 0
    while resident_frames(fitted, head_ms) > RESIDENT_TARGET:
        last = max((z["variant"] for z in zones if z["kind"] == 0), default=0)
        if last == 0:
            break
        before = len(zones)
        zones = [z for z in zones if not (z["kind"] == 0 and z["variant"] == last)]
        dropped_takes += before - len(zones)
        fitted = dict(table, zones=zones)
    if dropped_takes:
        changes.append(f"{dropped_takes} round-robin zones dropped (resident limit)")
    for top in sorted({z["velocityTop"] for z in zones if z["kind"] == 0}):
        if resident_frames(fitted, head_ms) <= RESIDENT_TARGET:
            break
        pitches = sorted({z["pitch"] for z in zones if z["kind"] == 0 and z["velocityTop"] == top})
        if len(pitches) < 3:
            continue
        keep = set(pitches[::2]) | {pitches[-1]}
        before = len(zones)
        zones = [z for z in zones if not (z["kind"] == 0 and z["velocityTop"] == top and z["pitch"] not in keep)]
        fitted = dict(table, zones=zones)
        changes.append(f"layer {top}: {before - len(zones)} of {len(pitches)} pitches dropped (resident limit)")
    fitted["layers"] = sorted({z["velocityTop"] for z in zones if z["kind"] == 0})
    return fitted, changes


def packs_root() -> Path:
    root = Path(os.environ.get("LG_SOUND_PACKS", "/home/user/sound-packs")).resolve()
    sources._refuse_worktree(root)
    return root


def plan() -> dict:
    return json.loads(PLAN.read_text())


def _source_format(regions) -> tuple[int, int]:
    """(rate, channels) for an instrument: the highest source rate, stereo if any source is."""
    known = sources.load_sources()
    rates, channels = set(), 1
    for region in regions:
        source = known[region.extra["collection"]]
        files = [s["file"] for s in region.extra.get("stack", [])] or [region.file]
        for name in files[:2]:
            info = audio.probe(sources.source_dir(source) / name)
            rates.add(info["rate"])
            channels = max(channels, min(2, info["channels"]))
        if region.extra.get("stack"):
            channels = 2   # mic pans make a stereo mix
    rate = max(rates) if rates else 44100
    return (48000 if rate >= 48000 else 44100), channels


def build_instrument(recipe: dict, out_dir: Path, work: Path, codec: str = "aac") -> dict:
    """One instrument of a pack: `<id>.m4a` (AAC, packs before 65) or `<id>.flac` (65: lossless 16-bit, the
    zones back to back in table order, so the installer's PCM hash equals the table's pcmSha256) + `<id>.json`."""
    if codec not in CODECS:
        raise ValueError(f"{recipe['id']}: codec {codec} (one of {sorted(CODECS)})")
    rid = recipe["id"]
    kit = recipe["kind"] == "kit"
    full = dict(recipe.get("full", {}))
    if full.get("parse"):   # the full version can read a richer program (e.g. stereo samples)
        recipe = dict(recipe, parse=full["parse"])
    regions = core.load_regions(recipe, full=True)
    chosen = pick.full_zones(regions, full, kit)
    if full.get("fileGain"):   # 84: measured on the pack's earlier audio; this build sets its level and its microphones anew
        print(f"  {rid}: full.fileGain was measured on the pack's last audio: measure the levels again (recipes/{rid}.json)", flush=True)
    rate, channels = _source_format([r for r, _, _ in chosen])
    max_seconds = float(full.get("maxSeconds", 12.0 if recipe.get("loop") else 20.0))
    stats = []
    for index, (region, top, variant) in enumerate(chosen):
        sustain = recipe.get("loop", False) and region.kind == 0
        loop_recipe = dict(recipe)
        loop_recipe["loop"] = sustain
        loop_recipe["maxLoop"] = recipe.get("maxLoop", 3.0)
        loop_recipe["attack"] = max(0.3, float(recipe.get("attack", 0.25)))
        seconds = max_seconds if region.kind == 0 else min(4.0, max_seconds)
        stats.append(core._prep_zone(work, index, region, loop_recipe, seconds, rate, channels))
    stays = pick.sounding([(r.kind, r.pitch, top) for r, top, _ in chosen],
                          [s["sourcePeakDB"] < -55 or s["frames"] < formats.MIN_ZONE_SECONDS * rate for s in stats])
    keep = [i for i, stay in enumerate(stays) if stay and stats[i]["frames"] >= 64]
    chosen = [chosen[i] for i in keep]
    stats = [stats[i] for i in keep]
    # The same level as the core bank (pipeline-matched: the core's gain applies to the pack).
    core_table_path = core.CORE / f"{rid}.json"
    core_level = json.loads(core_table_path.read_text())["level"] if core_table_path.exists() else None
    # Same level rule as the core (velocity 100 on the level note = piano-v2), so a pack and its
    # core bank are level-matched; pack-only instruments use their comfortable centre (kits: kick
    # and snare).
    reference = core.reference_level()["lufs"]
    level_top = min((t for _, t, _ in chosen if t >= 100), default=127)
    if kit:
        pads = recipe.get("level", {}).get("pads", [0, 1])
        candidates = [i for i, (r, t, v) in enumerate(chosen) if r.kind == 0 and t == level_top and v == 0 and r.pitch in pads]
    else:
        if core_level and core_level.get("levelZones"):
            level_pitch = core_level["levelZones"][0]
        elif recipe.get("level", {}).get("pitch") is not None:
            level_pitch = recipe["level"]["pitch"]
        else:
            lo, hi = recipe.get("comfortable") or recipe["range"]
            level_pitch = (lo + hi) // 2
        notes = [i for i, (r, t, v) in enumerate(chosen) if r.kind == 0 and t == level_top and v == 0]
        candidates = [min(notes, key=lambda i: abs(chosen[i][0].pitch - level_pitch))] if notes else []
    candidates = candidates or [0]
    measured = 10 * math.log10(sum(10 ** ((stats[i]["lufs"] + chosen[i][0].volume + chosen[i][0].extra["fileGain"]) / 10)
                                   for i in candidates) / len(candidates))
    if rid in recipes.LEGACY_IDS and not kit:
        # A build-58 instrument: its full version matches the bank songs already play (the 58
        # zone nearest the level note, middle layer), not the 59 reference.
        reference = core.legacy_level(rid, chosen[candidates[0]][0].pitch)
    wanted = reference - measured + float(recipe.get("level", {}).get("trimDB", 0))
    peak = max(s["peakDB"] + r.volume for s, (r, _, _) in zip(stats, chosen))
    applied = min(wanted, core.PEAK_CEILING_DB - peak)
    makeup = round(min(core.MAKEUP_LIMIT_DB, max(0.0, wanted - applied)), 2)
    if codec == "flac":
        return _finish_flac(recipe, full, chosen, stats, rate, channels, applied, makeup, wanted, out_dir, work)
    listing = work / "list.txt"
    listing.write_text("".join(f"{s['path']} {10 ** ((applied + r.volume) / 20):.6f}\n" for s, (r, _, _) in zip(stats, chosen)))
    stream = work / "stream.raw"
    concat = audio.lab("concat", listing, stream, channels, f"gap={formats.GAP_FRAMES}")
    target = out_dir / f"{rid}.m4a"
    bitrate = "256k" if channels == 2 else "128k"
    priming = audio.encode_aac(stream, target, rate, channels, bitrate)
    decoded = work / "decoded.raw"
    audio.decode_m4a(target, decoded, rate, channels)
    zone_list = work / "zones.txt"
    zone_list.write_text("".join(f"{start} {s['frames']} {s['loopStart']} {s['loopEnd']}\n" for start, s in zip(concat["starts"], stats)))
    check = audio.lab("compare", stream, decoded, channels, zone_list, rate)["zones"]
    worst = max((c["errorDB"] for c, s in zip(check, stats) if s["peakDB"] + applied > -45), default=-99.0)
    if worst > core.MAX_ZONE_ERROR_DB[recipe["kind"]]:
        raise ValueError(f"{rid} (pack): AAC round trip off by {worst} dB in a zone")
    known = sources.load_sources()
    zones = []
    for (region, top, variant), s, start in zip(chosen, stats, concat["starts"]):
        source = known[region.extra["collection"]]
        # Opt-in (full.autoTune): the measured tuning the core applies, measured the same way (source_cents).
        tune = core.auto_tune(region, core.source_cents(source, region), recipe) if full.get("autoTune") and not kit else region.tune
        zones.append(formats.zone(region.pitch, top, variant, region.kind, start, s["frames"], s["loopStart"],
                                  s["loopEnd"] if s["loopEnd"] else 0, tune, makeup + region.extra["fileGain"],
                                  source=region.file, source_sha256=sources.file_sha(source, region.file), collection=source["id"],
                                  library_cents=region.extra.get("libraryTune")))
    if recipe.get("layerFillDB"):
        zones = pick.ordered(pick.fill_layers(zones, recipe["layerFillDB"]))
    flags = formats.FLAG_HERMITE | (formats.FLAG_KIT if kit else 0) | (formats.FLAG_RINGS_OUT if recipe.get("ringsOut") else 0) | \
        (formats.FLAG_STEREO if channels == 2 else 0)
    tops = sorted({z["velocityTop"] for z in zones if z["kind"] == 0})
    table = formats.zone_table(
        instrument_id=rid, file=target.name, codec=f"aac-lc {bitrate} {'stereo' if channels == 2 else 'mono'}",
        encoder=audio.encoder_version(), rate=rate, channels=channels, priming=priming, frames=concat["frames"],
        bytes_=target.stat().st_size, sha256=audio.sha256(target), pcm_sha256=audio.sha256(stream), flags=flags, layers=tops,
        zones=zones, tier="full", kind=recipe["kind"],
        level={"reference": "piano-v2", "gainDB": round(applied, 2), "makeupDB": makeup, "offsetDB": round(applied + makeup - wanted, 2),
               "matchedTo": "piano-v2 (as the core)"},
        digest={"worstErrorDB": worst, "clipped": concat["clipped"], "recipeSha256": recipes.sha256(rid), **_layer_gain_note(chosen)})
    table, changes = fit_table(table)
    for change in changes:
        print(f"  {rid}: {change}", flush=True)
    problems = kernel_problems(table)
    if problems:
        raise ValueError(f"{rid} (pack): the kernel would refuse the table: {problems[0]}")
    formats.write_json(out_dir / f"{rid}.json", table)
    for path in work.glob("*.raw"):
        path.unlink()
    return table


def _layer_gain_note(chosen: list) -> dict:
    """The digest's word that the stream holds the recipe's layer trims (`layerGainDB`), so that `retable` does not put
    them into the rows on top (84)."""
    return {"layerGainInAudio": True} if any("layerGainDB" in region.extra for region, _, _ in chosen) else {}


def _table_flags(recipe: dict, channels: int) -> int:
    kit = recipe["kind"] == "kit"
    return formats.FLAG_HERMITE | (formats.FLAG_KIT if kit else 0) | (formats.FLAG_RINGS_OUT if recipe.get("ringsOut") else 0) | \
        (formats.FLAG_STEREO if channels == 2 else 0)


def _finish_flac(recipe: dict, full: dict, chosen: list, stats: list, rate: int, channels: int, applied: float, makeup: float,
                 wanted: float, out_dir: Path, work: Path) -> dict:
    """The lossless half of `build_instrument` (65). The table is fitted to the kernel's limits first, so the stream
    holds exactly the zones the table keeps, back to back (no gaps, no seeks at install), then FLAC-encoded and
    decoded again to prove the PCM is bit-exact."""
    rid, kit = recipe["id"], recipe["kind"] == "kit"
    known = sources.load_sources()
    zones, position = [], 0
    for index, ((region, top, variant), s) in enumerate(zip(chosen, stats)):
        source = known[region.extra["collection"]]
        tune = core.auto_tune(region, core.source_cents(source, region), recipe) if full.get("autoTune") and not kit else region.tune
        z = formats.zone(region.pitch, top, variant, region.kind, position, s["frames"], s["loopStart"], s["loopEnd"] if s["loopEnd"] else 0,
                         tune, makeup + region.extra["fileGain"], source=region.file, source_sha256=sources.file_sha(source, region.file), collection=source["id"],
                         library_cents=region.extra.get("libraryTune"))
        z["_index"] = index
        zones.append(z)
        position += s["frames"]
    fitted, changes = fit_table({"rate": rate, "channels": channels, "zones": zones})
    for change in changes:
        print(f"  {rid}: {change}", flush=True)
    kept = fitted["zones"]
    listing = work / "list.txt"
    listing.write_text("".join(f"{stats[z['_index']]['path']} {10 ** ((applied + chosen[z['_index']][0].volume) / 20):.6f}\n" for z in kept))
    stream = work / "stream.raw"
    concat = audio.lab("concat", listing, stream, channels, "gap=0")
    for path in work.glob("zone*.raw"):   # the stream holds them now (disk: a hero piano is gigabytes of PCM)
        path.unlink()
    for z, start in zip(kept, concat["starts"]):
        z["offset"] = start
        del z["_index"]
    pcm_sha = audio.sha256(stream)
    target = out_dir / f"{rid}.flac"
    audio.encode_flac(stream, target, rate, channels)
    back_sha, back_bytes = audio.flac_pcm_sha256(target)
    if back_sha != pcm_sha or back_bytes != stream.stat().st_size:
        raise ValueError(f"{rid} (pack): the FLAC does not decode to the stream bit for bit")
    stream.unlink()
    tops = sorted({z["velocityTop"] for z in kept if z["kind"] == 0})
    table = formats.zone_table(
        instrument_id=rid, file=target.name, codec=f"flac 16-bit {'stereo' if channels == 2 else 'mono'}", encoder=audio.encoder_version(),
        rate=rate, channels=channels, priming=0, frames=concat["frames"], bytes_=target.stat().st_size, sha256=audio.sha256(target),
        pcm_sha256=pcm_sha, flags=_table_flags(recipe, channels), layers=tops, zones=kept, tier="full", kind=recipe["kind"],
        level={"reference": "piano-v2", "gainDB": round(applied, 2), "makeupDB": makeup, "offsetDB": round(applied + makeup - wanted, 2),
               "matchedTo": "piano-v2 (as the core)"},
        digest={"lossless": True, "clipped": concat["clipped"], "fitted": changes, "recipeSha256": recipes.sha256(rid),
                **_layer_gain_note(chosen)})
    problems = kernel_problems(table)
    if problems:
        raise ValueError(f"{rid} (pack): the kernel would refuse the table: {problems[0]}")
    formats.write_json(out_dir / f"{rid}.json", table)
    return table


LICENCE_URLS = {"CC0-1.0": "https://creativecommons.org/publicdomain/zero/1.0/", "CC-BY-3.0": "https://creativecommons.org/licenses/by/3.0/",
                "CC-BY-4.0": "https://creativecommons.org/licenses/by/4.0/", "Unlicense": "https://unlicense.org/"}


def _licence_member(source: dict) -> bytes:
    """The licence text a pack carries for a collection: the evidence file's bytes, or, when the evidence is a PDF
    (Karoryfer states CC0 in its user guide), a plain-text notice quoting it."""
    evidence = sources.stamp(source)["licenceEvidence"]
    path = sources.source_dir(source) / evidence["file"]
    if path.suffix.lower() != ".pdf":
        return path.read_bytes()
    return (f"{source['credit']}\n{source['homepage']}\n\nLicence: {source['licence']} {LICENCE_URLS.get(source['licence'], '')}\n\n"
            f"The collection states its licence in {evidence['file']} (sha256 {evidence['sha256']}):\n"
            f"\"{evidence['marker']}\"\n").encode()


def build_pack(entry: dict, version: int, root: Path) -> dict:
    code, pack_id = entry["code"], entry["id"]
    staging = root / f".{pack_id}.staging"
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True)
    work = Path(tempfile.mkdtemp(prefix=f"lg-pack-{pack_id}-"))
    known = sources.load_sources()
    # 65: an entry may choose its codec, its own version and the first app build that installs it.
    codec = entry.get("codec", "aac")
    min_app_build = int(entry.get("minAppBuild", MIN_APP_BUILD))
    version = int(entry.get("version", version))
    instruments, members, collections, credits = [], [], set(), set()
    try:
        for rid in entry["instruments"]:
            recipe = recipes.load(rid)
            table = build_instrument(recipe, staging, work, codec)
            notes = [z for z in table["zones"] if z["kind"] == 0]
            item = {
                "id": rid, "file": table["file"], "zonesFile": f"{rid}.json", "rate": table["rate"], "channels": table["channels"],
                "layers": len(table["layers"]), "roundRobin": 1 + max((z["variant"] for z in notes), default=0),
                "zones": len(table["zones"]), "releaseZones": sum(1 for z in table["zones"] if z["kind"] == 1),
                "installBytes": formats.ram_bytes(table), "downloadBytes": table["bytes"],
            }
            if codec == "flac":   # lossless: the installer requires the decoded PCM to hash to this exactly
                item["pcmSha256"] = table["pcmSha256"]
            instruments.append(item)
            for spec in recipes.parse_specs(recipe):
                collections.add(spec["collection"])
            credits.add(recipe.get("credit") or known[recipes.parse_specs(recipe)[0]["collection"]]["credit"])
            print(f"  {code} {rid}: {len(table['zones'])} zones, {table['bytes'] / 1e6:.1f} MB, {table['channels']} ch @ {table['rate']}", flush=True)
        files = []
        for item in instruments:
            for name in (item["file"], item["zonesFile"]):
                path = staging / name
                files.append({"path": name, "bytes": path.stat().st_size, "sha256": audio.sha256(path)})
                members.append((name, path))
        licences = []
        for collection in sorted(collections):
            source = known[collection]
            text = _licence_member(source)
            name = f"LICENSES/{collection}.txt"
            members.append((name, text))
            licences.append({"collection": collection, "licence": source["licence"], "file": name, "sha256": hashlib.sha256(text).hexdigest()})
        download = sum(f["bytes"] for f in files)
        install = sum(item["installBytes"] for item in instruments)
        manifest = formats.pack_manifest(pack_id=pack_id, code=code, version=version, title=entry["title"], instruments=instruments,
                                         files=files, licences=licences, credits=sorted(credits), download_bytes=download,
                                         install_bytes=install, min_app_build=min_app_build)
        manifest_bytes = (json.dumps(manifest, indent=1, ensure_ascii=False) + "\n").encode()
        file_name = f"{pack_id}-v{version}.tar"
        target = root / file_name
        formats.write_pack_tar(target, [("pack.json", manifest_bytes)] + members)
        size = target.stat().st_size
        if size > MAX_PACK_BYTES:
            print(f"  WARNING {file_name} is {size / 1e6:.0f} MB (> {MAX_PACK_BYTES / 1e6:.0f} MB)")
        return formats.packs_catalog_entry(
            pack_id=pack_id, code=code, version=version, title=entry["title"], file=file_name, bytes_=size, sha256=audio.sha256(target),
            manifest_sha256=hashlib.sha256(manifest_bytes).hexdigest(), install_bytes=install,
            instruments=[{key: item[key] for key in ("id", "layers", "roundRobin", "zones", "releaseZones", "channels", "rate", "installBytes")}
                         for item in instruments],
            licences=sorted({item["licence"] for item in licences}), credits=sorted(credits), min_app_build=min_app_build)
    finally:
        shutil.rmtree(work, ignore_errors=True)
        shutil.rmtree(staging, ignore_errors=True)


def write_catalog(entries: list[dict], root: Path) -> None:
    """packs.json next to the packs and the committed copy (identical bytes). Sound packs only: a deploy folder's
    packs.json merged with the server's (merge_catalog.py) also lists the model packs, which stay server-side (65)."""
    existing = {}
    for path in (root / "packs.json", COMMITTED_CATALOG):
        if path.exists():
            for pack in json.loads(path.read_text()).get("packs", []):
                if pack.get("kind") != "model":
                    existing[pack["id"]] = pack
    for entry in entries:
        existing[entry["id"]] = entry
    order = [p["id"] for p in plan()["packs"]]
    packs = sorted(existing.values(), key=lambda p: order.index(p["id"]) if p["id"] in order else 999)
    catalog = {"format": "LGPACKS", "formatVersion": 1, "baseURL": formats.PACKS_BASE_URL, "container": formats.PACK_CONTAINER,
               "minAppBuild": MIN_APP_BUILD, "packs": packs,
               "totals": {"packs": len(packs), "bytes": sum(p["bytes"] for p in packs), "installBytes": sum(p["installBytes"] for p in packs)}}
    text = json.dumps(catalog, indent=1, ensure_ascii=False) + "\n"
    (root / "packs.json").write_text(text)
    COMMITTED_CATALOG.write_text(text)


def round_mb(value: float) -> float:
    return math.floor(value / 1e5) / 10


def bank_problems(table: dict, bank: dict) -> list[str]:
    """84: a musician hears the app's own bank until the pack is in, and the pack from then on. A take the two share must
    sound the same note, in tune alike (`MAX_APART_CENTS`), or the song changes when the download ends. The two were
    tuned apart, so a slip in one of them shows here."""
    ours = {(z.get("collection"), z.get("source"), z["pitch"]): z["tuneCents"] for z in bank["zones"] if z["kind"] == 0}
    notes: dict[tuple, set[int]] = {}
    for collection, source, pitch in ours:
        notes.setdefault((collection, source), set()).add(pitch)
    problems = []
    for z in table["zones"]:
        take = (z.get("collection"), z.get("source"))
        if z["kind"] != 0 or take not in notes:
            continue
        if z["pitch"] not in notes[take]:
            problems.append(f"{z['source']} plays note {z['pitch']} here and {sorted(notes[take])} in the app's bank")
        elif abs(z["tuneCents"] - ours[(*take, z["pitch"])]) > MAX_APART_CENTS:
            problems.append(f"{z['source']} plays {z['tuneCents']:+g} cents here and {ours[(*take, z['pitch'])]:+g} in the app's bank")
    return problems


def instrument(root: Path, rid: str) -> tuple[dict, Path, tuple[int, int]] | None:
    """84: an instrument as the packs in `root` have it (packs.json says which version is there): its zone table, the
    archive and where its stream lies in it (first byte, past the last). None where no pack there holds it."""
    listed = root / "packs.json"
    for pack in json.loads(listed.read_text())["packs"] if listed.exists() else []:
        if pack.get("kind") == "model" or all(item["id"] != rid for item in pack["instruments"]) or not (root / pack["file"]).exists():
            continue
        with tarfile.open(root / pack["file"]) as tar:
            item = next(i for i in json.load(tar.extractfile("pack.json"))["instruments"] if i["id"] == rid)
            stream = tar.getmember(item["file"])
            return json.load(tar.extractfile(item["zonesFile"])), root / pack["file"], (stream.offset_data, stream.offset_data + stream.size)
    return None


def check(root: Path, hear: set[str] | None = None) -> list[str]:
    """Reads every pack as a minimal installer would (raw ustar headers, no tarfile): the file's
    size and sha256 against packs.json, pack.json first and its sha256, every member's sha256 and
    each zone table against its stream. Model packs hold no zone tables and are not kept here: skipped.
    84: then what a musician hears of each table: against the kernel's rules, its recipe and the app's own bank, and
    every melodic take against the key it stands on, asked of the audio itself (`hear`: only in these packs; all of them
    hold 16 hours). Returns the problems found."""
    import retune
    from verify import key_problems, partials, take_problems
    listens = audio.have_ffmpeg() and shutil.which(os.environ.get("CXX", "c++")) is not None
    problems = [] if listens else ["ffmpeg or a C++ compiler is missing: no take was checked against the key it stands on"]
    recorded: dict[str, set] = {}
    catalog = json.loads((root / "packs.json").read_text())
    for pack in catalog["packs"]:
        if pack.get("kind") == "model":
            continue
        path = root / pack["file"]
        if not path.exists():
            problems.append(f"{pack['file']}: missing")
            continue
        data = path.read_bytes()
        if len(data) != pack["bytes"] or hashlib.sha256(data).hexdigest() != pack["sha256"]:
            problems.append(f"{pack['file']}: size or sha256 differs from packs.json")
            continue
        members, lies, at = [], {}, 0
        while at + 512 <= len(data) and data[at:at + 512] != b"\0" * 512:
            header = data[at:at + 512]
            name = header[0:100].rstrip(b"\0").decode()
            prefix = header[345:500].rstrip(b"\0").decode()
            size = int(header[124:136].rstrip(b"\0 ").decode() or "0", 8)
            if header[156:157] not in (b"0", b"\0"):
                problems.append(f"{pack['file']}: {name} is not a regular file")
            members.append((f"{prefix}/{name}" if prefix else name, data[at + 512:at + 512 + size]))
            lies[members[-1][0]] = (at + 512, at + 512 + size)
            at += 512 + (size + 511) // 512 * 512
        if not members or members[0][0] != "pack.json" or hashlib.sha256(members[0][1]).hexdigest() != pack["manifestSha256"]:
            problems.append(f"{pack['file']}: pack.json is not first or does not match manifestSha256")
            continue
        manifest = json.loads(members[0][1])
        files = dict(members)
        for item in manifest["files"]:
            if hashlib.sha256(files.get(item["path"], b"")).hexdigest() != item["sha256"]:
                problems.append(f"{pack['file']}: {item['path']} sha256 differs")
        for instrument in manifest["instruments"]:
            table = json.loads(files[instrument["zonesFile"]])
            if hashlib.sha256(files[instrument["file"]]).hexdigest() != table["sha256"] or \
                    any(z["offset"] + z["frames"] > table["frames"] for z in table["zones"]):
                problems.append(f"{pack['file']}: {instrument['id']} table and stream disagree")
            # Build 61: six packs passed every check above and still failed on the iPhone ("Download failed"):
            # the kernel refused their tables. Check them by the kernel's own rules too.
            # 84: and by what a listener hears of a table: no silent take, no take on another note than its own, every
            # correction of the recipe in it, and the same notes as the bank in the app.
            recipe, bank = recipes.load(instrument["id"]), core.CORE / f"{instrument['id']}.json"
            app = json.loads(bank.read_text()) if bank.exists() else {"zones": []}
            recorded.setdefault(instrument["id"], set()).update(
                (z.get("collection"), z.get("source")) for z in table["zones"] + app["zones"])
            asked = listens and table["kind"] == "melodic" and (hear is None or pack["id"] in hear)
            heard = partials(table, path, lies[instrument["file"]]) if asked else []
            for problem in kernel_problems(table, manifest.get("headMs", DEFAULT_HEAD_MS)) + \
                    take_problems(table, recipes.pack_specs(recipe)) + retune.recipe_problems(table, recipe, full=True) + \
                    bank_problems(table, app) + key_problems(table, heard, recipe.get("soundsAt", 0)):
                problems.append(f"{pack['file']}: {instrument['id']}: {problem}")
    for rid, files in sorted(recorded.items()):
        problems += [f"recipes/{rid}.json: {problem}" for problem in retune.idle_entries(recipes.load(rid), files)]
    return problems


def repair_packs(root: Path) -> list[str]:
    """Packs whose tables the kernel refuses (build 61: the release-take gaps, the long sustained instruments): fit
    every table (`fit_table`), then write the pack again as the next version, `<id>-v<n+1>.tar` (audio untouched),
    so a phone that kept the old download or a failed install starts clean. Returns the packs changed."""
    import tarfile
    catalog = json.loads((root / "packs.json").read_text())
    changed, entries = [], []
    for pack in catalog["packs"]:
        if pack.get("kind") == "model":
            continue
        path = root / pack["file"]
        with tarfile.open(path) as tar:
            members = [(m.name, tar.extractfile(m).read()) for m in tar.getmembers()]
        names = dict(members)
        manifest = json.loads(names["pack.json"])
        head_ms = manifest.get("headMs", DEFAULT_HEAD_MS)
        dirty = False
        for item in manifest["instruments"]:
            table = json.loads(names[item["zonesFile"]])
            if not kernel_problems(table, head_ms):
                continue
            fitted, changes = fit_table(table, head_ms)
            problems = kernel_problems(fitted, head_ms)
            if problems:
                raise SystemExit(f"{pack['file']}: {item['id']} still refused after fitting: {problems[0]}")
            print(f"  {pack['id']} {item['id']}: {'; '.join(changes)}", flush=True)
            _set_table(names, item, fitted)
            dirty = True
        if not dirty:
            continue
        entry = _write_next_version(root, pack, members, names, manifest)
        entries.append(entry)
        changed.append(entry["file"])
    if entries:
        write_catalog(entries, root)
    return changed


def _set_table(names: dict, item: dict, table: dict) -> None:
    """A pack member table replaced (audio untouched) and its pack.json instrument row brought up to date."""
    names[item["zonesFile"]] = (json.dumps(table, indent=1, ensure_ascii=False) + "\n").encode()
    notes = [z for z in table["zones"] if z["kind"] == 0]
    item.update(layers=len(table["layers"]), roundRobin=1 + max((z["variant"] for z in notes), default=0),
                zones=len(table["zones"]), releaseZones=sum(1 for z in table["zones"] if z["kind"] == 1),
                installBytes=formats.ram_bytes(table))


def _write_next_version(root: Path, pack: dict, members: list, names: dict, manifest: dict) -> dict:
    """`<id>-v<n+1>.tar`: the members of version n in their order with the changed ones swapped in, pack.json
    updated (version, file sizes and sha256, totals); returns the packs.json entry."""
    version = pack["version"] + 1
    for item in manifest["files"]:
        data = names[item["path"]]
        item["bytes"], item["sha256"] = len(data), hashlib.sha256(data).hexdigest()
    manifest["version"] = version
    manifest["downloadBytes"] = sum(item["bytes"] for item in manifest["files"])
    manifest["installBytes"] = sum(item["installBytes"] for item in manifest["instruments"])
    manifest_bytes = (json.dumps(manifest, indent=1, ensure_ascii=False) + "\n").encode()
    names["pack.json"] = manifest_bytes
    file_name = f"{pack['id']}-v{version}.tar"
    target = root / file_name
    formats.write_pack_tar(target, [(name, names[name]) for name, _ in members])
    catalog_instruments = {i["id"]: i for i in manifest["instruments"]}
    entry = dict(pack, version=version, file=file_name, url=formats.PACKS_BASE_URL + file_name, bytes=target.stat().st_size,
                 sha256=audio.sha256(target), manifestSha256=hashlib.sha256(manifest_bytes).hexdigest(),
                 installBytes=manifest["installBytes"])
    if "instruments" in entry:
        entry["instruments"] = [dict(i, **{k: catalog_instruments[i["id"]][k] for k in ("layers", "roundRobin", "zones", "releaseZones",
                                                                                      "installBytes")})
                                for i in entry["instruments"]]
    return entry


def retable(table: dict, recipe: dict) -> tuple[dict, list[str]]:
    """A built pack table brought in line with its recipe's current zone choices without re-encoding: the zones
    point into the same stream. Zones whose source the recipe now excludes go; pitch, velocityTop and variants come from
    the recipe's regions (layer → `full.tops`, round robins in region order, as `pick.full_zones` would give
    them); tuning is measured where the recipe asks (`full.autoTune`, `core.source_cents` → `core.auto_tune`);
    the level is the recipe's (`core.row_gain`: `fileGain`, and a layer trim the audio does not hold), whatever the row
    played before, so a second run changes nothing (84: until then every run took a layer trim off once more). Release
    zones are kept as they are. Returns the table and what changed."""
    if recipe["kind"] == "kit":
        raise ValueError(f"{recipe['id']}: retable handles melodic tables")
    full = dict(recipe.get("full", {}))
    if full.get("parse"):
        recipe = dict(recipe, parse=full["parse"])
    known = sources.load_sources()
    regions = [r for r in core.load_regions(recipe, full=True) if r.kind == 0]
    by_source: dict[tuple, list] = {}
    for region in regions:
        by_source.setdefault((region.extra["collection"], region.file), []).append(region)
    # A source file may serve several layers or round robins. Tuning, the one thing a retable restates from the file,
    # belongs to the file, so regions sharing one must agree on it; a zone then follows the region of its own layer.
    for found in by_source.values():
        if len({round(float(r.tune), 2) for r in found}) > 1:
            raise ValueError(f"{recipe['id']}: regions sharing {found[0].file} are tuned differently; retable maps zones by file")
    layers = sorted({r.layer for r in regions})
    tops = full.get("tops") or pick.tops_for(min(8, len(layers)))
    if len(tops) != len(layers):
        raise ValueError(f"{recipe['id']}: {len(layers)} layers but full.tops {tops}")
    top_of = dict(zip(layers, tops))
    notes, dropped, moved = [], [], 0
    remapped = dict(table, digest=dict(table.get("digest", {}), retabled={"recipeSha256": recipes.sha256(table["id"])}))
    for z in table["zones"]:
        if z["kind"] != 0:
            continue
        found = by_source.get((z.get("collection"), z.get("source")))
        if not found:
            dropped.append(z.get("source"))
            continue
        region = next((r for r in found if top_of.get(r.layer) == z["velocityTop"]), found[0])
        if not pick.plays(region, top_of[region.layer]):
            dropped.append(z.get("source"))
            continue
        moved += region.pitch != z["pitch"]
        source = known[region.extra["collection"]]
        tune = core.auto_tune(region, core.source_cents(source, region), recipe) if full.get("autoTune") else region.tune
        gain = core.row_gain(remapped, region.extra["fileGain"], region.extra.get("layerGainDB", 0.0))
        # The zone sits on its region's centre, as a full build places it (a recipe keycenter moves it).
        row = dict(z, pitch=region.pitch, velocityTop=top_of[region.layer], tuneCents=round(float(tune), 2), gainDB=gain)
        row.pop("libraryCents", None)
        if round(float(region.extra["libraryTune"]), 2) != row["tuneCents"]:
            row["libraryCents"] = round(float(region.extra["libraryTune"]), 2)
        notes.append((region, row))
    notes.sort(key=lambda item: (item[1]["pitch"], item[1]["velocityTop"], item[0].layer, item[0].rr, item[0].file))
    ordered = [z for _, z in notes]
    previous = None
    for z in ordered:
        key = (z["pitch"], z["velocityTop"])
        z["variant"] = previous[1] + 1 if previous and previous[0] == key else 0
        previous = (key, z["variant"])
    releases = [dict(z) for z in table["zones"] if z["kind"] == 1]
    # Ringing out is a table flag, so it follows the recipe as a full build would set it.
    flags = (table["flags"] & ~formats.FLAG_RINGS_OUT) | (formats.FLAG_RINGS_OUT if recipe.get("ringsOut") else 0)
    fitted = dict(remapped, zones=ordered + releases, layers=sorted({z["velocityTop"] for z in ordered}), flags=flags)
    fitted["digest"]["retabled"]["droppedSources"] = sorted(dropped)
    changes = [f"{len(dropped)} zones dropped (excluded sources)", f"layers {fitted['layers']}",
               f"round robin {1 + max((z['variant'] for z in ordered), default=0)}",
               f"tuned {sum(1 for z in ordered if z['tuneCents'])} of {len(ordered)} zones"]
    if moved:
        changes.append(f"{moved} zones on a new key centre")
    if flags != table["flags"]:
        changes.append("rings out" if recipe.get("ringsOut") else "releases on note-off (no longer rings out)")
    return fitted, changes


def retable_packs(root: Path, ids: list[str]) -> list[str]:
    """`retable` the named instruments in every pack that holds them and write those packs as the next version
    (`_write_next_version`, audio untouched); other members stay byte for byte. Returns the packs written."""
    import tarfile
    catalog = json.loads((root / "packs.json").read_text())
    changed, entries = [], []
    for pack in catalog["packs"]:
        if pack.get("kind") == "model" or not any(i["id"] in ids for i in pack.get("instruments", [])):
            continue
        with tarfile.open(root / pack["file"]) as tar:
            members = [(m.name, tar.extractfile(m).read()) for m in tar.getmembers()]
        names = dict(members)
        manifest = json.loads(names["pack.json"])
        head_ms = manifest.get("headMs", DEFAULT_HEAD_MS)
        for item in manifest["instruments"]:
            if item["id"] not in ids:
                continue
            fitted, changes = retable(json.loads(names[item["zonesFile"]]), recipes.load(item["id"]))
            problems = kernel_problems(fitted, head_ms)
            if problems:
                raise SystemExit(f"{pack['file']}: {item['id']}: the kernel would refuse the retabled table: {problems[0]}")
            print(f"  {pack['id']} {item['id']}: {'; '.join(changes)}", flush=True)
            _set_table(names, item, fitted)
        entry = _write_next_version(root, pack, members, names, manifest)
        entries.append(entry)
        changed.append(entry["file"])
    if entries:
        write_catalog(entries, root)
    return changed


def restamp_flags(root: Path) -> list[str]:
    """Packs built before LG_V3_STEREO existed: add the flag to every 2-channel table and rewrite
    the archive (audio untouched; the same bytes a fresh build gives). Returns the packs changed."""
    import tarfile
    catalog = json.loads((root / "packs.json").read_text())
    changed, entries = [], []
    for pack in catalog["packs"]:
        path = root / pack["file"]
        with tarfile.open(path) as tar:
            members = [(m.name, tar.extractfile(m).read()) for m in tar.getmembers()]
        names = dict(members)
        manifest = json.loads(names["pack.json"])
        dirty = False
        for item in manifest["instruments"]:
            table = json.loads(names[item["zonesFile"]])
            if table["channels"] == 2 and not table["flags"] & formats.FLAG_STEREO:
                table["flags"] |= formats.FLAG_STEREO
                names[item["zonesFile"]] = (json.dumps(table, indent=1, ensure_ascii=False) + "\n").encode()
                dirty = True
        if not dirty:
            continue
        for item in manifest["files"]:
            data = names[item["path"]]
            item["bytes"], item["sha256"] = len(data), hashlib.sha256(data).hexdigest()
        manifest_bytes = (json.dumps(manifest, indent=1, ensure_ascii=False) + "\n").encode()
        names["pack.json"] = manifest_bytes
        formats.write_pack_tar(path, [(name, names[name]) for name, _ in members])
        pack = dict(pack, bytes=path.stat().st_size, sha256=audio.sha256(path),
                    manifestSha256=hashlib.sha256(manifest_bytes).hexdigest())
        entries.append(pack)
        changed.append(pack["file"])
    if entries:
        write_catalog(entries, root)
    return changed
