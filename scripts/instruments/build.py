#!/usr/bin/env python3
"""La Grilla instrument pipeline (build 59). Python 3.11+ standard library plus ffmpeg/ffprobe
(and a C++17 compiler for Tools/InstrumentLab/lgs_lab.cpp, which links the app's kernel).

Commands:
  build.py fetch [ids…]                 fetch pinned collections outside the repo (sources.json)
  build.py core [ids…] [-j N]           core banks → Resources/Instruments/core/, then manifest + catalog
  build.py previews [ids…] [-j N]       4 s previews through the kernel → Resources/Instruments/previews/ (of an
                                        instrument that only a pack holds: from the pack in $LG_SOUND_PACKS)
  build.py pack [P01 …] [-j N]          full packs → $LG_SOUND_PACKS (default /home/user/sound-packs) + packs.json
  build.py manifest                     Resources/Instruments/manifest.json and LICENSES/ from the core tables
  build.py catalog                      InstrumentCatalog+Generated.swift and Instruments.strings
  build.py verify [--rebuild ids|all] [--render] [--strict]
                                        check committed outputs (no sources needed), every table against its
                                        recipe and every take against the key it stands on; --rebuild re-encodes
                                        from the source cache and compares the rows and sha256 (deterministic rebuild)
  build.py report                       size report against the caps (fails on any cap)
  build.py ci-packs [P01 …] --delete-sources
                                        CI: fetch, pack and delete sources pack by pack (14 GB runners)
  build.py collections P07              the collections a pack reads
  build.py check-packs [--dir D]        read the built packs like the installer: every sha256, every table against
                                        the kernel's rules, its recipe and the bank in the app, and every take
                                        against the key it stands on (that one listens to 16 hours of audio)
  build.py retable-packs ids… [--dir D] re-map those instruments' pack tables to their recipes (layers, tuning, levels,
                                        excluded takes; no re-encode) → each pack as its next version
  build.py retune [ids…] [--was COMMIT] put the recipes' recorded notes, per-file tuning, levels and excluded takes into
                                        the bundled tables, drop silent takes (no sources needed, no re-encode), then
                                        manifest + catalog; --was names the commit whose recipes wrote tables from
                                        before 84
  build.py retune --packs ids… [--dir D] [--was COMMIT]
                                        the same for the named packs in D → each changed pack as its next version. This
                                        and retable-packs also write the new versions into the committed
                                        Resources/Instruments/packs.json, which the app reads: commit it only with
                                        packs that go to the server

Recipes: scripts/instruments/recipes/<id>.json. Committed outputs: core banks, previews,
manifest.json, packs.json, LICENSES/, the generated catalog and strings. Source audio and full
packs are never committed.
"""
from __future__ import annotations

import argparse
import sys
import time
from concurrent.futures import ProcessPoolExecutor, as_completed
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import sources  # noqa: E402


def cmd_fetch(args) -> int:
    known = sources.load_sources()
    stamps = []
    for source_id in args.ids or list(known):
        source = known[source_id]
        print(f"fetch {source_id} @ {source['commit'][:12]} …", flush=True)
        stamp = sources.fetch(source)
        print(f"  {stamp['fileCount']} files, {stamp['bytes'] / 1e6:.1f} MB, licence {stamp['licence']} "
              f"({stamp['licenceEvidence']['file']})", flush=True)
        stamps.append(stamp)
    sources.write_lock(stamps)
    return 0


def _core_one(rid: str) -> str:
    import core
    import recipes
    started = time.time()
    table = core.build(recipes.load(rid))
    level = table["level"]
    return (f"{rid}: {len(table['zones'])} zones, layers {table['layers']}, {table['bytes'] / 1e6:.2f} MB, "
            f"level {level['measuredLUFS']} LUFS (offset {level['offsetDB']:+.2f} dB), {time.time() - started:.1f} s")


def _parallel(function, ids, jobs) -> int:
    failures = 0
    with ProcessPoolExecutor(max_workers=jobs) as pool:
        futures = {pool.submit(function, i): i for i in ids}
        for future in as_completed(futures):
            try:
                print(future.result(), flush=True)
            except Exception as error:  # noqa: BLE001
                failures += 1
                print(f"FAILED {futures[future]}: {error}", flush=True)
    return failures


