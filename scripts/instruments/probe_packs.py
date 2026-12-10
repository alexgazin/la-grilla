#!/usr/bin/env python3
"""Before/after report of full packs through the app's own install and playback code (build 65).

    python3 scripts/instruments/probe_packs.py PACK.tar [PACK.tar …] [--ids a,b] [--json out.json]

For every instrument of every pack: its layout (rate, channels, zones, layers, round robins, release zones,
download and install bytes) and a run of Tools/InstrumentLab/pack_probe.cpp, which installs it with the
kernel's own `lg_pack_decode` (an AAC pack is decoded by ffmpeg and re-encoded to FLAC first, so old and new
packs go through one path), measures the stream's stereo width (side/mid energy, L/R correlation), then loads
it with `lg_pack_load` and renders a phrase and a velocity sweep through the kernel's offline streaming
renderer (loudness, peak, the render's own side/mid, stream underruns). Prints a Markdown table.
Nothing here is written to the repository; work files go to a temporary folder that is removed.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE))

import recipes  # noqa: E402

DSP = REPO / "Packages" / "MusicDomain" / "Sources" / "AudioDSP"
LAB = REPO / "Tools" / "InstrumentLab"
PROBE_SOURCE = LAB / "pack_probe.cpp"
LINKED = ["GrillaKernel.cpp", "MIDIHub.cpp", "StreamEngine.cpp", "PackDecode.cpp", "TakeFile.cpp", "AssetHash.cpp",
          "HostedInstruments.cpp", "Master2.cpp"]


def probe_binary() -> Path:
    """Builds pack_probe into a cache folder keyed by its sources' sha256 (as audio.lab_binary)."""
    digest = hashlib.sha256()
    inputs = [PROBE_SOURCE, LAB / "InstrumentMetrics.hpp"] + [DSP / name for name in LINKED] + sorted((DSP / "include").glob("*.h")) + \
        sorted(DSP.glob("*.hpp"))
    for path in inputs:
        digest.update(path.read_bytes())
    cache = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "la-grilla" / "pack_probe"
    binary = cache / f"pack_probe-{digest.hexdigest()[:16]}"
    if not binary.exists():
        cache.mkdir(parents=True, exist_ok=True)
        temporary = f"{binary}.{os.getpid()}.tmp"
        subprocess.check_call([os.environ.get("CXX", "c++"), "-std=c++17", "-O2", "-pthread", "-I", str(DSP), "-I", str(DSP / "include"),
                               "-I", str(LAB), str(PROBE_SOURCE), *[str(DSP / name) for name in LINKED], "-o", temporary])
        os.replace(temporary, binary)
    return binary


def probe_pitch(rid: str) -> int:
    try:
        recipe = recipes.load(rid)
    except FileNotFoundError:
        return 60
    lo, hi = recipe.get("comfortable") or recipe["range"]
    return max(lo + 12, min(hi - 12, (lo + hi) // 2)) if hi - lo > 24 else (lo + hi) // 2


def probe_pack(path: Path, only: set[str] | None) -> list[dict]:
    rows = []
    with tarfile.open(path) as tar, tempfile.TemporaryDirectory(prefix="lg-probe-") as folder:
        work = Path(folder)
        manifest = json.load(tar.extractfile("pack.json"))
        for item in manifest["instruments"]:
            if only and item["id"] not in only:
                continue
            table_bytes = tar.extractfile(item["zonesFile"]).read()
            table = json.loads(table_bytes)
            zones_path = work / "zones.json"
            zones_path.write_bytes(table_bytes)
            audio_path = work / item["file"]
            audio_path.write_bytes(tar.extractfile(item["file"]).read())
            if audio_path.suffix != ".flac":   # AAC: decoded as the iPhone would (edit list honoured), then FLAC
                flac = work / "decoded.flac"
                subprocess.check_call(["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(audio_path), "-ac", str(table["channels"]),
                                       "-ar", str(table["rate"]), "-c:a", "flac", "-sample_fmt", "s16", str(flac)])
                audio_path.unlink()
                audio_path = flac
            notes = [z for z in table["zones"] if z["kind"] == 0]
            result = json.loads(subprocess.check_output([str(probe_binary()), str(audio_path), str(zones_path), str(work / "cache.lgs3"),
                                                         str(probe_pitch(item["id"]))], text=True).strip().splitlines()[-1])
            for name in ("cache.lgs3", audio_path.name):
                (work / name).unlink(missing_ok=True)
            if "error" in result:
                raise SystemExit(f"{path.name} {item['id']}: {result['error']}")
            if item.get("pcmSha256") and result["pcmSha256"] != item["pcmSha256"]:
                raise SystemExit(f"{path.name} {item['id']}: installed PCM {result['pcmSha256']} differs from pack.json {item['pcmSha256']}")
            sweep = [v["lufs"] for v in result["velocity"]]
            rows.append({
                "pack": path.name, "id": item["id"], "codec": table.get("codec", ""), "rate": table["rate"], "channels": table["channels"],
                "zones": len(table["zones"]), "layers": len(table["layers"]), "roundRobin": 1 + max((z["variant"] for z in notes), default=0),
                "pitches": len({z["pitch"] for z in notes}), "releaseZones": sum(1 for z in table["zones"] if z["kind"] == 1),
                "downloadBytes": item["downloadBytes"], "installBytes": item["installBytes"],
                "streamSideDB": result["streamSideDB"], "streamCorrelation": result["streamCorrelation"],
                "renderLufs": result["renderLufs"], "renderPeakDB": result["renderPeakDB"], "renderSideDB": result["renderSideDB"],
                "velocityRangeDB": round(sweep[-1] - sweep[0], 1), "velocityLufs": sweep, "underruns": result["underruns"],
                "lossless": bool(item.get("pcmSha256")),
            })
            print(f"  {path.name} {item['id']}: {rows[-1]['zones']} zones, side/mid {rows[-1]['streamSideDB']:.1f} dB, "
                  f"render {rows[-1]['renderLufs']:.1f} LUFS", flush=True)
    return rows


def markdown(rows: list[dict]) -> str:
    lines = ["| instrument | pack | codec | rate | ch | zones | pitches | layers | RR | release | download MB | install MB | "
             "side/mid dB | L/R corr | render LUFS | peak dB | vel 16→127 dB |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in rows:
        side = "mono" if r["channels"] == 1 else f"{r['streamSideDB']:.1f}"
        corr = "–" if r["channels"] == 1 else f"{r['streamCorrelation']:.2f}"
        lines.append(f"| {r['id']} | {r['pack']} | {r['codec']} | {r['rate']} | {r['channels']} | {r['zones']} | {r['pitches']} | {r['layers']} | "
                     f"{r['roundRobin']} | {r['releaseZones']} | {r['downloadBytes'] / 1e6:.1f} | {r['installBytes'] / 1e6:.0f} | {side} | {corr} | "
                     f"{r['renderLufs']:.1f} | {r['renderPeakDB']:.1f} | {r['velocityRangeDB']:.1f} |")
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("packs", nargs="+", type=Path)
    parser.add_argument("--ids", help="comma-separated instrument ids (default: every instrument of each pack)")
    parser.add_argument("--json", type=Path, help="also write the rows as JSON here")
    args = parser.parse_args()
    only = set(args.ids.split(",")) if args.ids else None
    rows = []
    for path in args.packs:
        rows += probe_pack(path, only)
    print(markdown(rows))
    if args.json:
        args.json.write_text(json.dumps(rows, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
