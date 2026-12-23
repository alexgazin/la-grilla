"""80 · Recordings from research data sets: fetching a few files out of a large Zenodo archive, and the processing that turns
them into samples (`kind: "zenodo"` and `kind: "derived"` in sources.json; `sources.fetch` calls this module).

zenodo   {"record": 4327350, "files": "\\.wav$"} takes files of a record; {"record": …, "zip": "x.zip", "members": "regex"}
         takes members of a zip through HTTP ranges (EG-IPT is 24 GB, we need 0.4), {"inner": "a/b.zip"} looks inside a
         zip stored in the zip. Zenodo's MD5 or the zip's CRC-32 is checked for every file.
derived  {"from": ["id"…], "derive": "name"}: `DERIVATIONS[name]` writes FLACs from the parents' files. Deterministic
         (numpy + ffmpeg's FLAC encoder); the licence is the parents'.
"""
from __future__ import annotations

import csv
import hashlib
import io
import json
import re
import struct
import subprocess
import time
import urllib.request
import zipfile
import zlib
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor
from pathlib import Path

API = "https://zenodo.org/api/records/"


# MARK: Zenodo

def _get(url: str, first: int | None = None, last: int | None = None) -> bytes:
    headers = {"User-Agent": "sample-pipeline"}
    if first is not None:
        headers["Range"] = f"bytes={first}-{last}"
    error: Exception | None = None
    for attempt in range(6):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=90) as response:
                data = response.read()
                if first is None or (response.status == 206 and len(data) == last - first + 1):
                    return data
                error = OSError(f"short answer ({response.status}, {len(data)} bytes)")
        except OSError as problem:
            error = problem
        time.sleep(1 + 2 * attempt)
    raise SystemExit(f"{url}: {error}")


class _Remote(io.RawIOBase):
    """A window [start, start + size) of a remote file, seekable, read in 1 MB blocks."""

    def __init__(self, url: str, size: int, start: int = 0):
        self.url, self.size, self.start, self.at, self.blocks = url, size, start, 0, {}

    def readable(self): return True
    def seekable(self): return True
    def tell(self): return self.at

    def seek(self, offset, whence=0):
        self.at = offset + (0 if whence == 0 else self.at if whence == 1 else self.size)
        return self.at

    def readinto(self, buffer):
        count = min(len(buffer), self.size - self.at)
        if count <= 0:
            return 0
        index = self.at >> 20
        if index not in self.blocks:
            if len(self.blocks) > 32:
                self.blocks.pop(next(iter(self.blocks)))
            low = index << 20
            self.blocks[index] = _get(self.url, self.start + low, self.start + min(self.size, low + (1 << 20)) - 1)
        inside = self.at - (index << 20)
        data = self.blocks[index][inside: inside + count]
        buffer[: len(data)] = data
        self.at += len(data)
        return len(data)


def _data_start(url: str, base: int, info: zipfile.ZipInfo) -> int:
    name, extra = struct.unpack("<HH", _get(url, base + info.header_offset + 26, base + info.header_offset + 29))
    return base + info.header_offset + 30 + name + extra


def fetch_zenodo(source: dict, partial: Path) -> None:
    record = json.loads(_get(f"{API}{source['record']}"))
    licence = (record["metadata"].get("license") or {}).get("id", "")
    expected = {"CC-BY-4.0": "cc-by-4.0", "CC0-1.0": "cc-zero"}[source["licence"]]
    if licence != expected:
        raise SystemExit(f"{source['id']}: the record's licence is {licence}, not {expected}")
    partial.mkdir(parents=True)
    files = {item["key"]: item for item in record["files"]}
    if "zip" not in source:
        wanted = [item for key, item in sorted(files.items()) if re.search(source["files"], key)]

        def take(item):
            data = _get(item["links"]["self"])
            if hashlib.md5(data).hexdigest() != item["checksum"].split(":")[1]:
                raise SystemExit(f"{source['id']}: {item['key']} does not match its checksum")
            (partial / Path(item["key"]).name).write_bytes(data)
        with ThreadPoolExecutor(8) as pool:
            list(pool.map(take, wanted))
        count = len(wanted)
    else:
        url, size, base = files[source["zip"]]["links"]["self"], files[source["zip"]]["size"], 0
        archive = zipfile.ZipFile(io.BufferedReader(_Remote(url, size), 1 << 16))
        extra = [info for info in archive.infolist() if source.get("also") and re.search(source["also"], info.filename)]
        jobs = [(0, info) for info in extra]
        if source.get("inner"):
            stored = archive.getinfo(source["inner"])
            if stored.compress_type != zipfile.ZIP_STORED:
                raise SystemExit(f"{source['id']}: {source['inner']} is compressed")
            base = _data_start(url, 0, stored)
            archive = zipfile.ZipFile(io.BufferedReader(_Remote(url, stored.file_size, base), 1 << 16))
        jobs += [(base, info) for info in archive.infolist() if not info.is_dir() and "__MACOSX" not in info.filename and re.search(source["members"], info.filename)]

        def take(job):
            at, info = job
            start = _data_start(url, at, info)
            raw = _get(url, start, start + info.compress_size - 1)
            data = raw if info.compress_type == zipfile.ZIP_STORED else zlib.decompress(raw, -15)
            if len(data) != info.file_size or zlib.crc32(data) != info.CRC:
                raise SystemExit(f"{source['id']}: {info.filename} is damaged")
            (partial / Path(info.filename).name).write_bytes(data)
        with ThreadPoolExecutor(8) as pool:
            list(pool.map(take, jobs))
        count = len(jobs)
    if not count:
        raise SystemExit(f"{source['id']}: nothing matched")
    meta = record["metadata"]
    (partial / "LICENSE-source.txt").write_text(
        f"{meta['title']}\n{', '.join(c['name'] for c in meta['creators'])}\ndoi:{record.get('doi')}\n"
        f"Licence of the Zenodo record {source['record']}: {licence}\n")


