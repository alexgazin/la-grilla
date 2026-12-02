"""Full packs: every note, layer, round robin and release sample, at the source rate.

Per pack (pack_plan.json): for each instrument, all source regions → lgs_lab prep (onset trim, tail
to −60 dB or `maxSeconds`, loop search on sustains) → one AAC stream (stereo 256 kbps where the
source is stereo, mono 128 kbps otherwise) + its LGS3 zone table → `pack.json` → one uncompressed
ustar archive `<packID>-v<version>.tar` in $LG_SOUND_PACKS (default /home/user/sound-packs).
`packs.json` (the remote catalog, also committed as Resources/Instruments/packs.json) lists every
pack's file, size and sha256. Packs are never committed.
"""
from __future__ import annotations

import hashlib
import json
import math
import os
import shutil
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


def build_instrument(recipe: dict, out_dir: Path, work: Path) -> dict:
    rid = recipe["id"]
    kit = recipe["kind"] == "kit"
    full = dict(recipe.get("full", {}))
    if full.get("parse"):   # the full version can read a richer program (e.g. stereo samples)
        recipe = dict(recipe, parse=full["parse"])
    regions = core.load_regions(recipe)
    chosen = pick.full_zones(regions, full, kit)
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
    keep = [i for i, s in enumerate(stats) if s["sourcePeakDB"] >= -55 and s["frames"] >= 64]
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
    measured = 10 * math.log10(sum(10 ** ((stats[i]["lufs"] + chosen[i][0].volume) / 10) for i in candidates) / len(candidates))
    if rid in recipes.LEGACY_IDS and not kit:
        # A build-58 instrument: its full version matches the bank songs already play (the 58
        # zone nearest the level note, middle layer), not the 59 reference.
        reference = core.legacy_level(rid, chosen[candidates[0]][0].pitch)
    wanted = reference - measured + float(recipe.get("level", {}).get("trimDB", 0))
    peak = max(s["peakDB"] + r.volume for s, (r, _, _) in zip(stats, chosen))
    applied = min(wanted, core.PEAK_CEILING_DB - peak)
    makeup = round(min(core.MAKEUP_LIMIT_DB, max(0.0, wanted - applied)), 2)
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
        zones.append(formats.zone(region.pitch, top, variant, region.kind, start, s["frames"], s["loopStart"],
                                  s["loopEnd"] if s["loopEnd"] else 0, region.tune, makeup,
                                  source=region.file, source_sha256=sources.file_sha(source, region.file), collection=source["id"]))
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
        digest={"worstErrorDB": worst, "clipped": concat["clipped"]})
    formats.write_json(out_dir / f"{rid}.json", table)
    for path in work.glob("*.raw"):
        path.unlink()
    return table


def build_pack(entry: dict, version: int, root: Path) -> dict:
    code, pack_id = entry["code"], entry["id"]
    staging = root / f".{pack_id}.staging"
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True)
    work = Path(tempfile.mkdtemp(prefix=f"lg-pack-{pack_id}-"))
    known = sources.load_sources()
    instruments, members, collections, credits = [], [], set(), set()
    try:
        for rid in entry["instruments"]:
            recipe = recipes.load(rid)
            table = build_instrument(recipe, staging, work)
            notes = [z for z in table["zones"] if z["kind"] == 0]
            instruments.append({
                "id": rid, "file": table["file"], "zonesFile": f"{rid}.json", "rate": table["rate"], "channels": table["channels"],
                "layers": len(table["layers"]), "roundRobin": 1 + max((z["variant"] for z in notes), default=0),
                "zones": len(table["zones"]), "releaseZones": sum(1 for z in table["zones"] if z["kind"] == 1),
                "installBytes": formats.ram_bytes(table), "downloadBytes": table["bytes"],
            })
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
            evidence = sources.stamp(source)["licenceEvidence"]
            text = (sources.source_dir(source) / evidence["file"]).read_bytes()
            name = f"LICENSES/{collection}.txt"
            members.append((name, text))
            licences.append({"collection": collection, "licence": source["licence"], "file": name, "sha256": evidence["sha256"]})
        download = sum(f["bytes"] for f in files)
        install = sum(item["installBytes"] for item in instruments)
        manifest = formats.pack_manifest(pack_id=pack_id, code=code, version=version, title=entry["title"], instruments=instruments,
                                         files=files, licences=licences, credits=sorted(credits), download_bytes=download,
                                         install_bytes=install, min_app_build=MIN_APP_BUILD)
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
            licences=sorted({item["licence"] for item in licences}), credits=sorted(credits), min_app_build=MIN_APP_BUILD)
    finally:
        shutil.rmtree(work, ignore_errors=True)
        shutil.rmtree(staging, ignore_errors=True)


def write_catalog(entries: list[dict], root: Path) -> None:
    """packs.json next to the packs and the committed copy (identical bytes)."""
    existing = {}
    for path in (root / "packs.json", COMMITTED_CATALOG):
        if path.exists():
            for pack in json.loads(path.read_text()).get("packs", []):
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


def check(root: Path) -> list[str]:
    """Reads every pack as a minimal installer would (raw ustar headers, no tarfile): the file's
    size and sha256 against packs.json, pack.json first and its sha256, every member's sha256 and
    each zone table against its stream. Returns the problems found."""
    problems = []
    catalog = json.loads((root / "packs.json").read_text())
    for pack in catalog["packs"]:
        path = root / pack["file"]
        if not path.exists():
            problems.append(f"{pack['file']}: missing")
            continue
        data = path.read_bytes()
        if len(data) != pack["bytes"] or hashlib.sha256(data).hexdigest() != pack["sha256"]:
            problems.append(f"{pack['file']}: size or sha256 differs from packs.json")
            continue
        members, at = [], 0
        while at + 512 <= len(data) and data[at:at + 512] != b"\0" * 512:
            header = data[at:at + 512]
            name = header[0:100].rstrip(b"\0").decode()
            prefix = header[345:500].rstrip(b"\0").decode()
            size = int(header[124:136].rstrip(b"\0 ").decode() or "0", 8)
            if header[156:157] not in (b"0", b"\0"):
                problems.append(f"{pack['file']}: {name} is not a regular file")
            members.append((f"{prefix}/{name}" if prefix else name, data[at + 512:at + 512 + size]))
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
    return problems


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
