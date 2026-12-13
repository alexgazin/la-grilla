#!/usr/bin/env python3
"""Upload the built sound packs to the La Grilla pack server (HTTP PUT with basic auth).

Environment:
  LA_GRILLA_PACKS_URL             base URL ending in /v1/ (default: the one in formats.PACKS_BASE_URL)
  LA_GRILLA_PACKS_ADMIN_PASSWORD  the admin password (user "admin"); never printed or logged

Steps: read packs.json from the packs folder (default /home/user/sound-packs), check every pack
file against its sha256 locally, PUT each pack (skipped when the server already reports the same
sha256 through `?hash`), confirm the server's `?hash` equals the local sha256, and upload packs.json
last so clients never see a catalog that points at missing files.

Model packs (`kind: "model"`: the 60 speech models, the 61 stems model) are one file each, listed in the same
packs.json and uploaded the same way as application/octet-stream. `--add-stems-model PATH` (61, group T) copies an
exported `htdemucs-4s.lgdm` next to the packs as `stems-model-v1.lgdm` and writes its packs.json entry (sha256 and
size measured here, `minAppBuild` 61 so build 60 never offers it) before the upload.

65 · `--keep-remote`: a deploy folder may hold only the new packs. A pack listed in packs.json but not in the folder
must already be on the server with the same sha256 (checked through `?hash` before anything is uploaded); it is left
as it is. Without the flag every listed pack must be in the folder, as before.

Usage: scripts/instruments/upload_packs.py [--dir /home/user/sound-packs] [--dry-run] [--keep-remote] [--add-stems-model htdemucs-4s.lgdm]
"""
from __future__ import annotations

import argparse
import base64
import shutil
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import formats  # noqa: E402