def cmd_core(args) -> int:
    import core
    import recipes
    core.reference_level()
    failures = _parallel(_core_one, args.ids or recipes.core_ids(), args.jobs)
    import verify
    verify.write_manifest()
    import catalog
    catalog.generate()
    return 1 if failures else 0


def _preview_one(rid: str) -> str:
    import previews
    info = previews.render(rid)
    return f"{rid}: preview {info['bytes'] / 1e3:.0f} kB, {info['lufs']:.1f} LUFS before trim"


def cmd_previews(args) -> int:
    import recipes
    failures = _parallel(_preview_one, args.ids or [r["id"] for r in recipes.catalog_recipes()], args.jobs)
    import verify
    verify.write_manifest()
    return 1 if failures else 0


def _pack_one(code: str) -> dict:
    import packs
    entry = next(p for p in packs.plan()["packs"] if p["code"] == code or p["id"] == code)
    return packs.build_pack(entry, packs.plan()["version"], packs.packs_root())


def cmd_pack(args) -> int:
    import packs
    codes = args.ids or [p["code"] for p in packs.plan()["packs"]]
    root = packs.packs_root()
    root.mkdir(parents=True, exist_ok=True)
    built, failures = [], 0
    with ProcessPoolExecutor(max_workers=args.jobs) as pool:
        futures = {pool.submit(_pack_one, code): code for code in codes}
        for future in as_completed(futures):
            try:
                entry = future.result()
                built.append(entry)
                packs.write_catalog([entry], root)
                print(f"{entry['code']} {entry['file']}: {entry['bytes'] / 1e6:.1f} MB, install {entry['installBytes'] / 1e6:.0f} MB, "
                      f"sha256 {entry['sha256']}", flush=True)
            except Exception as error:  # noqa: BLE001
                failures += 1
                print(f"FAILED {futures[future]}: {error}", flush=True)
    import catalog
    catalog.generate()
    return 1 if failures else 0


def pack_collections(code: str) -> list[str]:
    import packs
    import recipes
    entry = next(p for p in packs.plan()["packs"] if p["code"] == code or p["id"] == code)
    found = set()
    for rid in entry["instruments"]:
        recipe = recipes.load(rid)
        specs = recipes.parse_specs(recipe) + recipes.parse_specs({"parse": recipe.get("full", {}).get("parse", [])})
        found.update(spec["collection"] for spec in specs)
    return sorted(found)


def cmd_ci_packs(args) -> int:
    """CI on a small disk: packs in an order that shares collections, each collection fetched
    when first needed and deleted as soon as no later pack needs it."""
    import shutil
    import packs
    codes = args.ids or [p["code"] for p in packs.plan()["packs"]]
    needs = {code: pack_collections(code) for code in codes}
    codes.sort(key=lambda code: (min(needs[code]), code))
    known = sources.load_sources()
    root = packs.packs_root()
    root.mkdir(parents=True, exist_ok=True)
    failures = 0
    for index, code in enumerate(codes):
        for collection in needs[code]:
            sources.fetch(known[collection])
        try:
            entry = _pack_one(code)
            packs.write_catalog([entry], root)
            print(f"{code} {entry['file']}: {entry['bytes'] / 1e6:.1f} MB, sha256 {entry['sha256']}", flush=True)
        except Exception as error:  # noqa: BLE001
            failures += 1
            print(f"FAILED {code}: {error}", flush=True)
        later = {c for other in codes[index + 1:] for c in needs[other]}
        for collection in needs[code]:
            if collection not in later and args.delete_sources:
                shutil.rmtree(sources.source_dir(known[collection]), ignore_errors=True)
    return 1 if failures else 0


def cmd_check_packs(args) -> int:
    import packs
    problems = packs.check(Path(args.dir) if args.dir else packs.packs_root())
    print("\n".join(problems) or "every pack reads, and every file matches packs.json and pack.json")
    return 1 if problems else 0


def cmd_repair_packs(args) -> int:
    import packs
    root = Path(args.dir) if args.dir else packs.packs_root()
    changed = packs.repair_packs(root)
    print("\n".join(changed) or "every table already loads in the kernel")
    problems = packs.check(root)
    print("\n".join(problems) or "every pack reads, and every file matches packs.json and pack.json")
    return 1 if problems else 0


