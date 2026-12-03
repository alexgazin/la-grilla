#!/usr/bin/env python3
"""61 · Exports the official demucs `htdemucs` checkpoint to `.lgdm` (group S, architect A1.5).

Runs outside the repository with the pinned reference environment (scripts/stems/README.md):

    ~/.cache/la-grilla/stems/venv/bin/python -I scripts/stems/export_htdemucs.py \
        --checkpoint ~/.cache/la-grilla/stems/download/955717e8-8726e21a.th \
        --out ~/.cache/la-grilla/stems/htdemucs-4s.lgdm

The checkpoint stores its weights as f16; they are written unchanged (bit-exact), in the checkpoint's own
order, with the model configuration as JSON in the header. Prints the size and the SHA-256 of the file.
"""
import argparse
import hashlib
import os
import sys
from fractions import Fraction

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lgdm  # noqa: E402

CHECKPOINT_SHA256 = "8726e21a993978c7ba086d3872e7608d7d5bfca646ca4aca459ffda844faa8b4"

# Flags the C++ port implements. Anything else is refused here, before a file is written.
SUPPORTED = {
    "audio_channels": [2], "cac": [True], "wiener_iters": [0], "end_iters": [0], "rewrite": [True],
    "multi_freqs": [[], None], "t_emb": ["sin"], "t_norm_in": [True], "t_norm_in_group": [False],
    "t_group_norm": [False], "t_norm_first": [True], "t_sparse_self_attn": [False],
    "t_sparse_cross_attn": [False], "t_sin_random_shift": [0], "channels_time": [None],
}


def config_from_kwargs(kwargs, parameters, checkpoint=None):
    for key, allowed in SUPPORTED.items():
        if key in kwargs and kwargs[key] not in allowed:
            raise SystemExit(f"unsupported {key} = {kwargs[key]!r}")
    segment = Fraction(kwargs["segment"])
    config = {
        "sources": list(kwargs["sources"]),
        "audio_channels": kwargs.get("audio_channels", 2),
        "samplerate": kwargs.get("samplerate", 44100),
        "segment_frames": int(segment * kwargs.get("samplerate", 44100)),
        "nfft": kwargs.get("nfft", 4096),
        "depth": kwargs.get("depth", 4),
        "channels": kwargs.get("channels", 48),
        "growth": kwargs.get("growth", 2),
        "kernel_size": kwargs.get("kernel_size", 8),
        "stride": kwargs.get("stride", 4),
        "time_stride": kwargs.get("time_stride", 2),
        "context": kwargs.get("context", 1),
        "context_enc": kwargs.get("context_enc", 0),
        "norm_starts": kwargs.get("norm_starts", 4),
        "norm_groups": kwargs.get("norm_groups", 4),
        "freq_emb": float(kwargs.get("freq_emb", 0.2)),
        "emb_scale": float(kwargs.get("emb_scale", 10)),
        "dconv_mode": kwargs.get("dconv_mode", 1),
        "dconv_depth": kwargs.get("dconv_depth", 2),
        "dconv_comp": kwargs.get("dconv_comp", 8),
        "bottom_channels": kwargs.get("bottom_channels", 0),
        "t_layers": kwargs.get("t_layers", 5),
        "t_heads": kwargs.get("t_heads", 8),
        "t_hidden_scale": float(kwargs.get("t_hidden_scale", 4.0)),
        "t_max_period": float(kwargs.get("t_max_period", 10000.0)),
        "t_weight_pos_embed": float(kwargs.get("t_weight_pos_embed", 1.0)),
        "t_norm_out": bool(kwargs.get("t_norm_out", True)),
        "t_layer_scale": bool(kwargs.get("t_layer_scale", True)),
        "t_gelu": bool(kwargs.get("t_gelu", True)),
        "t_cross_first": bool(kwargs.get("t_cross_first", False)),
        "t_emb": kwargs.get("t_emb", "sin"),
        "cac": True,
        "rewrite": True,
        "parameters": int(parameters),
        "demucs": "4.0.1",
    }
    if checkpoint:
        config["checkpoint_sha256"] = checkpoint
    return config


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--checkpoint", required=True)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    with open(args.checkpoint, "rb") as handle:
        digest = hashlib.sha256(handle.read()).hexdigest()
    if digest != CHECKPOINT_SHA256:
        raise SystemExit(f"checkpoint sha256 {digest} is not the pinned htdemucs release")
    import torch  # the pinned CPU build (README)

    package = torch.load(args.checkpoint, map_location="cpu", weights_only=False)
    if package["klass"].__name__ != "HTDemucs":
        raise SystemExit("not an HTDemucs checkpoint")
    state = package["state"]
    tensors = []
    parameters = 0
    for name, value in state.items():
        array = value.detach().cpu().numpy()
        if array.dtype.name not in ("float16", "float32"):
            raise SystemExit(f"{name}: unexpected dtype {array.dtype}")
        parameters += array.size
        tensors.append((name, array))
    config = config_from_kwargs(package["kwargs"], parameters, digest)
    payload = lgdm.write(args.out, "htdemucs", config, tensors)
    with open(args.out, "rb") as handle:
        file_digest = hashlib.sha256(handle.read()).hexdigest()
    print(f"wrote {args.out}: {os.path.getsize(args.out)} bytes, {len(tensors)} tensors, {parameters} parameters")
    print(f"payload sha256 {payload}")
    print(f"file sha256 {file_digest}")


if __name__ == "__main__":
    main()
