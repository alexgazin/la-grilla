"""ffmpeg and lgs_lab wrappers. ffmpeg/ffprobe are the only external tools; lgs_lab is built from
Tools/InstrumentLab/lgs_lab.cpp with the system C++ compiler (it links the app's GrillaKernel.cpp).
"""
from __future__ import annotations

import functools
import hashlib
import json
import os
import shutil
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
LAB_SOURCE = REPO / "Tools" / "InstrumentLab" / "lgs_lab.cpp"
DSP = REPO / "Packages" / "MusicDomain" / "Sources" / "AudioDSP"
# The ffmpeg build the committed core was encoded with. AAC output is byte-exact only with the same
# build; `verify` reports "encoder drift" (and compares decoded digests) otherwise.
PINNED_ENCODER = "ffmpeg version 6.1.1-3ubuntu5"


def encoder_version() -> str:
    first = subprocess.check_output(["ffmpeg", "-version"], text=True).splitlines()[0]
    return " ".join(first.split()[:3])


@functools.lru_cache(maxsize=1)
def lab_binary() -> Path:
    """Builds lgs_lab into a cache folder keyed by the sources' sha256 (once per change)."""
    digest = hashlib.sha256()
    # 59: the kernel streams full packs through StreamEngine.cpp (group S), so it links too.
    for path in [LAB_SOURCE, LAB_SOURCE.with_name("InstrumentMetrics.hpp"), DSP / "GrillaKernel.cpp", DSP / "MIDIHub.cpp",
                 DSP / "StreamEngine.cpp", DSP / "StreamEngine.hpp", DSP / "TakeFile.cpp", DSP / "AssetHash.cpp",
                 DSP / "HostedInstruments.cpp", DSP / "HostedInstruments.hpp", DSP / "Master2.cpp", DSP / "Master2.hpp",
                 DSP / "include" / "GrillaKernel.h", DSP / "include" / "GrillaHosted.h", DSP / "include" / "GrillaMaster2.h"]:
        digest.update(path.read_bytes())
    cache = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "la-grilla" / "lgs_lab"
    binary = cache / f"lgs_lab-{digest.hexdigest()[:16]}"
    if not binary.exists():
        cache.mkdir(parents=True, exist_ok=True)
        compiler = os.environ.get("CXX", "c++")
        temporary = f"{binary}.{os.getpid()}.tmp"
        subprocess.check_call([compiler, "-std=c++17", "-O2", "-pthread", "-I", str(DSP), "-I", str(DSP / "include"),
                               str(LAB_SOURCE), str(DSP / "GrillaKernel.cpp"), str(DSP / "MIDIHub.cpp"), str(DSP / "StreamEngine.cpp"),
                               # 60: take streaming (group K) links the take file reader and the streaming SHA-256.
                               str(DSP / "TakeFile.cpp"), str(DSP / "AssetHash.cpp"),
                               # 61: the kernel calls the hosted slots (group A) and the mastering 2.0 stage (group M).
                               str(DSP / "HostedInstruments.cpp"), str(DSP / "Master2.cpp"), "-o", temporary])
        os.replace(temporary, binary)
    return binary


def lab(*args) -> dict:
    out = subprocess.check_output([str(lab_binary()), *map(str, args)], text=True)
    return json.loads(out.strip().splitlines()[-1])


def decode(source: Path, target: Path, rate: int, channels: int, start: int = 0, end: int = 0,
           max_seconds: float | None = None, af: str | None = None) -> None:
    """Source file → raw s16le at `rate`/`channels`. start/end are frames at the source rate
    (SFZ offset/end); max_seconds limits the decoded length after the start."""
    filters = []
    if start or end:
        trim = f"atrim=start_sample={start}" + (f":end_sample={end}" if end else "")
        filters.append(trim)
        filters.append("asetpts=PTS-STARTPTS")
    if af:   # 73: a recipe's own processing of the source (an amp and a cabinet baked into a clean guitar)
        filters.append(af)
    cmd = ["ffmpeg", "-v", "error", "-nostdin", "-i", str(source)]
    if filters:
        cmd += ["-af", ",".join(filters)]
    if max_seconds:
        cmd += ["-t", f"{max_seconds:.3f}"]
    cmd += ["-ac", str(channels), "-ar", str(rate), "-f", "s16le", "-y", str(target)]
    subprocess.check_call(cmd)