USER = "admin"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def remote_hash(base: str, name: str) -> str | None:
    """The server's sha256 of `name`, or None when it has no such file."""
    request = urllib.request.Request(f"{base}{name}?hash", headers={"User-Agent": "la-grilla-upload/1.0"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            body = response.read(4096).decode().strip()
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise
    if body.startswith("{"):
        data = json.loads(body)
        body = str(data.get("sha256") or data.get("hash") or "")
    return body.lower() or None


def put(base: str, name: str, path: Path, auth: str, content_type: str) -> None:
    size = path.stat().st_size
    for attempt in range(4):
        with path.open("rb") as handle:
            request = urllib.request.Request(f"{base}{name}", data=handle, method="PUT", headers={
                "Authorization": auth, "Content-Type": content_type, "Content-Length": str(size),
                "User-Agent": "la-grilla-upload/1.0"})
            try:
                with urllib.request.urlopen(request, timeout=900) as response:
                    if response.status in (200, 201, 204):
                        return
                    raise RuntimeError(f"PUT {name}: HTTP {response.status}")
            except (urllib.error.URLError, RuntimeError, TimeoutError) as error:
                # Never echo the request (it carries the Authorization header); the reason only.
                reason = getattr(error, "code", None) or getattr(error, "reason", None) or type(error).__name__
                if attempt == 3:
                    raise SystemExit(f"PUT {name} failed: {reason}") from None
                print(f"  retry {name} after {reason}", flush=True)
                time.sleep(5 * (attempt + 1))


STEMS_MODEL_CREDIT = ("HTDemucs v4 (Demucs, Meta AI researchers), MIT, in our own C++ port. "
                      "Trained on MUSDB18-HQ and about 800 further songs its authors did not disclose.")


def add_stems_model(directory: Path, lgdm: Path) -> dict:
    """61 · The `stems-model` entry of packs.json (`StemsModel.defaultPack` with the real file's sha256 and size)."""
    data = lgdm.read_bytes()
    if data[:4] != b"LGDM":
        raise SystemExit(f"{lgdm}: not an .lgdm file")
    digest, size = hashlib.sha256(data).hexdigest(), len(data)
    shutil.copyfile(lgdm, directory / "stems-model-v1.lgdm")
    entry = {
        "id": "stems-model", "version": 1, "kind": "model", "title": {"en": "Stem separation", "ru": "Разделение на стемы"},
        "bytes": size, "installBytes": size, "sha256": digest, "file": "stems-model-v1.lgdm", "instruments": [],
        "licences": ["MIT"], "credits": [STEMS_MODEL_CREDIT], "minAppBuild": 61,
        "model": {"engine": "StemsDSP", "engineVersion": "1", "file": "htdemucs-4s.lgdm", "sha256": digest, "bytes": size, "languages": [],
                  "parameters": 41984456, "quantization": "f16", "licence": "MIT", "memoryBytes": 200000000},
    }
    catalog_path = directory / "packs.json"
    catalog = json.loads(catalog_path.read_text())
    catalog["packs"] = [pack for pack in catalog["packs"] if pack.get("id") != "stems-model"] + [entry]
    catalog_path.write_text(json.dumps(catalog, ensure_ascii=False, indent=1) + "\n")
    print(f"+ stems-model ({size / 1e6:.1f} MB, sha256 {digest[:16]}…) in {catalog_path}", flush=True)
    return entry


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", type=Path, default=Path(os.environ.get("LG_SOUND_PACKS", "/home/user/sound-packs")))
    parser.add_argument("--dry-run", action="store_true", help="check files and the server's hashes, upload nothing")
    parser.add_argument("--add-stems-model", type=Path, help="61: add the exported htdemucs-4s.lgdm as the stems-model entry first")
    parser.add_argument("--keep-remote", action="store_true",
                        help="65: packs listed but not in --dir must already be on the server with the same sha256")
    args = parser.parse_args(argv)
    base = os.environ.get("LA_GRILLA_PACKS_URL", formats.PACKS_BASE_URL)
    if not base.endswith("/"):
        base += "/"
    password = os.environ.get("LA_GRILLA_PACKS_ADMIN_PASSWORD")
    if not password and not args.dry_run:
        raise SystemExit("LA_GRILLA_PACKS_ADMIN_PASSWORD is not set")
    auth = "Basic " + base64.b64encode(f"{USER}:{password or ''}".encode()).decode()
    del password

    catalog_path = args.dir / "packs.json"
    if args.add_stems_model:
        add_stems_model(args.dir, args.add_stems_model)
    catalog = json.loads(catalog_path.read_text())
    packs = catalog["packs"]
    print(f"{len(packs)} packs in {catalog_path}, server {base}", flush=True)
    remote_only = set()
    for pack in packs:
        path = args.dir / pack["file"]
        if not path.exists() and args.keep_remote:
            if remote_hash(base, pack["file"]) != pack["sha256"]:
                raise SystemExit(f"{pack['file']}: not in {args.dir} and not on the server with the sha256 packs.json lists")
            remote_only.add(pack["file"])
            continue
        if not path.exists() or path.stat().st_size != pack["bytes"] or sha256(path) != pack["sha256"]:
            raise SystemExit(f"{pack['file']}: the local file does not match packs.json")
    if remote_only:
        print(f"= {len(remote_only)} listed packs are already on the server and not in {args.dir}", flush=True)
    for pack in packs:
        name, path = pack["file"], args.dir / pack["file"]
        if name in remote_only:
            continue
        if remote_hash(base, name) == pack["sha256"]:
            print(f"= {name} already on the server", flush=True)
            continue
        if args.dry_run:
            print(f"would upload {name} ({pack['bytes'] / 1e6:.1f} MB)", flush=True)
            continue
        print(f"↑ {name} ({pack['bytes'] / 1e6:.1f} MB)", flush=True)
        put(base, name, path, auth, "application/octet-stream" if pack.get("kind") == "model" else "application/x-tar")
        served = remote_hash(base, name)
        if served != pack["sha256"]:
            raise SystemExit(f"{name}: the server reports sha256 {served}, expected {pack['sha256']}")
        print(f"  ok {pack['sha256'][:16]}…", flush=True)
    local = sha256(catalog_path)
    if remote_hash(base, "packs.json") == local:
        print("= packs.json already on the server")
    elif args.dry_run:
        print("would upload packs.json last")
    else:
        put(base, "packs.json", catalog_path, auth, "application/json")
        served = remote_hash(base, "packs.json")
        if served != local:
            raise SystemExit(f"packs.json: the server reports sha256 {served}, expected {local}")
        print("↑ packs.json ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
