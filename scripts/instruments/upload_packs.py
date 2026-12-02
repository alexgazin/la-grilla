#!/usr/bin/env python3
"""Upload the built sound packs to the La Grilla pack server (HTTP PUT with basic auth).

Environment:
  LA_GRILLA_PACKS_URL             base URL ending in /v1/ (default: the one in formats.PACKS_BASE_URL)
  LA_GRILLA_PACKS_ADMIN_PASSWORD  the admin password (user "admin"); never printed or logged

Steps: read packs.json from the packs folder (default /home/user/sound-packs), check every pack
file against its sha256 locally, PUT each pack (skipped when the server already reports the same
sha256 through `?hash`), confirm the server's `?hash` equals the local sha256, and upload packs.json
last so clients never see a catalog that points at missing files.

Usage: scripts/instruments/upload_packs.py [--dir /home/user/sound-packs] [--dry-run]
"""
from __future__ import annotations

import argparse
import base64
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


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", type=Path, default=Path(os.environ.get("LG_SOUND_PACKS", "/home/user/sound-packs")))
    parser.add_argument("--dry-run", action="store_true", help="check files and the server's hashes, upload nothing")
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
    catalog = json.loads(catalog_path.read_text())
    packs = catalog["packs"]
    print(f"{len(packs)} packs in {catalog_path}, server {base}", flush=True)
    for pack in packs:
        path = args.dir / pack["file"]
        if not path.exists() or path.stat().st_size != pack["bytes"] or sha256(path) != pack["sha256"]:
            raise SystemExit(f"{pack['file']}: the local file does not match packs.json")
    for pack in packs:
        name, path = pack["file"], args.dir / pack["file"]
        if remote_hash(base, name) == pack["sha256"]:
            print(f"= {name} already on the server", flush=True)
            continue
        if args.dry_run:
            print(f"would upload {name} ({pack['bytes'] / 1e6:.1f} MB)", flush=True)
            continue
        print(f"↑ {name} ({pack['bytes'] / 1e6:.1f} MB)", flush=True)
        put(base, name, path, auth, "application/x-tar")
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
