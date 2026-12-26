"""4-second previews rendered through the app's kernel (lgs_lab render links GrillaKernel.cpp).

Each core bank is decoded and built into an LGS3 bank as the app does it, every take at its own tuning
and gain, and played with a short phrase that suits its kind: an arpeggio and chord for keys and plucked
sounds, a slow line for sustained sounds, a bass figure, a two-bar beat for kits, two long notes for
textures. 84: an instrument that only a pack holds plays from that pack (`from_pack`). The render is set to
−16 LUFS (K-weighted, peak ≤ −1 dBFS), downmixed to mono and encoded as
AAC 64 kbps at 32 kHz.
"""
from __future__ import annotations

import json
import subprocess
import tempfile
from pathlib import Path

import audio
import formats
import recipes

REPO = Path(__file__).resolve().parents[2]
INSTRUMENTS = REPO / "Resources" / "Instruments"
CORE = INSTRUMENTS / "core"
PREVIEWS = INSTRUMENTS / "previews"
TARGET_LUFS = -16.0
SECONDS = 4.0
BEAT = 960   # ticks per quarter at 120 BPM (0.5 s)
SUSTAINED = {"strings", "brass", "woodwinds"}


def _root(recipe: dict) -> int:
    lo, hi = recipe.get("comfortable") or recipe["range"]
    centre = (lo + hi) // 2
    root = centre - (centre % 12)       # the C at or below the centre
    if root + 7 > hi:
        root -= 12
    return max(recipe["range"][0], root)


