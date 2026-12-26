"""Generated catalog: InstrumentCatalog+Generated.swift and Resources/{en,ru}.lproj/Instruments.strings.

The Swift file defines `InstrumentCatalog.generated: [InstrumentEntry]` (the step-0 contract), one
`InstrumentEntry.generated(...)` call per row with plain raw values that group C maps. Every value
comes from a recipe, the core zone table, packs.json or sources.json; nothing is typed by hand here.
CI regenerates it and fails when it differs.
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
    return f"pad.{rid}.{pad}"   # the step-0 key convention (Instruments.strings header)


def search_tags(recipe: dict) -> list[str]:
    """The recipe's EN and RU words plus its Russian name, so "скрипка" finds the violins in any app language."""
    tags = recipe.get("tags", {}).get("en", []) + recipe.get("tags", {}).get("ru", [])
    name = recipe["names"].get("ru", "").lower()
    return tags if not name or name in tags else tags + [name]


def rows() -> list[dict]:
    known = sources.load_sources()
    packs_path = INSTRUMENTS / "packs.json"
    pack_of = {}
    if packs_path.exists():
        for pack in json.loads(packs_path.read_text())["packs"]:
            for item in pack["instruments"]:
                pack_of[item["id"]] = (pack, item)
    out = []
    for recipe in recipes.load_all():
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
            "tags": search_tags(recipe),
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


# Rows of the table in one function.
PORTION = 8


def swift(table: list[dict]) -> str:
    """The step-0 contract: `InstrumentCatalog.generated: [InstrumentEntry]`, each row mapped by
    group C's `InstrumentEntry.generated(...)` (plain raw values; unknown ones never fail). The two
    build-58 ids appear only to hand their full versions to the hand-written legacy entries."""
    lines = [
        "// 59 · GENERATED by `scripts/instruments/build.py catalog` (group B); do not edit by hand.",
        "// Every core instrument, kit and texture of Resources/Instruments, the pack-only instruments, and",
        "// the full versions of the two build-58 entries (InstrumentCatalog.merge keeps the legacy entries",
        "// and takes only their `full` from here). CI checks that the committed file is current.",
        "",
        "extension InstrumentCatalog {",
        "    /// Every pipeline-built instrument, in catalog order. Ids already in `legacy` are ignored.",
        "    static let generated: [InstrumentEntry] = generatedTable()",
        "",
        "    /// Read once: optimizing this one literal took over a minute of every release build. 84: in portions, because one literal took",
        "    /// 200 KB of the 512 KB of stack a background thread has.",
        "    @_optimize(none) private static func generatedTable() -> [InstrumentEntry] {",
        "        " + " + ".join(f"table{number}()" for number in range(0, (len(table) + PORTION - 1) // PORTION)),
        "    }",
    ]
    for number, row in enumerate(table):
        if number % PORTION == 0:
            lines += (["    ] }"] if number else []) + [f"    @_optimize(none) private static func table{number // PORTION}() -> [InstrumentEntry] {{ ["]
        core = row.get("core")
        full = row.get("full")
        src = row["source"]
        comfortable = _range(row["comfortable"]) if row.get("comfortable") else "nil"
        chokes = "nil" if not row.get("chokeGroups") else "[" + ", ".join("[" + ", ".join(map(str, g)) + "]" for g in row["chokeGroups"]) + "]"
        pads = "nil" if not row.get("padLabelKeys") else "[" + ", ".join(f"{k}: {_swift_string(v)}" for k, v in sorted(row["padLabelKeys"].items())) + "]"
        core_text = "nil" if not core else (
            f"CoreAsset(folder: \"Instruments\", file: {_swift_string(core['file'])}, manifest: {_swift_string(core['zones'])}, "
            f"format: \"LGS3\", sha256: {_swift_string(core['sha256'])}, bytes: {core['bytes']}, ramBytes: {core['ramBytes']}, "
            f"layers: {core['layers']}, roundRobin: {core['roundRobin']}, rate: {core['rate']})")
        full_text = "nil" if not full else (
            f"PackRef(packID: {_swift_string(full['packID'])}, file: {_swift_string(row['id'] + '.lgs3')}, layers: {full['layers']}, "
            f"roundRobin: {full['roundRobin']}, releaseSamples: {'true' if full['releaseSamples'] else 'false'}, "
            f"installBytes: {full['installBytes']}, zoneCount: {full['zoneCount']}, stereo: {'true' if full['stereo'] else 'false'})")
        gm = "nil" if row.get("gmProgram") is None else str(row["gmProgram"])
        credit = _swift_string(src["credit"]) if src["creditRequired"] else "nil"
        lines += [
            "        .generated(",
            f"            id: {_swift_string(row['id'])}, kind: {_swift_string(row['kind'])}, family: {_swift_string(row['family'])}, "
            f"tier: {_swift_string(row['tier'])}, roles: {_swift_strings(row['roles'])}, gmProgram: {gm},",
            f"            range: {_range(row['range'])}, comfortable: {comfortable}, articulations: {_swift_strings(row['articulations'])}, "
            f"bendPolicy: {_swift_string(row['bendPolicy'])}, releaseSeconds: {float(row['releaseSeconds'])}, chokeGroups: {chokes},",
            f"            fallback: {_swift_string(row['fallback'])}, titleKey: {_swift_string(row['titleKey'])}, title: {_swift_string(row['title'])},",
            f"            tags: {_swift_strings(row['tags'])},",
            f"            genres: {_swift_strings(row['genres'])}, claudeVisible: {'true' if row['claudeVisible'] else 'false'}, padLabelKeys: {pads},",
            f"            core: {core_text},",
            f"            full: {full_text},",
            f"            source: SourceCredit(collection: {_swift_string(src['collection'])}, url: {_swift_string(src['url'])}, "
            f"version: {_swift_string(src['commit'])}, license: {_swift_string(src['licence'])}, credit: {credit})),",
        ]
    lines += ["    ] }", "}", ""]
    return "\n".join(lines)


# 65 · Settings › About › Sound sources (Features/InstrumentBrowser.swift SoundSourcesView): the screen's own words.
# Keys are the English text (Localizable.strings is frozen); collection names, titles and links stay verbatim.
SOUND_SOURCES_STRINGS = {
    "Sound sources": {"en": "Sound sources", "ru": "Источники звуков"},
    "Credits": {"en": "Credits", "ru": "Авторы"},
    "These recordings are shared under Creative Commons Attribution licences, which ask the app to credit their authors.": {
        "en": "These recordings are shared under Creative Commons Attribution licences, which ask the app to credit their authors.",
        "ru": "Эти записи распространяются по лицензиям Creative Commons Attribution, поэтому приложение указывает их авторов."},
    "Thanks": {"en": "Thanks", "ru": "Благодарности"},
    "Sounds: %@ — CC0 / public domain.": {"en": "Sounds: %@ — CC0 / public domain.", "ru": "Звуки: %@ — CC0 / public domain."},
}


def strings(language: str) -> str:
    lines = [f"/* Generated by scripts/instruments/build.py catalog ({language}) — do not edit by hand. */", ""]
    lines.append("/* 65 · Settings › About › Sound sources */")
    for key, values in SOUND_SOURCES_STRINGS.items():
        lines.append(f"\"{_strings_value(key)}\" = \"{_strings_value(values[language])}\";")
    lines.append("")
    for recipe in recipes.load_all():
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
