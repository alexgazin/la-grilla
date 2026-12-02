"""Manifest, contract checks and the size report for the committed instrument outputs.

`verify` needs no sources: it checks the committed core banks, zone tables, previews, manifest,
packs.json, licences and the generated catalog. With ffmpeg it decodes every bank again; with
--render (needs a C++ compiler) it renders the level and clipping checks through the kernel; with
--rebuild it re-encodes from the source cache and compares sha256 (deterministic rebuild check).
"""
from __future__ import annotations

import json
import tempfile
from pathlib import Path

import audio
import formats
import recipes
import sources

REPO = Path(__file__).resolve().parents[2]
INSTRUMENTS = REPO / "Resources" / "Instruments"
CORE = INSTRUMENTS / "core"
PREVIEWS = INSTRUMENTS / "previews"
LICENSES = INSTRUMENTS / "LICENSES"
MANIFEST = INSTRUMENTS / "manifest.json"
PACKS = INSTRUMENTS / "packs.json"
CORE_BUDGET_BYTES = 60_000_000          # core banks + previews: keeps the IPA under ~80 MB
LEVEL_TOLERANCE_DB = 1.5
PEAK_LIMIT_DB = -1.0
LGS2_MAX_ZONES, LGS2_MAX_FRAMES, MAX_LAYERS, MAX_VARIANTS = 384, 8_000_000, 8, 16
MIN_SEAM_DIP_DB, MAX_SEAM_BURST_DB, MAX_SEAM_JUMP = -3.0, 3.0, 1.5   # InstrumentMetrics.hpp


def allowed_distance(step: int) -> int:
    return (step + 1) // 2 + 1


def _collections(recipe: dict) -> list[str]:
    return sorted({spec["collection"] for spec in recipes.parse_specs(recipe)})


# MARK: Manifest

def write_manifest() -> dict:
    known = sources.load_sources()
    import core
    reference = core.reference_level()
    entries, used = {}, set()
    for rid in recipes.core_ids():
        recipe = recipes.load(rid)
        table_path = CORE / f"{rid}.json"
        if not table_path.exists():
            continue
        table = json.loads(table_path.read_text())
        files = {}
        for zone in table["zones"]:
            files[(zone["collection"], zone["source"])] = zone["sourceSha256"]
        source_files = [{"collection": c, "path": p, "sha256": s} for (c, p), s in sorted(files.items())]
        primary = known[_collections(recipe)[0]]
        entry = formats.manifest_entry(table, json_sha256=audio.sha256(table_path), json_bytes=table_path.stat().st_size,
                                       recipe=recipe, source=primary, source_files=source_files, recipe_sha256=recipes.sha256(rid))
        entry["collections"] = _collections(recipe)
        preview = PREVIEWS / f"{rid}.m4a"
        if preview.exists():
            entry["preview"] = {"file": f"previews/{rid}.m4a", "bytes": preview.stat().st_size, "sha256": audio.sha256(preview)}
        entries[rid] = entry
        used.update(_collections(recipe))
    LICENSES.mkdir(parents=True, exist_ok=True)
    for stale in LICENSES.glob("*.txt"):
        if stale.stem not in used:
            stale.unlink()
    licences = {}
    for collection in sorted(used):
        source = known[collection]
        target = LICENSES / f"{collection}.txt"
        stamp = sources.stamp(source)
        if stamp:
            evidence = stamp["licenceEvidence"]
            target.write_bytes((sources.source_dir(source) / evidence["file"]).read_bytes())
        licences[collection] = {"file": f"LICENSES/{collection}.txt", "licence": source["licence"], "url": source["url"],
                                "commit": source["commit"], "credit": source["credit"],
                                "creditRequired": bool(source.get("creditRequired")),
                                "sha256": audio.sha256(target) if target.exists() else None}
    pack_only = {}
    for recipe in recipes.catalog_recipes():
        if not recipe.get("packOnly"):
            continue
        preview = PREVIEWS / f"{recipe['id']}.m4a"
        pack_only[recipe["id"]] = {"pack": recipe["pack"], "collections": _collections(recipe),
                                   "preview": {"file": f"previews/{recipe['id']}.m4a", "bytes": preview.stat().st_size,
                                               "sha256": audio.sha256(preview)} if preview.exists() else None}
    core_bytes = sum(e["bytes"] + e["zonesBytes"] for e in entries.values())
    preview_bytes = sum(e.get("preview", {}).get("bytes", 0) for e in entries.values()) + \
        sum((e["preview"] or {}).get("bytes", 0) for e in pack_only.values())
    kinds = [recipes.load(rid)["kind"] for rid in entries]
    manifest = {
        "format": "LGINSTRUMENTS", "formatVersion": 1, "generator": "scripts/instruments/build.py",
        "encoder": audio.encoder_version(), "pinnedEncoder": audio.PINNED_ENCODER,
        "core": {"rate": 32000, "channels": 1, "codec": "aac-lc 128k mono", "gapFrames": formats.GAP_FRAMES, "zoneFormat": formats.ZONE_FORMAT},
        "reference": {key: reference[key] for key in ("id", "pitch", "velocityTop", "window", "lufs", "sha256")},
        "totals": {"instruments": kinds.count("melodic"), "kits": kinds.count("kit"), "textures": kinds.count("texture"),
                   "packOnly": len(pack_only),
                   "coreBytes": core_bytes, "previewBytes": preview_bytes, "ramBytes": sum(e["ramBytes"] for e in entries.values())},
        "instruments": entries, "packOnly": pack_only, "licences": licences,
    }
    MANIFEST.write_text(json.dumps(manifest, indent=1, ensure_ascii=False) + "\n")
    return manifest


