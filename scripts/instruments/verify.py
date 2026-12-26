"""Manifest, contract checks and the size report for the committed instrument outputs.

`verify` needs no sources: it checks the committed core banks, zone tables (by their own rules and
against their recipes), previews, manifest, packs.json, licences and the generated catalog. With ffmpeg and a C++ compiler
it decodes every bank again and listens for the key of every take (84, `key_problems`); with --render it renders the level
and clipping checks through the kernel; with --rebuild it re-encodes from the source cache and compares sha256
(deterministic rebuild check).
"""
from __future__ import annotations

import json
import tempfile
from collections import Counter
from pathlib import Path

import audio
import formats
import recipes
import regions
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
MAX_ZONE_GAIN_DB = 12   # GrillaKernel.cpp checkZones3
MAX_BANK_CENTS = 15     # 84: how far a bank as a whole may sound from its notes (`bank_cents`)
# 84: a take's partials (`key_problems`): how far under its strongest one a harmonic counts as missing, how far under
# another as faint and as strong, and the share of an instrument's takes that shows where the whole of it sounds.
MISSING_PARTIAL_DB, FAINT_PARTIAL_DB, STRONG_PARTIAL_DB, OCTAVE_SHARE = 30, 20, 6, 1 / 3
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


def take_problems(table: dict, specs: list[dict]) -> list[str]:
    """Rows that cannot play the note asked for (84): a take too short to hold a sound, and a file whose name says
    another note than its row. Collections count octaves their own way, so the octave is worked out from the files the
    bank took from the same collection; a note the recipe states (`keycenter`) was read off the recording and stands."""
    problems, named = [], {}
    for z in table["zones"]:
        if z["kind"] == formats.KIND_NOTE and z["frames"] < formats.MIN_ZONE_SECONDS * table["rate"]:
            problems.append(f"{z['pitch']}/{z['velocityTop']}/{z['variant']} lasts {1000 * z['frames'] / table['rate']:.0f} ms: a silent note")
        path = z.get("source") or ""
        note = None if table["kind"] == "kit" else regions.named_note(path)
        if note is not None and not any(regions.recorded_note(s, path) is not None for s in specs if s["collection"] == z.get("collection")):
            named.setdefault(z.get("collection"), []).append((z["pitch"] - note, z))
    for rows in named.values():
        octave = Counter(12 * round(off / 12) for off, _ in rows).most_common(1)[0][0]
        problems += [f"{z['source']} plays as note {z['pitch']}, {off - octave:+d} semitones from the note in its name"
                     for off, z in rows if off != octave]
    return problems


def partials(table: dict, source: Path, member: tuple[int, int] | None = None) -> list[dict]:
    """What the take of every note row holds of its key, read off the audio (`audio.partials`)."""
    takes = [(z["offset"], z["frames"], 440 * 2 ** ((z["pitch"] - 69) / 12 - z["tuneCents"] / 1200)) for z in table["zones"] if z["kind"] == formats.KIND_NOTE]
    return audio.partials(source, takes, table["rate"], table["channels"], member)