# MARK: Processing

def _numpy():
    import numpy
    return numpy


def load(path: Path, rate: int = 48_000):
    np = _numpy()
    raw = subprocess.check_output(["ffmpeg", "-v", "error", "-nostdin", "-i", str(path), "-ac", "1", "-ar", str(rate), "-f", "f32le", "-"])
    return np.frombuffer(raw, np.float32).astype(np.float64)


def save(path: Path, x, rate: int = 48_000) -> None:
    np = _numpy()
    data = np.round(np.clip(x, -1, 1) * 32767).astype("<i2").tobytes()
    subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-f", "s16le", "-ar", str(rate), "-ac", "1", "-i", "-", "-c:a", "flac",
                    "-compression_level", "8", "-fflags", "+bitexact", "-flags:a", "+bitexact", "-map_metadata", "-1", "-y", str(path)], input=data, check=True)


def cents_off(x, midi: int, start: float = 0.1, seconds: float = 1.3, partials: int = 4) -> float:
    """How far a recorded note is from its equal-tempered pitch: its first partials, weighted by their level."""
    np = _numpy()
    f = 440 * 2 ** ((midi - 69) / 12)
    a = x[int(start * 48_000): int((start + seconds) * 48_000)]
    spectrum = np.abs(np.fft.rfft(a * np.hanning(len(a)), 1 << 19))
    hz = np.fft.rfftfreq(1 << 19, 1 / 48_000)
    total = weight = 0.0
    for h in range(1, partials + 1):
        band = np.flatnonzero((hz > f * h * 2 ** (-0.6 / 12)) & (hz < f * h * 2 ** (0.6 / 12)))
        if len(band):
            top = band[np.argmax(spectrum[band])]
            total += 1200 * np.log2(hz[top] / (f * h)) * spectrum[top]
            weight += spectrum[top]
    return float(total / weight)


def onset(x, share: float = 0.06) -> int:
    np = _numpy()
    return int(np.argmax(np.abs(x) > share * np.abs(x).max()))


def fade(x, out: float, into: float = 0.001):
    np = _numpy()
    x = x.copy()
    a, b = int(into * 48_000), min(len(x), int(out * 48_000))
    x[:a] *= np.linspace(0, 1, a)
    x[-b:] *= np.cos(np.linspace(0, np.pi / 2, b)) ** 2
    return x


def level(x, seconds: float = 1.0) -> float:
    np = _numpy()
    return float(np.sqrt((x[: int(seconds * 48_000)] ** 2).mean()))


def _lead_note(job):
    import amp
    path, midi, out = job
    x = load(path)
    x = x[max(0, onset(x) - 96):][: 48_000 * 7]
    cents = cents_off(x, midi)
    x = amp.resample(x, 2 ** (cents / 1200))
    y = amp.play(x, "crunch")[: 48_000 * 6]
    save(out, fade(y * 0.16 / level(y), 0.6))
    return out.name, round(cents, 1)


