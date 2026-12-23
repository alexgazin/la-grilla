"""Corrections without re-encoding (84): a recipe's recorded notes (`keycenter`, or the note a folder's pattern reads off
the file name, `octaveOffset` included), per-file tuning (`fileTune`), levels (`fileGain`), excluded takes and the layers of
key-ups put into a zone table that exists already, each row by its source file. The stream is untouched, and no source
collection is needed, so the bundled banks and the packs on the server get the same numbers a full build would give them.

A row's tuning is the library's own (an SFZ program's `tune`) plus the recipe's entry for the file. In a table written
since 84 a row that plays anything else than the library's says so in `libraryCents`, so a second run adds nothing
twice. Older tables do not say it (`_says_library`): `--was COMMIT` names the commit whose recipes wrote them, and what
those recipes gave is taken off first.

A row's level is counted anew from what the table and the recipe say (`core.row_gain`), whatever the row played before.

A take the recipe leaves out goes, from the whole table (`exclude`) or from one velocity layer (`layerExclude`). A take
shorter than `formats.MIN_ZONE_SECONDS` holds no sound and goes too (`pick.sounding`), a layer that lacks notes after
that takes them from the next harder one (`layerFillDB`, `pick.fill_layers`). Where two notes of a bundled table turn
out to be one, the note keeps the recipe's number of takes (`_own_takes`). Key-ups recorded at several strengths go to
layers of their own where the recipe asks for them (`releaseLayers`, `_release_tops`).
"""
from __future__ import annotations

import json
import re
import tarfile
from pathlib import Path

import core
import formats
import pick
import recipes
import regions


def _spec(specs: list[dict], z: dict) -> dict | None:
    """The parse spec a row's file came from; None when the recipe leaves the file out now."""
    return next((s for s in specs if s["collection"] == z.get("collection") and regions.accepts(s, z.get("source") or "")), None)


def _entry(spec: dict | None, z: dict) -> float | None:
    return None if spec is None else core.file_cents(spec.get("fileTune", {}), z.get("source") or "")


def _played(z: dict) -> dict:
    return {key: value for key, value in z.items() if key != "libraryCents"}


def _built_in(z: dict, measured: float | None) -> bool:
    """Whether a row plays the measurement the build itself made (core.measured_tune)."""
    return bool(z["tuneCents"]) and measured is not None and abs(z["tuneCents"] + measured) < 0.06


def _says_library(table: dict) -> bool:
    """Whether a row without `libraryCents` plays the library's own tuning, as in every table written since 84. Those
    carry the recipe they were built or retuned from, or `libraryCents` in one row at least."""
    digest = table.get("digest", {})
    return "recipeSha256" in digest or "retuned" in digest or any("libraryCents" in z for z in table["zones"])


def library_cents(z: dict, spec: dict, says: bool, measured: float | None, given: float | None) -> float:
    """The library's own tuning of a row's file. `given` is what the recipe that wrote the table gave the file; it is
    needed only where the table does not say the library's (`_says_library`)."""
    if spec["type"] == "folder":   # files in a folder have no tuning of their own
        return float(spec.get("tune", 0))
    if says:
        return float(z.get("libraryCents", z["tuneCents"]))
    if given is not None:
        return round(z["tuneCents"] - given, 2)
    return 0.0 if _built_in(z, measured) else float(z["tuneCents"])


def _release_tops(rows: list[dict], specs: list[dict], tops: list[int] | None) -> list[int]:
    """The velocity top of every row, with the key-ups on the layers they were recorded at where the recipe keeps those
    (`releaseLayers`, `full.releaseTops`), as `pick.full_zones` lays them out. The packs' Kawai was built without the key:
    its soft and loud key-ups took turns whatever the note's strength. A key-up without a sound still counts as a
    strength of its key, so the recipe has to leave it out by name (`exclude`), or a second run would move its neighbours."""
    out = [z["velocityTop"] for z in rows]
    ups = [i for i, z in enumerate(rows) if z["kind"] == 1]
    if not ups or not any(spec.get("releaseLayers") for spec in specs):
        return out
    layer: dict[int, int] = {}
    for spec in specs:
        own = [i for i in ups if _spec(specs, rows[i]) is spec]
        layer.update(zip(own, regions.release_layers(spec, [(rows[i]["source"], rows[i]["pitch"]) for i in own])))
    found = sorted(set(layer.values()))
    top_of = dict(zip(found, tops or pick.tops_for(min(8, len(found)))))
    for i in ups:
        out[i] = top_of.get(layer[i], 127)
    return out