def decode_stack(base: Path, stack: list[dict], target: Path, rate: int, channels: int, max_seconds: float | None = None) -> None:
    """Several microphones of one hit, mixed: each file trimmed (SFZ offset/end), resampled, panned
    (SFZ pan −100…100, balance law) and gained, then summed without normalization."""
    cmd = ["ffmpeg", "-v", "error", "-nostdin"]
    for item in stack:
        cmd += ["-i", str(base / item["file"])]
    parts = []
    for index, item in enumerate(stack):
        chain = []
        if item.get("offset") or item.get("end"):
            chain.append(f"atrim=start_sample={item.get('offset', 0)}" + (f":end_sample={item['end']}" if item.get("end") else ""))
            chain.append("asetpts=PTS-STARTPTS")
        chain.append(f"aresample={rate}")
        if channels == 2:
            chain.append("aformat=channel_layouts=stereo")
            pan = max(-1.0, min(1.0, float(item.get("pan", 0)) / 100))
            left, right = min(1.0, 1 - pan), min(1.0, 1 + pan)
            chain.append(f"pan=stereo|c0={left:.4f}*c0|c1={right:.4f}*c1")
        else:
            chain.append("aformat=channel_layouts=mono")
        chain.append(f"volume={float(item.get('gainDB', 0)):.3f}dB")
        parts.append(f"[{index}:a]{','.join(chain)}[a{index}]")
    inputs = "".join(f"[a{i}]" for i in range(len(stack)))
    graph = ";".join(parts) + f";{inputs}amix=inputs={len(stack)}:normalize=0:duration=longest[out]"
    cmd += ["-filter_complex", graph, "-map", "[out]"]
    if max_seconds:
        cmd += ["-t", f"{max_seconds:.3f}"]
    cmd += ["-ac", str(channels), "-ar", str(rate), "-f", "s16le", "-y", str(target)]
    subprocess.check_call(cmd)


def probe(source: Path) -> dict:
    out = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries",
                                   "stream=sample_rate,channels,duration_ts,duration", "-of", "json", str(source)], text=True)
    stream = json.loads(out)["streams"][0]
    return {"rate": int(stream["sample_rate"]), "channels": int(stream["channels"]),
            "seconds": float(stream.get("duration") or 0)}


def encode_aac(raw: Path, target: Path, rate: int, channels: int, bitrate: str) -> int:
    """s16le → AAC-LC .m4a with bit-exact flags; returns the encoder priming in frames."""
    subprocess.check_call(["ffmpeg", "-v", "error", "-nostdin", "-y", "-f", "s16le", "-ar", str(rate), "-ac", str(channels),
                           "-i", str(raw), "-c:a", "aac", "-b:a", bitrate, "-map_metadata", "-1", "-fflags", "+bitexact",
                           "-flags:a", "+bitexact", "-movflags", "+faststart", str(target)])
    packets = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "a", "-show_entries", "packet=pts",
                                       "-of", "csv=p=0", "-read_intervals", "%+#1", str(target)], text=True).split()
    return max(0, -int(packets[0].strip(","))) if packets else 0


def encode_flac(raw: Path, target: Path, rate: int, channels: int) -> None:
    """s16le → 16-bit FLAC (65: lossless packs). No metadata, bit-exact flags; the kernel decodes it at install
    (PackDecode.cpp lg_pack_decode, dr_flac) and the PCM must hash to the table's pcmSha256 exactly."""
    subprocess.check_call(["ffmpeg", "-v", "error", "-nostdin", "-y", "-f", "s16le", "-ar", str(rate), "-ac", str(channels),
                           "-i", str(raw), "-c:a", "flac", "-sample_fmt", "s16", "-compression_level", "8", "-map_metadata", "-1",
                           "-fflags", "+bitexact", "-flags:a", "+bitexact", str(target)])


def flac_pcm_sha256(source: Path) -> tuple[str, int]:
    """SHA-256 and byte count of a FLAC's s16le PCM as stored (no resampling or remixing), streamed from ffmpeg
    without a temporary file: the lossless round-trip check."""
    digest, count = hashlib.sha256(), 0
    with subprocess.Popen(["ffmpeg", "-v", "error", "-nostdin", "-i", str(source), "-f", "s16le", "-"], stdout=subprocess.PIPE) as proc:
        for block in iter(lambda: proc.stdout.read(1 << 20), b""):
            digest.update(block)
            count += len(block)
    if proc.returncode:
        raise subprocess.CalledProcessError(proc.returncode, "ffmpeg")
    return digest.hexdigest(), count


def decode_m4a(source: Path, target: Path, rate: int, channels: int) -> None:
    """ffmpeg honours the edit list (drops the priming), as AudioToolbox does on the iPhone."""
    subprocess.check_call(["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(source), "-f", "s16le", "-ac", str(channels),
                           "-ar", str(rate), str(target)])


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def have_ffmpeg() -> bool:
    return shutil.which("ffmpeg") is not None and shutil.which("ffprobe") is not None