def eg_ipt_lead(parents: dict[str, Path], out: Path) -> None:
    """The Gibson SG's direct signal (EG-IPT, bridge pickup, plucked notes, every fret of six strings) through the amplifier.
    String s and fret n are in the file name (13…18 and 2 + 2n); two strings per pitch become two variants."""
    tuning = [40, 45, 50, 55, 59, 64]
    notes: dict[int, list] = {}
    for path in sorted(parents["eg-ipt-direct"].glob("HB-bridge_ordinario_*_DI.wav")):
        string, code = map(int, re.search(r"_(\d+)-(\d+)_", path.name).groups())
        if code % 2 == 0:
            fret = (code - 2) // 2
            notes.setdefault(tuning[string - 13] + fret, []).append((abs(fret - 5), path))
    jobs = [(path, midi, out / f"lead_{midi}_rr{index + 1}.flac")
            for midi, found in sorted(notes.items()) for index, (_, path) in enumerate(sorted(found)[:2])]
    with ProcessPoolExecutor(4) as pool:
        report = dict(pool.map(_lead_note, jobs))
    (out / "tuning.json").write_text(json.dumps(report, indent=0))


def _power_note(job):
    import amp
    path, voice, palm, out = job
    x = load(path)
    x = x[max(0, onset(x) - 96):][: 48_000 * (2 if palm else 7)]
    y = amp.play(x, voice)[: 48_000 * (2 if palm else 6)]
    save(out, fade(y * 0.89 / abs(y).max(), 0.15 if palm else 0.6))


def power_chords(parents: dict[str, Path], out: Path) -> None:
    """Carbonthief's clean seven-string power chords through the two amplifier voices."""
    base = parents["carbonthief-7string"] / "SampleData"
    jobs = []
    for path in sorted(base.glob("*Power*).flac")):
        index, palm = int(path.name[6:8]), "Palm" in path.name
        midi = 23 + (index if palm else index - 21)
        for voice in ("highgain", "crunch"):
            jobs.append((path, voice, palm, out / f"{'palm' if palm else 'open'}_{voice}_{midi}.flac"))
    with ProcessPoolExecutor(4) as pool:
        list(pool.map(_power_note, jobs))