# MARK: Checks

class Findings:
    def __init__(self):
        self.failures, self.warnings = [], []

    def fail(self, message):
        self.failures.append(message)

    def warn(self, message):
        self.warnings.append(message)


def check_table(rid: str, recipe: dict, table: dict, f: Findings) -> None:
    zones = table["zones"]
    notes = [z for z in zones if z["kind"] == 0]
    if not (8000 <= table["rate"] <= 48000) or not (1 <= len(zones) <= LGS2_MAX_ZONES):
        f.fail(f"{rid}: rate {table['rate']} or zone count {len(zones)} out of bounds")
    if sum(z["frames"] for z in zones) > LGS2_MAX_FRAMES:
        f.fail(f"{rid}: more than {LGS2_MAX_FRAMES} frames")
    tops = sorted({z["velocityTop"] for z in notes})
    if not tops or tops[-1] != 127 or len(tops) > MAX_LAYERS or tops != table["layers"]:
        f.fail(f"{rid}: layers {tops} (the hardest must be 127, at most {MAX_LAYERS})")
    previous = None
    for z in notes:
        key = (z["pitch"], z["velocityTop"], z["variant"])
        if previous and key <= previous:
            f.fail(f"{rid}: zones not strictly rising at {key}")
        same = previous and previous[:2] == key[:2]
        if (same and z["variant"] != previous[2] + 1) or (not same and z["variant"] != 0) or z["variant"] >= MAX_VARIANTS:
            f.fail(f"{rid}: variants not 0, 1, 2… at {key}")
        previous = key
        if not (32 <= z["frames"] <= table["rate"] * 8):
            f.fail(f"{rid}: zone {key} has {z['frames']} frames")
        if z["loopStart"] and not (0 < z["loopStart"] <= z["frames"] - 1024 and z["loopEnd"] == z["frames"]):
            f.fail(f"{rid}: zone {key} loop {z['loopStart']}…{z['loopEnd']} breaks the rules")
        if z["loopStart"] and table["flags"] & formats.FLAG_RINGS_OUT:
            f.fail(f"{rid}: a bank that rings out cannot loop ({key})")
    end = 0
    for z in sorted(zones, key=lambda z: z["offset"]):
        if z["offset"] < end or z["offset"] + z["frames"] > table["frames"]:
            f.fail(f"{rid}: zone at {z['offset']} overlaps or leaves the stream")
        end = z["offset"] + z["frames"]
    # Range coverage (melodic and textures) or pad completeness (kits).
    if recipe["kind"] == "kit":
        pads = sorted({z["pitch"] for z in notes})
        labelled = sorted(int(p) for p in recipe.get("padLabels", {}))
        if pads != labelled:
            f.fail(f"{rid}: pads {pads} differ from the labelled pads {labelled}")
        if recipe.get("chokeGroups") and not all(set(g) <= set(pads) for g in recipe["chokeGroups"]):
            f.fail(f"{rid}: choke group pads missing")
        # 59: a pad plays at its recorded pitch. An SFZ that tunes a kit an octave down and back up
        # with a controller (Karoryfer's tune=-1200 + tune_oncc) needs the recipe's "tune": 1200.
        detuned = [z for z in notes if abs(z.get("tuneCents", 0)) > 100]
        if detuned:
            f.fail(f"{rid}: {len(detuned)} pads tuned {detuned[0]['tuneCents']:+.0f} cents (pads play at their recorded pitch)")
    else:
        lo, hi = recipe["range"]
        allowed = int(recipe.get("maxGap", allowed_distance(int(recipe["_core"].get("step", 3)))))
        for top in tops:
            pitches = sorted({z["pitch"] for z in notes if z["velocityTop"] == top})
            gaps = [p for p in range(lo, hi + 1) if min(abs(q - p) for q in pitches) > allowed]
            if gaps:
                f.fail(f"{rid}: layer {top} leaves {len(gaps)} pitches farther than {allowed} st from a zone ({gaps[0]}…{gaps[-1]})")
    # Level, clipping and seams from the build digest (measured on the AAC round trip).
    level = table.get("level", {})
    if abs(level.get("offsetDB", 0)) > LEVEL_TOLERANCE_DB:
        f.fail(f"{rid}: level {level.get('offsetDB')} dB from the reference (±{LEVEL_TOLERANCE_DB})")
    digest = table.get("digest", {})
    for z, d in zip(zones, digest.get("zones", [])):
        if d["peakDB"] > PEAK_LIMIT_DB + 0.05:
            f.fail(f"{rid}: zone {z['pitch']}/{z['velocityTop']} peaks at {d['peakDB']} dBFS")
        if z["loopStart"]:
            if d.get("seamBurstDB", 0) > MAX_SEAM_BURST_DB or d.get("seamJump", 0) > MAX_SEAM_JUMP or d.get("seamDipDB", 0) < MIN_SEAM_DIP_DB:
                f.fail(f"{rid}: loop seam clicks in zone {z['pitch']}/{z['velocityTop']} "
                       f"(burst {d.get('seamBurstDB')} dB, jump {d.get('seamJump')}, dip {d.get('seamDipDB')} dB)")
    if digest.get("clipped"):
        f.fail(f"{rid}: {digest['clipped']} samples clipped while mixing")