def phrase(recipe: dict, table: dict) -> list[tuple[int, int, int, int, int]]:
    """(tick, duration, pitch, velocity, pad) notes for the preview."""
    kind, family = recipe["kind"], recipe["family"]
    if kind == "kit":
        pads = sorted({z["pitch"] for z in table["zones"]})
        def pick(*wanted):
            return next((p for p in wanted if p in pads), pads[0])
        kick, snare, hat = pick(0, 6), pick(1, 5, 4, 7), pick(2, 14, 11, 10, 3)
        notes = []
        for bar in range(2):
            base = bar * 4 * BEAT
            for eighth in range(8):
                notes.append((base + eighth * BEAT // 2, BEAT // 4, 0, 84 if eighth % 2 else 100, hat))
            notes += [(base, BEAT // 2, 0, 110, kick), (base + 2 * BEAT, BEAT // 2, 0, 104, kick),
                      (base + 5 * BEAT // 2, BEAT // 2, 0, 70, kick),
                      (base + BEAT, BEAT // 2, 0, 108, snare), (base + 3 * BEAT, BEAT // 2, 0, 112, snare)]
        extra = [p for p in pads if p not in (kick, snare, hat)]
        if extra:
            notes.append((7 * BEAT + BEAT // 2, BEAT // 2, 0, 100, extra[0]))
        return notes
    if kind == "texture":
        pitches = sorted({z["pitch"] for z in table["zones"]})
        first, second = pitches[0], pitches[min(1, len(pitches) - 1)]
        return [(0, 4 * BEAT, first, 100, -1), (3 * BEAT, 5 * BEAT, second, 92, -1)]
    root = _root(recipe)
    lo, hi = recipe["range"]
    clamp = lambda p: max(lo, min(hi, p))  # noqa: E731
    if "bass" in recipe.get("roles", []) and recipe["roles"][0] == "bass":
        figure = [root, root, root + 7, root + 12, root + 10, root + 7]
        notes = [(i * BEAT, int(BEAT * 0.85), clamp(p), 100 if i % 2 == 0 else 88, -1) for i, p in enumerate(figure)]
        return notes + [(6 * BEAT, 2 * BEAT, clamp(root), 104, -1)]
    if family in SUSTAINED or recipe.get("loop"):
        line = [(0, 2 * BEAT + 60, root + 7), (2 * BEAT, 2 * BEAT + 60, root + 4), (4 * BEAT, 4 * BEAT, root + 12)]
        return [(t, d, clamp(p), 96, -1) for t, d, p in line]
    arpeggio = [(i * BEAT // 2, int(BEAT * 1.5), clamp(p), 92 + 4 * (i % 2), -1) for i, p in enumerate([root, root + 4, root + 7, root + 12])]
    chord = [(4 * BEAT, 3 * BEAT, clamp(p), 104, -1) for p in (root, root + 4, root + 7, root + 12)]
    return arpeggio + chord


def from_pack(recipe: dict, folder: Path) -> tuple[dict, Path] | None:
    """84: a pack-only instrument as its pack plays it, as far as its preview goes: the takes nearest to the phrase's keys in
    the layers its strengths fall into (and in the hardest one, which every bank must have), no longer than the preview, as
    a mono stream of their own. A bank holds 16 million frames, a piano's pack ten times that. None without the pack."""
    import packs
    found = packs.instrument(packs.packs_root(), recipe["id"])
    if found is None:
        return None
    table, archive, member = found
    notes = phrase(recipe, table)
    rows = [z for z in table["zones"] if z["kind"] == formats.KIND_NOTE]
    tops = sorted({z["velocityTop"] for z in rows})
    near = set()
    for top in {tops[-1]} | {next(t for t in tops if t >= velocity) for _, _, _, velocity, _ in notes}:
        pitches = {z["pitch"] for z in rows if z["velocityTop"] == top}
        for key in {pitch if pad < 0 else pad for _, _, pitch, _, pad in notes}:
            distance = min(abs(p - key) for p in pitches)
            near |= {(top, p) for p in pitches if abs(p - key) == distance}
    longest = int((SECONDS + 1) * table["rate"])   # a take played a few semitones higher runs out sooner
    kept = [dict(z, frames=z["frames"] if z["loopStart"] else min(z["frames"], longest)) for z in rows if (z["velocityTop"], z["pitch"]) in near]
    ends: dict[int, int] = {}
    for z in kept:   # a layer filled from a harder one plays the same frames
        ends[z["offset"]] = max(ends.get(z["offset"], 0), z["offset"] + z["frames"])
    spans, starts, at = sorted(ends.items()), {}, 0
    for start, end in spans:
        starts[start], at = at, at + end - start
    raw = folder / "pack.raw"
    audio.cut(archive, spans, table["rate"], raw, member)
    return dict(table, channels=1, flags=table["flags"] & ~(formats.FLAG_STEREO | formats.FLAG_STREAMED), frames=at,
                zones=[dict(z, offset=starts[z["offset"]]) for z in kept]), raw


def _bank_files(table: dict, folder: Path, bank: Path) -> tuple[Path, Path]:
    raw = bank if bank.suffix == ".raw" else folder / "stream.raw"
    if raw != bank:
        audio.decode_m4a(bank, raw, table["rate"], table["channels"])
    zones = folder / "zones.txt"
    zones.write_text("".join(f"{z['pitch']} {z['velocityTop']} {z['variant']} {z['offset']} {z['frames']} {z['loopStart']} "
                             f"{z['frames'] if z['loopStart'] else 0} {z.get('tuneCents', 0)} {z.get('gainDB', 0)}\n"
                             for z in table["zones"] if z["kind"] == 0))
    return raw, zones


def _render(table: dict, bank: Path, notes, seconds: float, gain: float, folder: Path, out: Path) -> dict:
    raw, zones = _bank_files(table, folder, bank)
    note_file = folder / "notes.txt"
    note_file.write_text("".join(f"{t} {d} {p} {v} {pad}\n" for t, d, p, v, pad in notes))
    has_loops = any(z["loopStart"] for z in table["zones"])
    flags = table["flags"] & ~(formats.FLAG_RINGS_OUT if has_loops else 0)
    return audio.lab("render", raw, table["rate"], zones, note_file, out, f"seconds={seconds}", f"flags={flags}",
                     f"gain={gain:.6f}", "window=" + str(seconds))


def render(rid: str) -> dict:
    recipe = recipes.load(rid)
    PREVIEWS.mkdir(parents=True, exist_ok=True)
    target = PREVIEWS / f"{rid}.m4a"
    with tempfile.TemporaryDirectory() as name:
        folder = Path(name)
        packed = from_pack(recipe, folder) if recipe.get("packOnly") else None
        if packed:
            table, bank = packed
        elif recipe.get("packOnly"):
            # Without its pack at hand a pack-only instrument has no bank: its preview comes from the same
            # sources, built the core way into a temporary folder (needs the source cache).
            import core
            table = core.build(recipe, folder / "bank")
            bank = folder / "bank" / table["file"]
        else:
            table = json.loads((CORE / f"{rid}.json").read_text())
            bank = CORE / table["file"]
        notes = phrase(recipe, table)
        out = folder / "render.raw"
        first = _render(table, bank, notes, SECONDS, 1.0, folder, out)
        gain_db = TARGET_LUFS - first["lufs"]
        gain_db = min(gain_db, -1.0 - first["peakDB"])
        final = _render(table, bank, notes, SECONDS, 10 ** (gain_db / 20), folder, out)
        subprocess.check_call(["ffmpeg", "-v", "error", "-nostdin", "-y", "-f", "s16le", "-ar", "48000", "-ac", "2", "-i", str(out),
                               "-af", "afade=t=out:st=3.7:d=0.3", "-ac", "1", "-ar", "32000", "-c:a", "aac", "-b:a", "64k",
                               "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact", "-movflags", "+faststart",
                               str(target)])
    return {"bytes": target.stat().st_size, "lufs": first["lufs"], "final": final["lufs"]}


def render_level(table: dict, pitch: int, bank: Path | None = None) -> float:
    """K-weighted loudness of one velocity-100 note (1 s) through the kernel, first second."""
    with tempfile.TemporaryDirectory() as name:
        folder = Path(name)
        result = _render(table, bank or CORE / table["file"], [(0, BEAT * 2, pitch, 100, -1)], 1.5, 1.0, folder, folder / "level.raw")
        measured = audio.lab("measure", folder / "level.raw", 2, 48000, "from=0", "seconds=1.0")
        del result
        return measured["lufs"]


def reference_render_level() -> float:
    """piano-v2 (build 58) C♯4 at velocity 100, rendered like render_level."""
    factory = REPO / "Resources" / "FactoryInstruments"
    entry = json.loads((factory / "manifest.json").read_text())["v2"]["piano-v2"]
    table = {"rate": entry["rate"], "channels": 1, "flags": 0, "kind": "melodic", "frames": entry["frames"],
             "zones": [{"pitch": z["pitch"], "velocityTop": z["top"], "variant": z["variant"], "offset": z["start"], "frames": z["frames"],
                        "loopStart": z.get("loopStart") or 0, "kind": 0} for z in entry["zones"]]}
    return render_level(table, 61, factory / entry["file"])
