"""Recipes: one JSON file per catalog entry in scripts/instruments/recipes/.

Required: id, kind (melodic | kit | texture), family, tier, names {en, ru}, parse (one spec or a
list), range [lo, hi] (kits: the pads), pack (P01…P24). Optional: tags {en: [], ru: []}, genres,
gmProgram, comfortable, roles, articulations, bendPolicy, expression, fallback, ringsOut, loop,
core {step, layers, rr, seconds, tops, layerIndices, pitches, softScale}, full {rr, releases, maxSeconds,
tops, autoTune}, level {pitch, trimDB}, padLabels {pad: {en, ru}}, credit, claudeVisible, notes.
Opt-in processing (each changes only the recipes that set it): autoTuneLimit (cents, default 30),
tailDB (tail threshold re the peak, lgs_lab default −60), parse spec brightnessLayers + layerGainDB (one-dynamic
takes split into velocity layers by brightness, core.brightness_layers), full.autoTune (measured tuning in the
full pack too), fadeMs (fade at a truncated zone end, default 30), parse spec fileTune {file name: cents} (tuning
measured outside the build, added to the library's own; those regions skip autoTune, and an entry of 0 says "in tune as
recorded"), parse spec keycenter {file-name regex: MIDI note} (the recorded note where a program leaves pitch_keycenter
out, where files are named in another octave than they sound, or where they say no note at all).
65 (opt-in): full.maxLayers (velocity layers the full pack keeps, default 8, at most 16; tops spread evenly past 8),
full.keepLayers (exactly these source layers, by index softest first; the others are left out, not folded in),
full.releaseTops (the release layers' velocity tops), parse spec gainDB (a level offset for that spec's regions, e.g.
release samples recorded hotter than the notes), parse spec releaseLayers (a release-only folder keeps its own layer
count instead of the notes').
84 (opt-in): layerFillDB {velocity top: dB} (a layer without a take near a note borrows the next harder layer's at that
level, and a take the note plays in both layers sounds at that level in the softer one), parse spec layerExclude
{velocity top: file regex} (what `exclude` does for the whole instrument, for one velocity layer: takes that stay out of
it though another layer plays them), soundsAt (semitones: where the build's own pitch reading finds the takes of a sound
that reads elsewhere than on its note by nature: a 16′ organ stop, the lowest string of a tanpura, bells, timpani). A
fileTune key may be a longer tail of the path ("Soft/C4_1.wav") where two folders of a collection hold a file of the
same name. Parse spec fileGain {file-name regex: dB} (a recording louder or weaker than the notes beside it, the first
pattern that answers; its row plays it at that level, the audio stays as recorded; at most ±12 dB, the player's limit),
full.fileGain (the same for the pack alone, and asked first: it makes up for what the pack's audio holds now, so a new
build of the pack says to measure it again). An SFZ program's `pan` is read with its controllers where the program
leaves them (set_cc); parse spec cc {number: value} states one, and a kit whose drum would sit in one ear stops the build.
"""
from __future__ import annotations

import hashlib
import json
import re
import subprocess
from pathlib import Path

import regions

HERE = Path(__file__).resolve().parent
RECIPES = HERE / "recipes"
ID_RULE = re.compile(r"^[a-z0-9][a-z0-9._-]{0,63}$")
KINDS = {"melodic", "kit", "texture"}
TIERS = {"hero": (16, 3.0), "standard": (8, 1.5), "looped": (4, 0.75), "kit": (12, 2.3), "percussion": (6, 1.1)}
FAMILIES = {"keys", "guitar", "bass", "strings", "brass", "woodwinds", "mallets", "plucked", "world", "voices", "synth",
            "drumKit", "percussion", "texture"}
# Defaults per tier: semitone step, layers, round robin, zone seconds (low register → high).
TIER_CORE = {
    "hero": {"step": 2, "layers": 3, "rr": 1, "seconds": [4.5, 2.2]},
    "standard": {"step": 3, "layers": 3, "rr": 1, "seconds": [3.0, 1.6]},
    "looped": {"step": 4, "layers": 2, "rr": 1, "seconds": [1.5, 1.2]},
    "kit": {"layers": 3, "rr": 2, "seconds": 1.2},
    "percussion": {"layers": 2, "rr": 2, "seconds": 0.8},
}
# Legacy entries (build 58) live in Resources/FactoryInstruments and are hand-written in
# InstrumentCatalog.swift; recipes must never reuse these ids.
LEGACY_IDS = {"piano-v2", "steel-guitar"}
MAX_FILE_GAIN_DB = 12   # GrillaKernel.cpp checkZones3: a row plays at most this much louder or weaker than its recording
# Palette ids (FactoryInstrument, FactorySynth, FactoryDrumKit) stay distinct from catalog ids.
RESERVED_IDS = {"piano", "nylon-guitar", "handpan", "flute", "bansuri", "gong", "ambientPad", "electric-piano", "marimba",
                "vibraphone", "organ", "alto-sax", "tenor-sax", "soprano-sax", "baritone-sax", "pocket", "dusty", "coast",
                "trap808", "house", "brushes", "world", "boomBap", "lofi", "drill", "phonk", "techno", "reggaeton", "afro",
                "garage", "jungle", "rock", "synthwave", "chip", "classic808", "punch909", "digital707", "mini606"}