def key_problems(table: dict, takes: list[dict], sounds_at: int = 0) -> list[str]:
    """Takes that do not sound the key they stand on (84), asked of the recording itself (`audio.partials`, one entry per
    note row). The clavisynth played every key two octaves up and passed everything else here: its files were named so, its
    table followed the names, and names, table and recipe agreed with one another. So first: does each take hold one of
    the first three harmonics of its key? The limit lies between what was measured in every bank and pack: the notes that
    are right and have least of them (the vibraphone's F3, the lowest strings of the pianos) keep them 20 to 29 dB under
    their strongest partial, the clavisynth's lay 32 to 57 under. Then: does the instrument as a whole hold what a sound on
    its keys must? A single take may lack the odd harmonics by nature (a bell, a muted fifth, a fifth of them at most);
    where a third does, the sound lies an octave or a twelfth higher, and where the partials between the harmonics are the
    strong ones, an octave lower, unless the recipe says that this sound reads elsewhere (`soundsAt`)."""
    if table["kind"] != "melodic" or not takes:
        return []
    rows = list(zip((z for z in table["zones"] if z["kind"] == formats.KIND_NOTE), takes))

    def level(take, *harmonics):
        return max(take["levels"][h - 1] for h in harmonics)

    empty = [(z, take) for z, take in rows if level(take, 1, 2, 3) < -MISSING_PARTIAL_DB]
    if len(empty) > OCTAVE_SHARE * len(rows):
        away = sorted(take["strongest"] for _, take in empty)[len(empty) // 2]
        return [f"{len(empty)} of {len(rows)} takes hold none of the first three harmonics of their notes; their strongest partial lies {away:+.0f} semitones away"]
    problems = [f"{z['source']} plays as note {z['pitch']} and holds none of its first three harmonics; its strongest partial lies "
                f"{take['strongest']:+.0f} semitones away" for z, take in empty]
    counts = {"an octave above": sum(level(take, 1, 3, 5) < level(take, 2) - FAINT_PARTIAL_DB for take in takes),
              "a twelfth above": sum(level(take, 1, 2, 4, 5) < level(take, 3) - FAINT_PARTIAL_DB for take in takes),
              "an octave below": 0 if sounds_at else sum(max(take["between"][:2]) > level(take, 1, 2, 3, 4, 5, 6) - STRONG_PARTIAL_DB for take in takes)}
    return problems + [f"{count} of {len(takes)} takes sound {where} their notes" for where, count in counts.items() if count > OCTAVE_SHARE * len(takes)]


def bank_cents(table: dict, sounds_at: int = 0) -> float:
    """How far a bank as a whole sounds from its notes, in cents: the median of what the build read in each take plus the
    tuning the take plays with. One reading can sit on a wrong partial, so only those within 75 cents of the note count,
    and fewer than six say nothing (0)."""
    readings = [(z, d.get("measuredCents")) for z, d in zip(table["zones"], table.get("digest", {}).get("zones") or [])]
    near = sorted(cents for cents in (read + z["tuneCents"] - 100 * sounds_at for z, read in readings if read is not None) if abs(cents) <= 75)
    return near[len(near) // 2] if len(near) >= 6 else 0.0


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
        if abs(z["gainDB"]) > MAX_ZONE_GAIN_DB:
            f.fail(f"{rid}: zone {key} plays {z['gainDB']:+} dB (the kernel takes ±{MAX_ZONE_GAIN_DB})")
        if z["loopStart"] and not (0 < z["loopStart"] <= z["frames"] - 1024 and z["loopEnd"] == z["frames"]):
            f.fail(f"{rid}: zone {key} loop {z['loopStart']}…{z['loopEnd']} breaks the rules")
        if z["loopStart"] and table["flags"] & formats.FLAG_RINGS_OUT:
            f.fail(f"{rid}: a bank that rings out cannot loop ({key})")
    for problem in take_problems(table, recipes.parse_specs(recipe)):
        f.fail(f"{rid}: {problem}")
    end = 0
    for offset, frames in sorted({(z["offset"], z["frames"]) for z in zones}):   # two layers may share one take
        if offset < end or offset + frames > table["frames"]:
            f.fail(f"{rid}: zone at {offset} overlaps or leaves the stream")
        end = offset + frames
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
    # 84: the notes sound where the table says. A bank whose files are named an octave off played there (the finger bass,
    # the solo cello); a sound whose reading lies elsewhere by nature says so in its recipe (`soundsAt`).
    read_at, sounds_at = digest.get("medianSemitoneOffset") or 0, recipe.get("soundsAt", 0)
    if read_at != sounds_at:
        f.fail(f"{rid}: its takes read {read_at:+d} semitones from their notes, the recipe expects {sounds_at:+d}")
    off = bank_cents(table, sounds_at)
    if abs(off) > MAX_BANK_CENTS:
        f.fail(f"{rid}: the bank as a whole sounds {off:+.0f} cents off (its own readings plus its tuning, at most ±{MAX_BANK_CENTS})")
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


def check_decoded(rid: str, table: dict, f: Findings, sounds_at: int = 0) -> None:
    """Decode the committed bank: it must hold every zone, peak under −0.3 dBFS, keep its seams and sound its keys."""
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
        if table["kind"] == "melodic":
            for problem in key_problems(table, partials(table, raw), sounds_at):
                f.fail(f"{rid}: {problem}")


def check_render(rid: str, recipe: dict, table: dict, reference_lufs: float, f: Findings) -> None:
    """Velocity 100 on the level note through the kernel, against piano-v2 rendered the same way."""
    import previews
    if recipe["kind"] == "kit":
        return
    pitch = table["level"]["levelZones"][0]
    lufs = previews.render_level(table, pitch)
    if abs(lufs - reference_lufs) > LEVEL_TOLERANCE_DB:
        f.fail(f"{rid}: kernel render at velocity 100 is {lufs - reference_lufs:+.2f} dB from piano-v2")


def check_names(recipe: dict, f: Findings) -> None:
    """84: a `fileTune` name the recipe's own filters would not let in corrects nothing. (Whether a name is spelt like a
    file that exists, only `check-packs` can say: the packs hold every take.)"""
    for spec in recipes.parse_specs(recipe) + (recipes.pack_specs(recipe) if recipe.get("full", {}).get("parse") else []):
        root = spec.get("root", "").strip("/")
        for name in spec.get("fileTune", {}):
            if not regions.accepts(spec, f"{root}/{name}" if root else name):
                f.fail(f"{recipe['id']}: fileTune names {name}, a file the recipe does not read")


def run(rebuild=None, render=False, strict=False) -> int:
    import retune
    f = Findings()
    manifest = json.loads(MANIFEST.read_text()) if MANIFEST.exists() else {"instruments": {}, "licences": {}}
    have_ffmpeg = audio.have_ffmpeg()
    reference_lufs = None
    if render:
        import previews
        reference_lufs = previews.reference_render_level()
    total = 0
    for recipe in recipes.load_all():
        check_names(recipe, f)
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
        for problem in retune.recipe_problems(table, recipe):
            f.fail(f"{rid}: {problem}")
        check_caps(rid, recipe, table, f)
        if have_ffmpeg:
            check_decoded(rid, table, f, recipe.get("soundsAt", 0))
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


def rebuild_problem(committed: dict, rebuilt: dict) -> str | None:
    """What a rebuild gives otherwise than the committed bank; None where it gives the same. The same audio is half of it:
    the rows say which note, layer, tuning and level each take plays, so they are compared first. Where a table lost takes
    without a new encode (84, `retune`) the stream still holds them, so the streams may differ while the rows agree."""
    ours, theirs = ({(z["pitch"], z["velocityTop"], z["variant"], z.get("source") or "", z["tuneCents"], z["gainDB"]) for z in t["zones"]}
                    for t in (committed, rebuilt))
    rows = [f"{pitch}/{top}/{variant} {source} {tune:+g} cents {gain:+g} dB ({'committed' if row in ours else 'rebuilt'})"
            for row in sorted(ours ^ theirs) for pitch, top, variant, source, tune, gain in (row,)]
    same_audio = rebuilt["pcmSha256"] == committed["pcmSha256"]
    heard = {(z["offset"], z["frames"]) for z in committed["zones"]}
    holds_more = committed["frames"] > sum(frames for _, frames in heard) + (len(heard) + 1) * formats.GAP_FRAMES
    if not rows and (same_audio or holds_more):
        return None
    audio_differs = f"rebuilt PCM differs (pcmSha256 {rebuilt['pcmSha256'][:12]} vs {committed['pcmSha256'][:12]})"
    return "; ".join(([] if same_audio else [audio_differs]) + ([f"{len(rows)} rows differ: {'; '.join(rows[:4])}"] if rows else []))


def rebuild_check(ids: list[str], f: Findings) -> None:
    """Rebuild from the source cache into a temporary folder: same inputs → same sha256 (`rebuild_problem`)."""
    import core
    if ids == ["all"]:
        ids = recipes.core_ids()
    drift = audio.encoder_version() != audio.PINNED_ENCODER
    with tempfile.TemporaryDirectory() as folder:
        for rid in ids:
            committed = json.loads((CORE / f"{rid}.json").read_text())
            rebuilt = core.build(recipes.load(rid), Path(folder))
            problem = rebuild_problem(committed, rebuilt)
            if problem:
                f.fail(f"{rid}: {problem}")
            elif rebuilt["pcmSha256"] != committed["pcmSha256"]:
                print(f"rebuild {rid}: the same takes (the committed stream also holds the ones its table dropped)")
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