def cmd_retable_packs(args) -> int:
    import packs
    root = Path(args.dir) if args.dir else packs.packs_root()
    changed = packs.retable_packs(root, args.ids)
    print("\n".join(changed) or "no pack holds these instruments")
    problems = packs.check(root)
    print("\n".join(problems) or "every pack reads, and every file matches packs.json and pack.json")
    return 1 if problems else 0


def cmd_retune(args) -> int:
    import retune
    if not args.packs:
        retune.retune_core(args.ids, args.was)
        cmd_manifest(args)
        return cmd_catalog(args)
    import json
    import merge_catalog
    import packs
    root = Path(args.dir) if args.dir else packs.packs_root()
    entries = retune.retune_packs(root, args.ids, args.was)
    for path in (root / "packs.json", packs.COMMITTED_CATALOG) if entries else ():
        catalog = merge_catalog.merge(json.loads(path.read_text()), entries)
        path.write_text(json.dumps(catalog, indent=1, ensure_ascii=False) + "\n")
    print("\n".join(e["file"] for e in entries) or "these packs already play what their recipes say")
    cmd_catalog(args)   # the generated catalog quotes the packs' rows and sizes
    problems = packs.check(root, hear={e["id"] for e in entries})
    print("\n".join(problems) or "every pack reads, and every file matches packs.json and pack.json")
    return 1 if problems else 0


def cmd_collections(args) -> int:
    for code in args.ids:
        print(" ".join(pack_collections(code)))
    return 0


def cmd_manifest(args) -> int:
    import verify
    verify.write_manifest()
    return 0


def cmd_catalog(args) -> int:
    import catalog
    changed = catalog.generate()
    print("\n".join(changed) or "catalog is current")
    return 0


def cmd_verify(args) -> int:
    import verify
    return verify.run(rebuild=args.rebuild, render=args.render, strict=args.strict)


def cmd_report(args) -> int:
    import verify
    return verify.report()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    for name, function in (("fetch", cmd_fetch), ("core", cmd_core), ("previews", cmd_previews), ("pack", cmd_pack)):
        command = sub.add_parser(name)
        command.add_argument("ids", nargs="*")
        command.add_argument("-j", "--jobs", type=int, default=4)
        command.set_defaults(func=function)
    ci = sub.add_parser("ci-packs", help="fetch → pack → delete sources, pack by pack (small CI disks)")
    ci.add_argument("ids", nargs="*")
    ci.add_argument("--delete-sources", action="store_true")
    ci.set_defaults(func=cmd_ci_packs)
    collections = sub.add_parser("collections", help="the collections a pack reads")
    collections.add_argument("ids", nargs="+")
    collections.set_defaults(func=cmd_collections)
    check = sub.add_parser("check-packs", help="read the built packs like the installer and check every sha256")
    check.add_argument("--dir")
    check.set_defaults(func=cmd_check_packs)
    repair = sub.add_parser("repair-packs", help="fit the tables the kernel refuses and write those packs as the next version")
    repair.add_argument("--dir")
    repair.set_defaults(func=cmd_repair_packs)
    retable = sub.add_parser("retable-packs", help="re-map the named instruments' pack tables to their recipes (no re-encode) "
                                                   "and write those packs as the next version")
    retable.add_argument("ids", nargs="+")
    retable.add_argument("--dir")
    retable.set_defaults(func=cmd_retable_packs)
    retune = sub.add_parser("retune", help="put the recipes' corrections into the bundled tables, or with --packs into packs (no re-encode)")
    retune.add_argument("ids", nargs="*", help="instruments, or with --packs the packs")
    retune.add_argument("--packs", action="store_true")
    retune.add_argument("--dir", help="the folder with the packs and their packs.json")
    retune.add_argument("--was", metavar="COMMIT", help="the commit whose recipes wrote tables from before 84")
    retune.set_defaults(func=cmd_retune)
    sub.add_parser("manifest").set_defaults(func=cmd_manifest)
    sub.add_parser("catalog").set_defaults(func=cmd_catalog)
    verify = sub.add_parser("verify")
    verify.add_argument("--rebuild", nargs="*", default=None, help="ids to rebuild from the source cache (or 'all')")
    verify.add_argument("--render", action="store_true", help="render level and clipping checks through the kernel")
    verify.add_argument("--strict", action="store_true", help="treat warnings as failures")
    verify.set_defaults(func=cmd_verify)
    sub.add_parser("report").set_defaults(func=cmd_report)
    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