def load(recipe_id: str) -> dict:
    return validate(json.loads((RECIPES / f"{recipe_id}.json").read_text()))


def load_at(commit: str, recipe_id: str) -> dict:
    """The recipe as a commit had it (`git show`)."""
    path = (RECIPES / f"{recipe_id}.json").relative_to(HERE.parents[1])
    text = subprocess.check_output(["git", "-C", str(HERE.parents[1]), "show", f"{commit}:{path}"], text=True)
    return validate(json.loads(text))


def all_ids() -> list[str]:
    return sorted(p.stem for p in RECIPES.glob("*.json"))


def load_all() -> list[dict]:
    return [load(i) for i in all_ids()]


def core_ids() -> list[str]:
    """Recipes with a core bank (pack-only recipes, such as the full piano-v2, have none)."""
    return [r["id"] for r in load_all() if not r.get("packOnly")]


def catalog_recipes() -> list[dict]:
    """Rows of the generated catalog: everything except the hand-written build-58 entries."""
    return [r for r in load_all() if r["id"] not in LEGACY_IDS]


def sha256(recipe_id: str) -> str:
    return hashlib.sha256((RECIPES / f"{recipe_id}.json").read_bytes()).hexdigest()


def validate(recipe: dict) -> dict:
    rid = recipe["id"]
    problems = []
    if not ID_RULE.match(rid):
        problems.append("id breaks the StudioSoundID rule")
    if rid in RESERVED_IDS or (rid in LEGACY_IDS and not recipe.get("packOnly")):
        problems.append("id collides with a legacy or palette id")
    if recipe["kind"] not in KINDS:
        problems.append(f"kind {recipe['kind']}")
    if recipe["tier"] not in TIERS:
        problems.append(f"tier {recipe['tier']}")
    if recipe["family"] not in FAMILIES:
        problems.append(f"family {recipe['family']}")
    if not recipe.get("names", {}).get("en") or not recipe.get("names", {}).get("ru"):
        problems.append("names.en and names.ru are required")
    lo, hi = recipe["range"]
    if not (0 <= lo <= hi <= 127):
        problems.append("range")
    if recipe["kind"] == "kit" and not recipe.get("padLabels"):
        problems.append("kits need padLabels")
    levels = [spec.get("fileGain", {}) for spec in parse_specs(recipe) + pack_specs(recipe)] + [recipe.get("full", {}).get("fileGain", {})]
    if any(abs(gain) > MAX_FILE_GAIN_DB for patterns in levels for gain in patterns.values()):
        problems.append(f"fileGain is at most ±{MAX_FILE_GAIN_DB} dB")
    if problems:
        raise ValueError(f"recipe {rid}: " + "; ".join(problems))
    core = dict(TIER_CORE[recipe["tier"]])
    core.update(recipe.get("core", {}))
    recipe["_core"] = core
    return recipe


def parse_specs(recipe: dict) -> list[dict]:
    spec = recipe["parse"]
    return spec if isinstance(spec, list) else [spec]


def pack_specs(recipe: dict) -> list[dict]:
    """The parse specs the full pack reads: `full.parse` where the recipe has one (a richer program), else `parse`."""
    return parse_specs({"parse": recipe.get("full", {}).get("parse") or recipe["parse"]})


def file_gain(recipe: dict, spec: dict, path: str, full: bool) -> float:
    """The level in dB the recipe gives a recording: in a pack `full.fileGain` first, then the parse spec's `fileGain`."""
    own = regions.file_gain(recipe.get("full", {}).get("fileGain"), path) if full else None
    return own if own is not None else regions.file_gain(spec.get("fileGain"), path) or 0.0


def seconds_for(core: dict, pitch: int, range_: tuple[int, int]) -> float:
    seconds = core["seconds"]
    if isinstance(seconds, (int, float)):
        return float(seconds)
    if isinstance(seconds, dict):   # kits: per pad
        return float(seconds.get(str(pitch), seconds.get("default", 1.0)))
    lo, hi = range_
    t = 0 if hi == lo else min(1, max(0, (pitch - lo) / (hi - lo)))
    return round(seconds[0] + (seconds[1] - seconds[0]) * t, 3)
