#!/usr/bin/env python3
"""61 · PyTorch side of the stems parity gate (group S, architect A1.6 day 7, B2 `stems_parity_test`).

    ~/.cache/la-grilla/stems/venv/bin/python -I scripts/stems/parity.py --checkpoint <htdemucs .th> \
        --clips ~/.cache/la-grilla/stems/parity [--jobs 2]

For every clip directory made by `StemsLab mix` (mix.f32 = planar stereo float32 at 44.1 kHz) it separates the mix
with demucs 4.0.1 exactly as separate.py does with shifts = 0 and overlap = 0.25, and writes ref.f32
([4 stems × 2][frames]) and ref.json (the normalisation, the versions, the time). A clip whose ref.json records the
same mix sha256 is skipped. Tests/stems_parity_test.cpp then runs the C++ port on the same mixes and compares.
"""
import argparse
import hashlib
import json
import os
import sys
import time
from concurrent.futures import ProcessPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


def separate_clip(args):
    checkpoint, clip = args
    os.environ.setdefault("OMP_NUM_THREADS", "1")
    import numpy as np
    import torch
    import reference

    torch.set_num_threads(1)
    mix_path = os.path.join(clip, "mix.f32")
    with open(mix_path, "rb") as handle:
        blob = handle.read()
    digest = hashlib.sha256(blob).hexdigest()
    stamp = os.path.join(clip, "ref.json")
    if os.path.exists(stamp) and os.path.exists(os.path.join(clip, "ref.f32")):
        with open(stamp) as handle:
            if json.load(handle).get("mix_sha256") == digest:
                return f"{clip}: cached"
    mix = np.frombuffer(blob, dtype="<f4").reshape(2, -1)
    model = reference.load_htdemucs(checkpoint)
    started = time.time()
    sources, mean, std = reference.separate(model, mix)
    elapsed = time.time() - started
    sources.astype("<f4").tofile(os.path.join(clip, "ref.f32"))
    import demucs

    with open(stamp, "w") as handle:
        json.dump({"mix_sha256": digest, "mean": float(mean), "std": float(std), "seconds": elapsed, "frames": mix.shape[1],
                   "torch": torch.__version__, "demucs": demucs.__version__, "checkpoint_sha256": reference.CHECKPOINT_SHA256}, handle, indent=1)
    return f"{clip}: {elapsed:.0f} s"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--checkpoint", required=True)
    parser.add_argument("--clips", required=True)
    parser.add_argument("--jobs", type=int, default=1)
    args = parser.parse_args()
    clips = sorted(os.path.join(args.clips, name) for name in os.listdir(args.clips)
                   if os.path.exists(os.path.join(args.clips, name, "mix.f32")))
    if not clips:
        raise SystemExit(f"no clips in {args.clips} (run StemsLab mix first)")
    with ProcessPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        for line in pool.map(separate_clip, [(args.checkpoint, clip) for clip in clips]):
            print(line, flush=True)


if __name__ == "__main__":
    main()