def check_caps(rid: str, recipe: dict, table: dict, f: Findings) -> None:
    ram_cap, disk_cap = recipes.TIERS[recipe["tier"]]
    if table["bytes"] > disk_cap * 1e6:
        f.fail(f"{rid}: {table['bytes'] / 1e6:.2f} MB over the {recipe['tier']} disk cap {disk_cap} MB")
    if formats.ram_bytes(table) > ram_cap * 1e6:
        f.fail(f"{rid}: {formats.ram_bytes(table) / 1e6:.2f} MB RAM over the {recipe['tier']} cap {ram_cap} MB")


def check_decoded(rid: str, table: dict, f: Findings) -> None:
    """Decode the committed bank: it must hold every zone, peak under −0.3 dBFS and keep its seams."""
    with tempfile.TemporaryDirectory() as folder:
        raw = Path(folder) / "decoded.raw"
        audio.decode_m4a(CORE / table["file"], raw, table["rate"], table["channels"])
        frames = raw.stat().st_size // (2 * table["channels"])
        if frames < table["frames"]:
            f.fail(f"{rid}: decodes to {frames} frames, the table needs {table['frames']}")
            return
        zones = Path(folder) / "zones.txt"
        zones.write_text("".join(f"{z['offset']} {z['frames']} {z['loopStart']} {z['loopEnd']}\n" for z in table["zones"]))
        try:
            seams = audio.lab("compare", raw, raw, table["channels"], zones, table["rate"])["zones"]
        except Exception as error:  # noqa: BLE001  (no compiler: the digest stands)
            f.warn(f"{rid}: lgs_lab unavailable ({error}); decoded seams not rechecked")
            return
        for z, s in zip(table["zones"], seams):
            if z["loopStart"] and (s["seamBurstDB"] > MAX_SEAM_BURST_DB or s["seamJump"] > MAX_SEAM_JUMP or s["seamDipDB"] < MIN_SEAM_DIP_DB):
                f.fail(f"{rid}: decoded seam clicks in zone {z['pitch']}/{z['velocityTop']}")
        level = audio.lab("measure", raw, table["channels"], table["rate"])
        if level["peakDB"] > -0.3:
            f.fail(f"{rid}: decoded stream peaks at {level['peakDB']} dBFS")