def _own_takes(rows: list[dict], most: int) -> list[dict]:
    """At most `most` takes per note and layer. A bundled bank lends a note its nearest dynamic where a layer was not
    recorded; when two notes of the table turn out to be the same one, a layer's own takes (files that serve fewer of
    the note's layers) stay before the lent ones, so repeated hits do not jump between dynamics."""
    serves: dict[tuple, set[int]] = {}
    slots: dict[tuple, list[dict]] = {}
    for z in rows:
        serves.setdefault((z["pitch"], z.get("source")), set()).add(z["velocityTop"])
        slots.setdefault((z["kind"], z["pitch"], z["velocityTop"]), []).append(z)
    kept = {id(z) for takes in slots.values()
            for z in sorted(takes, key=lambda z: len(serves[(z["pitch"], z.get("source"))]))[:most]}
    return [z for z in rows if id(z) in kept]


def retune_table(table: dict, recipe: dict, full: bool = False, was: dict | None = None) -> tuple[dict, list[str]]:
    """The table with its recipe's corrections, and what changed for the listener (nothing: an empty list, and the rows
    differ at most in `libraryCents`)."""
    rid = recipe["id"]
    specs = recipes.pack_specs(recipe) if full else recipes.parse_specs(recipe)
    old_specs = [] if was is None else recipes.pack_specs(was) if full else recipes.parse_specs(was)
    limit, says = formats.MIN_ZONE_SECONDS * table["rate"], _says_library(table)
    details = table.get("digest", {}).get("zones") or [None] * len(table["zones"])
    tops = sorted({z["velocityTop"] for z in table["zones"] if z["kind"] == 0})
    rows, excluded, moved, tuned = [], [], {}, 0
    for z, detail in zip(table["zones"], details):
        spec = _spec(specs, z)
        if spec is None or (z["kind"] == 0 and regions.left_out(spec.get("layerExclude"), z.get("source") or "", z["velocityTop"])):
            excluded.append(z.get("source"))
            continue
        row, detail = dict(z), None if detail is None else dict(detail)
        note = regions.stated_note(spec, z.get("source") or "")
        if note is not None and note != z["pitch"]:
            moved[z["pitch"]] = row["pitch"] = note
            if detail and detail.get("measuredCents") is not None:
                detail["measuredCents"] = round(detail["measuredCents"] + 100 * (z["pitch"] - note), 1)
        measured = detail.get("measuredCents") if detail else None
        before = measured if row["pitch"] == z["pitch"] else None   # the measurement the row's tuning was made from
        built_in = _built_in(z, before)
        entry, given = _entry(spec, z), _entry(_spec(old_specs, z), z)
        if entry is not None and was is None and not says and z["tuneCents"] and spec["type"] != "folder" and not built_in:
            raise ValueError(f"{rid}: {z.get('source')} plays {z['tuneCents']:+} cents and the table does not say whose they are "
                             f"(written before 84): name the commit whose recipes wrote it (--was)")
        library = library_cents(z, spec, says, before, given)
        if entry is not None:
            cents = library + entry
        elif full:   # a pack plays the library's tuning, or with full.autoTune what the build measured on the source
            cents = z["tuneCents"] if recipe.get("full", {}).get("autoTune") and given is None else library
        else:
            cents = z["tuneCents"] if built_in and recipe.get("autoTune", True) else core.measured_tune(library, measured, recipe)
        if abs(cents - z["tuneCents"]) >= 0.06:
            row["tuneCents"] = round(cents, 2)
            tuned += 1
        row.pop("libraryCents", None)
        if round(library, 2) != row["tuneCents"]:
            row["libraryCents"] = round(library, 2)
        trims = spec.get("layerGainDB") if z["kind"] == 0 else None
        row["gainDB"] = core.row_gain(table, recipes.file_gain(recipe, spec, z.get("source") or "", full),
                                      float(trims[tops.index(z["velocityTop"])]) if trims else 0.0)
        row.update(_detail=detail, _gain=z["gainDB"])
        rows.append(row)
    if not rows:   # an older pack still holds the instrument as another collection recorded it; the recipe is not about that one
        return table, []
    relaid = 0
    if full:   # a bundled bank holds no key-ups
        for z, top in zip(rows, _release_tops(rows, specs, recipe.get("full", {}).get("releaseTops"))):
            relaid += z["velocityTop"] != top
            z["velocityTop"] = top
    stay = pick.sounding([(z["kind"], z["pitch"], z["velocityTop"]) for z in rows], [z["frames"] < limit for z in rows])
    heard = [z for z, keep in zip(rows, stay) if keep]
    own = _own_takes(heard, int(recipe["_core"].get("rr", 1))) if moved and not full else heard
    filled = pick.fill_layers(own, recipe.get("layerFillDB"))   # the rows of `own` first, in order, then the added ones
    levelled = sum(1 for z in filled[:len(own)] if z["gainDB"] != z["_gain"])
    zones = pick.ordered(filled)
    new_details = [z.pop("_detail") for z in zones]
    for z in zones:
        del z["_gain"]
    if [_played(z) for z in zones] == [_played(z) for z in table["zones"]]:
        return dict(table, zones=zones), []
    fitted = dict(table, zones=zones, layers=sorted({z["velocityTop"] for z in zones if z["kind"] == 0}))
    digest = dict(table.get("digest", {}))
    if digest.get("zones"):
        digest["zones"] = new_details
        deviations = sorted(d["measuredCents"] for d in new_details if d and d.get("measuredCents") is not None)
        if deviations:
            digest["medianSemitoneOffset"] = round(deviations[len(deviations) // 2] / 100)
    digest["retuned"] = {"recipeSha256": recipes.sha256(rid)}
    fitted["digest"] = digest
    level = table.get("level", {})
    if moved and level.get("levelZones"):
        fitted["level"] = dict(level, levelZones=[moved.get(p, p) for p in level["levelZones"]])
    changes = []
    if tuned:
        changes.append(f"{tuned} of {len(table['zones'])} takes tuned")
    if moved:
        changes.append("recorded notes " + ", ".join(f"{a}→{b}" for a, b in sorted(moved.items())))
    if len(heard) < len(rows):
        changes.append(f"{len(rows) - len(heard)} silent takes dropped")
    if len(own) < len(heard):
        changes.append(f"{len(heard) - len(own)} lent takes dropped")
    if len(filled) > len(own):
        changes.append(f"{len(filled) - len(own)} notes filled from a harder layer")
    if relaid:
        changes.append(f"{relaid} key-ups on the layer they were recorded at")
    if levelled:
        changes.append(f"{levelled} takes at the recipe's level")
    if excluded:
        changes.append(f"{len(excluded)} excluded takes dropped")
    return fitted, changes


def recipe_problems(table: dict, recipe: dict, full: bool = False) -> list[str]:
    """Where a finished table and its recipe disagree: whatever `retune` would change in it now (a note, a tuning, a
    level, a take that should be out). `verify` and `check-packs` ask this, so a recipe that changed after the table was
    written, or a table that changed without its recipe, does not go out. What it cannot see without the library's files: the
    tuning of a take the recipe does not name (the library's own, or measured by the build), and how loud a take was recorded."""
    try:
        fitted, changes = retune_table(table, recipe, full=full)
    except ValueError as error:
        return [str(error)]
    if not changes:
        return []
    now = {(z["kind"], z["velocityTop"], z["offset"], z.get("source")): z for z in fitted["zones"]}
    examples = []
    for z in table["zones"]:
        wanted = now.get((z["kind"], z["velocityTop"], z["offset"], z.get("source")))
        if wanted is None:
            examples.append(f"{z.get('source')} should be out of layer {z['velocityTop']}")
        elif (wanted["pitch"], wanted["tuneCents"], wanted["gainDB"]) != (z["pitch"], z["tuneCents"], z["gainDB"]):
            examples.append(f"{z.get('source')} plays note {z['pitch']} at {z['tuneCents']:+g} cents and {z['gainDB']:+g} dB, "
                            f"the recipe says {wanted['pitch']} at {wanted['tuneCents']:+g} and {wanted['gainDB']:+g}")
    return [f"does not play what its recipe says ({'; '.join(changes)}): run build.py retune" + (f" [{'; '.join(examples[:3])}]" if examples else "")]


def idle_entries(recipe: dict, files: set[tuple[str | None, str | None]]) -> list[str]:
    """The corrections of a recipe that reach none of `files`, the (collection, path) of every recording its bank and its
    packs hold: a misspelt name, or an entry left behind by a take that is out. They would correct nothing, silently."""
    names = [Path(path or "").name for _, path in files]
    idle = [f"full.fileGain {pattern} answers to none of its recordings" for pattern in recipe.get("full", {}).get("fileGain", {})
            if not any(re.search(pattern, name) for name in names)]
    for spec in recipes.parse_specs(recipe) + (recipes.pack_specs(recipe) if recipe.get("full", {}).get("parse") else []):
        paths = [Path(path or "").parts for collection, path in files if collection == spec["collection"]]
        tails = {"/".join(parts[start:]) for parts in paths for start in range(len(parts))}
        idle += [f"fileTune names {name}, which is in none of its recordings" for name in spec.get("fileTune", {}) if name not in tails]
        idle += [f"{key} {pattern} answers to none of its recordings" for key in ("keycenter", "fileGain") for pattern in spec.get(key, {})
                 if not any(re.search(pattern, parts[-1]) for parts in paths if parts)]
    return idle


def _recipe_then(rid: str, was: str | None) -> dict | None:
    return recipes.load_at(was, rid) if was else None


def retune_core(ids: list[str], was: str | None = None) -> list[str]:
    """`retune_table` on the committed bundled tables; returns the instruments that changed."""
    changed = []
    for rid in ids or recipes.core_ids():
        recipe, path = recipes.load(rid), core.CORE / f"{rid}.json"
        table = json.loads(path.read_text())
        fitted, changes = retune_table(table, recipe, was=_recipe_then(rid, was))
        if fitted["zones"] == table["zones"]:
            continue
        formats.write_json(path, fitted)
        print(f"  {rid}: {'; '.join(changes) or 'the library tuning noted, plays as before'}", flush=True)
        changed.append(rid)
    return changed


def retune_packs(root: Path, pack_ids: list[str], was: str | None = None) -> list[dict]:
    """`retune_table` on every instrument of the named packs in `root` (its packs.json says which version is there); a
    pack that changes is written as its next version, audio byte for byte the same. Returns the new packs.json rows."""
    import packs
    catalog = json.loads((root / "packs.json").read_text())
    unknown = set(pack_ids) - {p["id"] for p in catalog["packs"]}
    if unknown:
        raise SystemExit(f"packs.json does not list {sorted(unknown)}")
    entries = []
    for pack in catalog["packs"]:
        if pack["id"] not in pack_ids or pack.get("kind") == "model":
            continue
        with tarfile.open(root / pack["file"]) as tar:
            members = [(m.name, tar.extractfile(m).read()) for m in tar.getmembers()]
        names = dict(members)
        manifest = json.loads(names["pack.json"])
        head_ms = manifest.get("headMs", packs.DEFAULT_HEAD_MS)
        dirty = False
        for item in manifest["instruments"]:
            table = json.loads(names[item["zonesFile"]])
            # A pack table took the recipe's entries only when it was re-mapped after it was built (`retable`).
            then = _recipe_then(item["id"], was) if table.get("digest", {}).get("retabled") else None
            if then is None and was:
                then = {"parse": [], "id": item["id"]}
            fitted, changes = retune_table(table, recipes.load(item["id"]), full=True, was=then)
            if fitted["zones"] == table["zones"]:
                continue
            if table["codec"].startswith("flac") and [z["offset"] for z in fitted["zones"]] != [z["offset"] for z in table["zones"]]:
                raise SystemExit(f"{pack['file']}: {item['id']}: a lossless table may not lose or reorder rows (its pcmSha256 covers them)")
            problems = packs.kernel_problems(fitted, head_ms)
            if problems:
                raise SystemExit(f"{pack['file']}: {item['id']}: the kernel would refuse the retuned table: {problems[0]}")
            packs._set_table(names, item, fitted)
            if changes:   # a table that only notes the library's tuning rides along, it is no reason for a new version
                print(f"  {pack['id']} {item['id']}: {'; '.join(changes)}", flush=True)
                dirty = True
        if dirty:
            entries.append(packs._write_next_version(root, pack, members, names, manifest))
    return entries
