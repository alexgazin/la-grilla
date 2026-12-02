#!/usr/bin/env python3
"""61 · Fetches the pinned htdemucs checkpoint into the stems cache (group S). Standard library only.

    python3 -I scripts/stems/fetch.py --cache ~/.cache/la-grilla/stems

Downloads https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/955717e8-8726e21a.th (demucs 4.0.1's `htdemucs`)
to <cache>/download/ unless it is already there, and refuses a file whose sha256 is not the pinned one.
"""
import argparse
import hashlib
import os
import urllib.request

URL = "https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/955717e8-8726e21a.th"
SHA256 = "8726e21a993978c7ba086d3872e7608d7d5bfca646ca4aca459ffda844faa8b4"
BYTES = 84141911


def digest(path):
    hash = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            hash.update(block)
    return hash.hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cache", required=True)
    args = parser.parse_args()
    folder = os.path.join(os.path.expanduser(args.cache), "download")
    os.makedirs(folder, exist_ok=True)
    target = os.path.join(folder, os.path.basename(URL))
    if os.path.exists(target) and digest(target) == SHA256:
        print(f"{target}: cached")
        return
    partial = target + ".partial"
    with urllib.request.urlopen(URL, timeout=120) as response, open(partial, "wb") as handle:
        while True:
            block = response.read(1 << 20)
            if not block:
                break
            handle.write(block)
    found = digest(partial)
    if found != SHA256 or os.path.getsize(partial) != BYTES:
        os.remove(partial)
        raise SystemExit(f"{URL}: sha256 {found} is not the pinned {SHA256}")
    os.replace(partial, target)
    print(f"{target}: downloaded, sha256 verified")


if __name__ == "__main__":
    main()