def check_render(rid: str, recipe: dict, table: dict, reference_lufs: float, f: Findings) -> None:
    """Velocity 100 on the level note through the kernel, against piano-v2 rendered the same way."""
    import previews
    if recipe["kind"] == "kit":
        return
    pitch = table["level"]["levelZones"][0]
    lufs = previews.render_level(table, pitch)
    if abs(lufs - reference_lufs) > LEVEL_TOLERANCE_DB:
        f.fail(f"{rid}: kernel render at velocity 100 is {lufs - reference_lufs:+.2f} dB from piano-v2")


def run(rebuild=None, render=False, strict=False) -> int:
    f = Findings()
    manifest = json.loads(MANIFEST.read_text()) if MANIFEST.exists() else {"instruments": {}, "licences": {}}
    have_ffmpeg = audio.have_ffmpeg()
    reference_lufs = None
    if render:
        import previews
        reference_lufs = previews.reference_render_level()
    total = 0
    for rid in recipes.core_ids():
        recipe = recipes.load(rid)
        table_path, entry = CORE / f"{rid}.json", manifest["instruments"].get(rid)
        if not table_path.exists() or not entry:
            f.fail(f"{rid}: missing core bank or manifest entry")
            continue
        table = json.loads(table_path.read_text())
        bank = CORE / table["file"]
        if not bank.exists() or bank.stat().st_size != table["bytes"] or audio.sha256(bank) != table["sha256"]:
            f.fail(f"{rid}: {table['file']} does not match its zone table")
        if entry["sha256"] != table["sha256"] or entry["zonesSha256"] != audio.sha256(table_path):
            f.fail(f"{rid}: manifest entry is stale")
        if entry.get("recipeSha256") != recipes.sha256(rid):
            f.warn(f"{rid}: the recipe changed since the bank was built")
        preview = PREVIEWS / f"{rid}.m4a"
        if not preview.exists():
            f.fail(f"{rid}: preview missing")
        elif entry.get("preview", {}).get("sha256") != audio.sha256(preview):
            f.fail(f"{rid}: preview does not match the manifest")
        for collection in _collections(recipe):
            if not (LICENSES / f"{collection}.txt").exists():
                f.fail(f"{rid}: LICENSES/{collection}.txt missing")
        check_table(rid, recipe, table, f)
        check_caps(rid, recipe, table, f)
        if have_ffmpeg:
            check_decoded(rid, table, f)
        if render:
            check_render(rid, recipe, table, reference_lufs, f)
        total += table["bytes"] + table_path.stat().st_size + (preview.stat().st_size if preview.exists() else 0)
    for recipe in recipes.catalog_recipes():
        if recipe.get("packOnly"):
            preview = PREVIEWS / f"{recipe['id']}.m4a"
            known_preview = (manifest.get("packOnly", {}).get(recipe["id"]) or {}).get("preview") or {}
            if not preview.exists() or known_preview.get("sha256") != audio.sha256(preview):
                f.fail(f"{recipe['id']} (pack-only): preview missing or not in the manifest")
            else:
                total += preview.stat().st_size
    if total > CORE_BUDGET_BYTES:
        f.fail(f"core + previews = {total / 1e6:.1f} MB, over the {CORE_BUDGET_BYTES / 1e6:.0f} MB budget")
    import catalog
    for stale in catalog.generate(check=True):
        f.fail(f"{stale} is not current: run build.py catalog")
    if PACKS.exists():
        catalog_packs = json.loads(PACKS.read_text())
        for pack in catalog_packs["packs"]:
            if not pack["url"].startswith(formats.PACKS_BASE_URL) or len(pack["sha256"]) != 64 or pack["bytes"] <= 0:
                f.fail(f"packs.json: {pack['id']} is malformed")
            missing = [i["id"] for i in pack["instruments"] if not (recipes.RECIPES / f"{i['id']}.json").exists()]
            if missing:
                f.fail(f"packs.json: {pack['id']} lists unknown instruments {missing}")
    if rebuild is not None:
        rebuild_check(rebuild or ["all"], f)
    for message in f.warnings:
        print("warning:", message)
    for message in f.failures:
        print("FAIL:", message)
    print(f"{len(recipes.core_ids())} banks, core + previews {total / 1e6:.1f} MB; "
          f"{len(f.failures)} failures, {len(f.warnings)} warnings")
    return 1 if f.failures or (strict and f.warnings) else 0


