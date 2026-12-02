"""Generated catalog: InstrumentCatalog+Generated.swift and Resources/{en,ru}.lproj/Instruments.strings.

The Swift file is a plain data table (`InstrumentCatalogTable.rows`) with its own row type, so it
compiles without the hand-written catalog types; `InstrumentCatalog` (group C) maps each row to an
`InstrumentEntry`. Every value comes from a recipe, the core zone table, packs.json or
sources.json; nothing is typed by hand here. CI regenerates it and fails when it differs.
"""
from __future__ import annotations

import json
from pathlib import Path

import formats
import recipes
import sources

REPO = Path(__file__).resolve().parents[2]
SWIFT = REPO / "Packages" / "MusicDomain" / "Sources" / "MusicDomain" / "InstrumentCatalog+Generated.swift"
STRINGS = {"en": REPO / "Resources" / "en.lproj" / "Instruments.strings", "ru": REPO / "Resources" / "ru.lproj" / "Instruments.strings"}
INSTRUMENTS = REPO / "Resources" / "Instruments"


def _swift_string(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _swift_strings(values) -> str:
    return "[" + ", ".join(_swift_string(v) for v in values) + "]"


def _strings_value(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def title_key(rid: str) -> str:
    return f"instrument.{rid}"


def pad_key(rid: str, pad: int | str) -> str:
    return f"instrument.{rid}.pad.{pad}"


def rows() -> list[dict]:
    known = sources.load_sources()
    packs_path = INSTRUMENTS / "packs.json"
    pack_of = {}
    if packs_path.exists():
        for pack in json.loads(packs_path.read_text())["packs"]:
            for item in pack["instruments"]:
                pack_of[item["id"]] = (pack, item)
    out = []
    for recipe in recipes.catalog_recipes():
        rid = recipe["id"]
        table_path = INSTRUMENTS / "core" / f"{rid}.json"
        table = json.loads(table_path.read_text()) if table_path.exists() else None
        spec = recipes.parse_specs(recipe)[0]
        source = known[spec["collection"]]
        collections = sorted({s["collection"] for s in recipes.parse_specs(recipe)})
        row = {
            "id": rid, "kind": recipe["kind"], "family": recipe["family"], "tier": recipe["tier"],
            "roles": recipe.get("roles", []), "gmProgram": recipe.get("gmProgram"), "range": recipe["range"],
            "comfortable": recipe.get("comfortable"), "articulations": recipe.get("articulations", []),
            "bendPolicy": recipe.get("bendPolicy", "full"), "releaseSeconds": recipe.get("expression", {}).get("releaseSeconds", 0.3),
            "chokeGroups": recipe.get("chokeGroups"), "fallback": recipe.get("fallback", "piano"),
            "titleKey": title_key(rid), "title": recipe["names"]["en"],
            "tags": recipe.get("tags", {}).get("en", []) + recipe.get("tags", {}).get("ru", []),
            "genres": recipe.get("genres", []), "claudeVisible": recipe.get("claudeVisible", True),
            "padLabelKeys": {int(p): pad_key(rid, p) for p in recipe.get("padLabels", {})} or None,
            "preview": f"previews/{rid}.m4a",
            "source": {"collection": "+".join(collections), "url": source["homepage"], "commit": source["commit"],
                       "licence": source["licence"], "credit": recipe.get("credit") or source["credit"],
                       "creditRequired": bool(source.get("creditRequired"))},
        }
        if table:
            row["core"] = {"file": f"core/{table['file']}", "zones": f"core/{rid}.json", "sha256": table["sha256"],
                           "bytes": table["bytes"], "ramBytes": formats.ram_bytes(table), "layers": len(table["layers"]),
                           "roundRobin": 1 + max(z["variant"] for z in table["zones"]), "rate": table["rate"],
                           "zoneCount": len(table["zones"])}
        # Articulations the banks really have (badges in the browser): loops, round robins, releases.
        derived = set(row["articulations"])
        if table and any(z["loopEnd"] for z in table["zones"]):
            derived |= {"sustain", "loop"}
        if table and max(z["variant"] for z in table["zones"]) > 0:
            derived.add("roundRobin")
        if rid in pack_of and pack_of[rid][1].get("releaseZones", 0) > 0:
            derived.add("release")
        order = ["sustain", "loop", "release", "legato", "vibratoBaked", "roundRobin", "pedal"]
        row["articulations"] = [a for a in order if a in derived]
        if rid in pack_of:
            pack, item = pack_of[rid]
            row["full"] = {"packID": pack["id"], "packCode": pack["code"], "layers": item["layers"],
                           "roundRobin": item["roundRobin"], "zoneCount": item["zones"], "installBytes": item["installBytes"],
                           "releaseSamples": item.get("releaseZones", 0) > 0, "stereo": item.get("channels", 1) == 2}
        out.append(row)
    return out


def _range(values) -> str:
    return f"{values[0]}...{values[1]}"


def swift(table: list[dict]) -> str:
    lines = [
        "// Generated by scripts/instruments/build.py catalog — do not edit by hand.",
        "// Build 59 instrument table: every recorded core instrument, kit and texture. `InstrumentCatalog`",
        "// maps each row to an `InstrumentEntry`; the build-58 entries piano-v2 and steel-guitar are hand-written there.",
        "",
        "/// One generated catalog row: plain values, so this file compiles on its own.",
        "public struct InstrumentCatalogRow: Equatable, Sendable {",
        "    /// The in-IPA light bank: `Resources/Instruments/<file>` with its LGS3 zone table `<zones>`.",
        "    public struct Core: Equatable, Sendable {",
        "        public let file: String, zones: String, sha256: String",
        "        public let bytes: Int, ramBytes: Int, layers: Int, roundRobin: Int, rate: Int, zoneCount: Int",
        "    }",
        "    /// The full version in a downloadable pack (packs.json).",
        "    public struct Pack: Equatable, Sendable {",
        "        public let packID: String, packCode: String",
        "        public let layers: Int, roundRobin: Int, zoneCount: Int, installBytes: Int",
        "        public let releaseSamples: Bool, stereo: Bool",
        "    }",
        "    public struct Source: Equatable, Sendable {",
        "        public let collection: String, url: String, commit: String, licence: String, credit: String",
        "        /// True only for jRhodes3d (CC BY 4.0 samples): the app shows `credit` in its credits.",
        "        public let creditRequired: Bool",
        "    }",
        "    public let id: String",
        "    /// melodic, kit or texture.",
        "    public let kind: String",
        "    /// An `InstrumentFamily` raw value (texture rows say \"texture\").",
        "    public let family: String",
        "    /// A `BudgetTier` raw value: hero, standard, looped, kit, percussion.",
        "    public let tier: String",
        "    /// `TrackRole` raw values.",
        "    public let roles: [String]",
        "    public let gmProgram: Int?",
        "    public let range: ClosedRange<Int>",
        "    public let comfortable: ClosedRange<Int>?",
        "    /// `Articulation` raw values.",
        "    public let articulations: [String]",
        "    /// `BendPolicy` raw value: full, vibratoOnly, none.",
        "    public let bendPolicy: String",
        "    public let releaseSeconds: Double",
        "    public let chokeGroups: [[Int]]?",
        "    /// FactoryInstrument / FactorySynth / FactoryDrumKit id that plays when no bank is available.",
        "    public let fallback: String",
        "    /// Instruments.strings key, and the English title.",
        "    public let titleKey: String",
        "    public let title: String",
        "    /// English and Russian search tags.",
        "    public let tags: [String]",
        "    /// `BeatPreset.Genre` raw values.",
        "    public let genres: [String]",
        "    public let claudeVisible: Bool",
        "    /// Kits: Instruments.strings keys of the pads the kit plays (other pads keep their own sample).",
        "    public let padLabelKeys: [Int: String]?",
        "    /// `Resources/Instruments/<preview>`: a 4 s AAC clip.",
        "    public let preview: String",
        "    public let core: Core?",
        "    public let full: Pack?",
        "    public let source: Source",
        "}",
        "",
        "public enum InstrumentCatalogTable {",
        "    public static let rows: [InstrumentCatalogRow] = [",
    ]
    for row in table:
        core = row.get("core")
        full = row.get("full")
        src = row["source"]
        comfortable = _range(row["comfortable"]) if row.get("comfortable") else "nil"
        chokes = "nil" if not row.get("chokeGroups") else "[" + ", ".join("[" + ", ".join(map(str, g)) + "]" for g in row["chokeGroups"]) + "]"
        pads = "nil" if not row.get("padLabelKeys") else "[" + ", ".join(f"{k}: {_swift_string(v)}" for k, v in sorted(row["padLabelKeys"].items())) + "]"
        core_text = "nil" if not core else (
            f".init(file: {_swift_string(core['file'])}, zones: {_swift_string(core['zones'])}, sha256: {_swift_string(core['sha256'])}, "
            f"bytes: {core['bytes']}, ramBytes: {core['ramBytes']}, layers: {core['layers']}, roundRobin: {core['roundRobin']}, "
            f"rate: {core['rate']}, zoneCount: {core['zoneCount']})")
        full_text = "nil" if not full else (
            f".init(packID: {_swift_string(full['packID'])}, packCode: {_swift_string(full['packCode'])}, layers: {full['layers']}, "
            f"roundRobin: {full['roundRobin']}, zoneCount: {full['zoneCount']}, installBytes: {full['installBytes']}, "
            f"releaseSamples: {'true' if full['releaseSamples'] else 'false'}, stereo: {'true' if full['stereo'] else 'false'})")
        gm = "nil" if row.get("gmProgram") is None else str(row["gmProgram"])
        lines += [
            "        .init(",
            f"            id: {_swift_string(row['id'])}, kind: {_swift_string(row['kind'])}, family: {_swift_string(row['family'])}, "
            f"tier: {_swift_string(row['tier'])}, roles: {_swift_strings(row['roles'])}, gmProgram: {gm},",
            f"            range: {_range(row['range'])}, comfortable: {comfortable}, articulations: {_swift_strings(row['articulations'])}, "
            f"bendPolicy: {_swift_string(row['bendPolicy'])}, releaseSeconds: {row['releaseSeconds']}, chokeGroups: {chokes},",
            f"            fallback: {_swift_string(row['fallback'])}, titleKey: {_swift_string(row['titleKey'])}, title: {_swift_string(row['title'])},",
            f"            tags: {_swift_strings(row['tags'])},",
            f"            genres: {_swift_strings(row['genres'])}, claudeVisible: {'true' if row['claudeVisible'] else 'false'}, "
            f"padLabelKeys: {pads}, preview: {_swift_string(row['preview'])},",
            f"            core: {core_text},",
            f"            full: {full_text},",
            f"            source: .init(collection: {_swift_string(src['collection'])}, url: {_swift_string(src['url'])}, "
            f"commit: {_swift_string(src['commit'])}, licence: {_swift_string(src['licence'])}, credit: {_swift_string(src['credit'])}, "
            f"creditRequired: {'true' if src['creditRequired'] else 'false'})),",
        ]
    lines += ["    ]", "}", ""]
    return "\n".join(lines)


def strings(language: str) -> str:
    lines = [f"/* Generated by scripts/instruments/build.py catalog ({language}) — do not edit by hand. */", ""]
    for recipe in recipes.catalog_recipes():
        rid = recipe["id"]
        lines.append(f"\"{title_key(rid)}\" = \"{_strings_value(recipe['names'][language])}\";")
        tags = recipe.get("tags", {}).get(language, [])
        if tags:
            lines.append(f"\"{title_key(rid)}.tags\" = \"{_strings_value(', '.join(tags))}\";")
        for pad, label in sorted(recipe.get("padLabels", {}).items(), key=lambda item: int(item[0])):
            lines.append(f"\"{pad_key(rid, pad)}\" = \"{_strings_value(label[language])}\";")
    return "\n".join(lines) + "\n"


def generate(check: bool = False) -> list[str]:
    """Writes the files (or, with check, returns the ones that differ)."""
    table = rows()
    outputs = {SWIFT: swift(table), STRINGS["en"]: strings("en"), STRINGS["ru"]: strings("ru")}
    stale = []
    for path, text in outputs.items():
        current = path.read_text() if path.exists() else None
        if current != text:
            stale.append(str(path.relative_to(REPO)))
            if not check:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
    return stale
