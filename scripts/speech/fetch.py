#!/usr/bin/env python3
"""60 · Voice 2.0 (group G): fetches the speech models locked in corpus.lock.json into the cache and checks their
sha256. Model files are data (never executed); nothing is committed.

  python3 -I scripts/speech/fetch.py --cache ~/.cache/la-grilla/speech [--models ggml-base-q8_0.bin ...]
"""
import argparse
import hashlib
import json
import pathlib
import sys
import urllib.request


def sha256(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--cache', required=True, type=pathlib.Path)
    parser.add_argument('--models', nargs='*')
    args = parser.parse_args()
    lock = json.loads((pathlib.Path(__file__).resolve().parent / 'corpus.lock.json').read_text())
    folder = args.cache / 'models'
    folder.mkdir(parents=True, exist_ok=True)
    names = args.models or [lock['default']]
    for name in names:
        entry = lock['models'][name]
        target = folder / name
        if target.exists() and sha256(target) == entry['sha256']:
            print(f'{name}: cached')
            continue
        partial = target.with_suffix('.part')
        with urllib.request.urlopen(entry['url']) as response, open(partial, 'wb') as out:
            while chunk := response.read(1 << 20):
                out.write(chunk)
        if sha256(partial) != entry['sha256']:
            partial.unlink()
            raise SystemExit(f'{name}: sha256 mismatch')
        partial.rename(target)
        print(f'{name}: fetched and verified')
    return 0


if __name__ == '__main__':
    sys.exit(main())