def guitar_body(parents: dict[str, Path], out: Path) -> None:
    """Single hits on an acoustic guitar's body (AG-PT-set, one player and guitar, three intensities), cut at the labelled onsets."""
    np = _numpy()
    root = parents["ag-pt-percussive"]
    labels = zipfile.ZipFile(root / "onset_labels.zip")
    names = {Path(n).stem: n for n in labels.namelist()}
    for kind, short in (("kick", "bass"), ("lowersidefingers", "side"), ("thumb", "tom"), ("keybed", "slap")):
        for layer, dynamic in enumerate(("p", "mf", "f"), 1):
            hits = []
            for path in sorted(root.glob(f"*percussive_{kind}_*_25_{dynamic}_MicRos_*.wav")):
                x = load(path)
                key = next((v for k, v in names.items() if path.stem in k), None)
                if key is None:
                    raise SystemExit(f"no onsets for {path.name}")
                times = sorted(float(re.split(r"[\s,;]+", line.strip())[0]) for line in labels.read(key).decode().splitlines() if re.match(r"\s*\d", line))
                for now, then in zip(times, times[1:] + [len(x) / 48_000]):
                    a, b = int((now - 0.002) * 48_000), int(min(then - 0.02, now + 0.7) * 48_000)
                    if a >= 0 and b - a > 48_000 * 0.25:
                        hits.append((np.abs(x[a:b]).max(), len(hits), x[a:b]))
            hits.sort(key=lambda h: h[:2])
            middle = hits[len(hits) // 4: -max(1, len(hits) // 4)]
            chosen = [middle[round(i * (len(middle) - 1) / 5)] for i in range(6)]
            for rr, (_, _, hit) in enumerate(chosen, 1):
                save(out / f"{short}_v{layer}_rr{rr}.flac", fade(hit - hit[:48].mean(), 0.06, 0.0005))


TABLA = {   # stroke in the file name → sample name, level of its loudest 30 ms
    "Ge": ("ge", 0.32), "Dh": ("dhin", 0.32), "Da": ("dha", 0.34), "Di": ("tun", 0.24), "Na": ("na", 0.26), "N": ("nasoft", 0.20),
    "Tin": ("tin", 0.24), "Tu": ("tu", 0.22), "Ti": ("ti", 0.20), "Ta": ("te", 0.20), "T": ("tet", 0.20), "Ka": ("ka", 0.24), "Tr": ("tr", 0.16),
}


def tabla(parents: dict[str, Path], out: Path) -> None:
    """Single strokes of a tabla pair whose right-hand drum sounds near C (kit-tabla's fileTune brings its strokes to one C):
    of the fifty takes of each stroke, the six whose spectrum is closest to the stroke's typical one and that are not clipped.
    The bayan's glide (`geglide`) is a real open stroke whose speed rises as the heel of the hand presses the skin: the data
    set has no recorded glides."""
    np = _numpy()
    for stroke, (name, loud) in TABLA.items():
        takes = []
        for path in sorted(parents["tabla-strokes"].glob(f"{stroke}_*.wav")):
            x = load(path)
            if (np.abs(x) > 0.995).sum() > 2:
                continue
            x = x[max(0, onset(x, 0.08) - 48):]
            spectrum = np.abs(np.fft.rfft(x[: 12_000] * np.hanning(24_000)[12_000:][: len(x[: 12_000])], 24_000)) ** 2
            edges = np.geomspace(60, 9000, 25)
            hz = np.fft.rfftfreq(24_000, 1 / 48_000)
            bands = np.array([np.log10(spectrum[(hz >= a) & (hz < b)].sum() + 1e-12) for a, b in zip(edges, edges[1:])])
            takes.append((path.name, x, bands - bands.mean()))
        if len(takes) < 6:
            raise SystemExit(f"tabla {stroke}: {len(takes)} usable takes")
        typical = np.median([t[2] for t in takes], axis=0)
        takes.sort(key=lambda t: (float(((t[2] - typical) ** 2).sum()), t[0]))
        for rr, (_, x, _) in enumerate(takes[:6], 1):
            power = np.convolve(x * x, np.ones(1440) / 1440, "same")
            y = x * loud / np.sqrt(power.max())
            y *= min(1.0, 0.94 / np.abs(y).max())
            save(out / f"{name}_rr{rr}.flac", fade(y, min(0.12, len(y) / 48_000 * 0.4), 0.0005))
            if stroke == "Ge":
                t = np.arange(int(len(y) * 0.95)) / 48_000
                speed = 0.92 + 0.30 * (0.5 - 0.5 * np.cos(np.pi * np.clip((t - 0.05) / 0.26, 0, 1)))
                at = np.cumsum(speed)
                at = at[at < len(y) - 2]
                save(out / f"geglide_rr{rr}.flac", fade(np.interp(at, np.arange(len(y)), y), 0.12, 0.0005))


def _tanpura_key(job):
    import amp
    np = _numpy()
    path, midi, out = job
    x = load(path)[24_000: 48_000 * 40]
    x = x - x.mean()
    cents = cents_off(x, midi, 0, 10, 6)
    x = amp.resample(x[: 48_000 * 30], 2 ** (cents / 1200))
    # Start just before a pluck: the loudest rise in the first six seconds.
    power = np.convolve(x * x, np.ones(2400) / 2400, "same")[:: 480]
    rise = power[10:610] - power[:600]
    a = max(0, int(np.argmax(rise)) * 480)
    y = x[a: a + 48_000 * 22]
    save(out, fade(y * min(0.1 / level(y, 20), 0.89 / np.abs(y).max()), 2.5, 0.005))
    return out.name, round(cents, 1)


def tanpura(parents: dict[str, Path], out: Path) -> None:
    """Twenty-two seconds of a tanpura in each of the twelve keys, brought to equal temperament's tonic."""
    names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    jobs = [(parents["tanpura-keys"] / f"Scale{name}.wav", 48 + i, out / f"tanpura_{48 + i}.flac") for i, name in enumerate(names)]
    with ProcessPoolExecutor(4) as pool:
        (out / "tuning.json").write_text(json.dumps(dict(pool.map(_tanpura_key, jobs)), indent=0))


DERIVATIONS = {"tanpura": tanpura, "eg_ipt_lead": eg_ipt_lead, "power_chords": power_chords, "guitar_body": guitar_body, "tabla": tabla}


def build_derived(source: dict, partial: Path, root: Path, known: dict[str, dict]) -> None:
    import sources
    parents = {}
    for parent in source["from"]:
        sources.fetch(known[parent], root)
        parents[parent] = sources.source_dir(known[parent], root)
    partial.mkdir(parents=True)
    DERIVATIONS[source["derive"]](parents, partial)
    licences = [p.joinpath("LICENSE-source.txt").read_text() for p in parents.values() if p.joinpath("LICENSE-source.txt").exists()]
    (partial / "LICENSE-source.txt").write_text(f"Processed by scripts/instruments/derive.py ({source['derive']}) from:\n\n" + "\n\n".join(licences))