def rebuild_check(ids: list[str], f: Findings) -> None:
    """Rebuild from the source cache into a temporary folder: same inputs → same sha256."""
    import core
    if ids == ["all"]:
        ids = recipes.core_ids()
    drift = audio.encoder_version() != audio.PINNED_ENCODER
    with tempfile.TemporaryDirectory() as folder:
        for rid in ids:
            committed = json.loads((CORE / f"{rid}.json").read_text())
            rebuilt = core.build(recipes.load(rid), Path(folder))
            if rebuilt["pcmSha256"] != committed["pcmSha256"]:
                f.fail(f"{rid}: rebuilt PCM differs (pcmSha256 {rebuilt['pcmSha256'][:12]} vs {committed['pcmSha256'][:12]})")
            elif rebuilt["sha256"] != committed["sha256"]:
                (f.warn if drift else f.fail)(f"{rid}: rebuilt AAC differs{' (encoder drift)' if drift else ''}")
            else:
                print(f"rebuild {rid}: identical")


# MARK: Report

def report() -> int:
    rows, failures = [], 0
    for rid in recipes.core_ids():
        recipe = recipes.load(rid)
        path = CORE / f"{rid}.json"
        if not path.exists():
            continue
        table = json.loads(path.read_text())
        preview = PREVIEWS / f"{rid}.m4a"
        rows.append((rid, recipe["family"], recipe["tier"], recipe["kind"], table["bytes"], formats.ram_bytes(table),
                     preview.stat().st_size if preview.exists() else 0))
        ram_cap, disk_cap = recipes.TIERS[recipe["tier"]]
        if table["bytes"] > disk_cap * 1e6 or formats.ram_bytes(table) > ram_cap * 1e6:
            failures += 1
    by_family = {}
    for rid, family, tier, kind, disk, ram, preview in rows:
        item = by_family.setdefault(family, [0, 0, 0, 0])
        item[0] += 1
        item[1] += disk
        item[2] += ram
        item[3] += preview
    print(f"{'family':12s} {'n':>3s} {'disk MB':>8s} {'RAM MB':>8s} {'preview kB':>10s}")
    for family, (count, disk, ram, preview) in sorted(by_family.items()):
        print(f"{family:12s} {count:3d} {disk / 1e6:8.2f} {ram / 1e6:8.2f} {preview / 1e3:10.0f}")
    disk = sum(r[4] for r in rows)
    preview = sum(r[6] for r in rows)
    print(f"{'total':12s} {len(rows):3d} {disk / 1e6:8.2f} {sum(r[5] for r in rows) / 1e6:8.2f} {preview / 1e3:10.0f}")
    print(f"core + previews {(disk + preview) / 1e6:.2f} MB (budget {CORE_BUDGET_BYTES / 1e6:.0f} MB); IPA estimate "
          f"{14 + (disk + preview) / 1e6:.0f} MB (build 58 IPA ≈ 14 MB)")
    print("largest:", ", ".join(f"{r[0]} {r[4] / 1e6:.2f}" for r in sorted(rows, key=lambda r: -r[4])[:10]))
    if PACKS.exists():
        packs = json.loads(PACKS.read_text())["packs"]
        print(f"packs: {len(packs)}, download {sum(p['bytes'] for p in packs) / 1e9:.2f} GB, "
              f"install {sum(p['installBytes'] for p in packs) / 1e9:.2f} GB, largest "
              f"{max(p['bytes'] for p in packs) / 1e6:.0f} MB")
    over = disk + preview > CORE_BUDGET_BYTES
    return 1 if failures or over else 0

