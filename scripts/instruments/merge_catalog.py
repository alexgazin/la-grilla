#!/usr/bin/env python3
"""65 · Merge newly built packs into the server's packs.json, for a deploy folder that holds only the new packs.

The server's catalog lists every sound pack and the model packs (speech, stems) that are not in
Resources/Instruments/packs.json, so a deploy must start from the live file, never from the committed one.
Every .tar in the folder needs an entry whose size and sha256 match the file, from the folder's packs.json (what
`build.py pack` wrote, or an earlier merge) or packs.built.json (kept from an earlier run), so a pack rebuilt after
a merge takes its new entry. Those entries are laid over the server's catalog: a pack with the same id is
replaced, a new one is added after the last sound pack (model packs stay last). Totals are recomputed over the
sound packs, as the server's are. The new packs' entries are kept as packs.built.json and the server's catalog as
packs.server.json (the rollback); packs.json becomes the merged catalog, and SHA256SUMS lists every pack file and
packs.json (`sha256sum -c SHA256SUMS`).

Reads only: the server is fetched anonymously (GET). Nothing is uploaded; upload_packs.py --keep-remote does that.

Usage: scripts/instruments/merge_catalog.py --dir /home/user/sound-build/build65 [--server-catalog saved.json]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import formats  # noqa: E402


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def server_catalog(base: str) -> dict:
    request = urllib.request.Request(f"{base}packs.json", headers={"User-Agent": "la-grilla-upload/1.0"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.loads(response.read().decode())


def merge(server: dict, built: list[dict]) -> dict:
    packs = [dict(p) for p in server["packs"]]
    for entry in built:
        index = next((i for i, p in enumerate(packs) if p["id"] == entry["id"]), None)
        if index is not None:
            packs[index] = entry
            continue
        last_sound = max((i for i, p in enumerate(packs) if p.get("kind") != "model"), default=-1)
        packs.insert(last_sound + 1, entry)
    sound = [p for p in packs if p.get("kind") != "model"]
    merged = dict(server, packs=packs)
    merged["totals"] = {"packs": len(sound), "bytes": sum(p["bytes"] for p in sound), "installBytes": sum(p["installBytes"] for p in sound)}
    return merged


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", type=Path, required=True, help="the deploy folder (new packs and the packs.json build.py wrote)")
    parser.add_argument("--server-catalog", type=Path, help="a saved copy of the server's packs.json instead of fetching it")
    args = parser.parse_args(argv)
    base = os.environ.get("LA_GRILLA_PACKS_URL", formats.PACKS_BASE_URL)
    if not base.endswith("/"):
        base += "/"
    built_path, catalog_path = args.dir / "packs.built.json", args.dir / "packs.json"
    catalogs = [json.loads(path.read_text()) for path in (catalog_path, built_path) if path.exists()]
    if not catalogs:
        raise SystemExit(f"no packs.json in {args.dir}")
    built = catalogs[0]
    hashes = {tar.name: (tar.stat().st_size, sha256(tar)) for tar in sorted(args.dir.glob("*.tar"))}
    present, seen = [], set()
    for catalog in catalogs:
        for pack in catalog["packs"]:
            if pack.get("kind") == "model" or pack["file"] in seen or pack["file"] not in hashes:
                continue
            if hashes[pack["file"]] == (pack["bytes"], pack["sha256"]):
                present.append(pack)
                seen.add(pack["file"])
    unmatched = sorted(set(hashes) - seen)
    if unmatched:
        raise SystemExit(f"no catalog entry in {args.dir} matches {', '.join(unmatched)}: rebuild it or remove it")
    if not present:
        raise SystemExit(f"no pack in {args.dir}")
    built_path.write_text(json.dumps(dict(built, packs=present, totals={"packs": len(present), "bytes": sum(p["bytes"] for p in present),
                                                                        "installBytes": sum(p["installBytes"] for p in present)}),
                                     indent=1, ensure_ascii=False) + "\n")
    server = json.loads(args.server_catalog.read_text()) if args.server_catalog else server_catalog(base)
    if server.get("format") != "LGPACKS" or server.get("baseURL") != built.get("baseURL"):
        raise SystemExit("the server's catalog is not an LGPACKS catalog for the same base URL")
    # The catalog merged onto, for a rollback (upload it as packs.json: every pack it lists is already on the server).
    (args.dir / "packs.server.json").write_text(json.dumps(server, indent=1, ensure_ascii=False) + "\n")
    merged = merge(server, present)
    catalog_path.write_text(json.dumps(merged, indent=1, ensure_ascii=False) + "\n")
    lines = [f"{sha256(args.dir / p['file'])}  {p['file']}" for p in present] + [f"{sha256(catalog_path)}  packs.json"]
    (args.dir / "SHA256SUMS").write_text("\n".join(lines) + "\n")
    kept = len(merged["packs"]) - len(present)
    print(f"packs.json: {len(merged['packs'])} entries ({len(present)} from {args.dir.name}: {', '.join(p['id'] for p in present)}; "
          f"{kept} kept from the server), sound packs {merged['totals']['bytes'] / 1e9:.2f} GB")
    print(f"SHA256SUMS: {len(lines)} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
