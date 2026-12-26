"""Source regions: every recorded sample a recipe can use, from an SFZ program or a folder of files.

A region is one source file (or part of one) with its pitch, velocity layer, round-robin variant,
kind (note or release), loop points and trims. Recipes select regions; `pick.py` chooses which ones
become zones in the core and in the full pack.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path

import sfz

NOTE_PITCH = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
DYNAMICS = ["ppp", "pp", "p", "mp", "mf", "f", "ff", "fff"]


@dataclass
class Region:
    file: str                    # path relative to the collection root
    pitch: int                   # key centre (or pad for kits)
    layer: int = 0               # 0 = softest, after the recipe's layer mapping
    layer_name: str = ""
    rr: int = 0
    kind: int = 0                # 0 note, 1 release
    lokey: int | None = None
    hikey: int | None = None
    lovel: int = 1
    hivel: int = 127
    offset: int = 0              # frames into the source file (source rate)
    end: int = 0                 # 0 = to the end
    loop: tuple[int, int] | None = None   # source-rate frames, end exclusive
    tune: float = 0.0            # cents
    volume: float = 0.0          # dB
    pitched: bool = True
    articulation: str = ""
    extra: dict = field(default_factory=dict)


def note_from_name(name: str, octave_offset: int = 0) -> int:
    """'C#4', 'Db4', 'Cs4', 'A#-1' → MIDI, with C4 = 60 shifted by octave_offset octaves."""
    match = re.fullmatch(r"([A-Ga-g])(#|b|s|♯|♭)?(-?\d)", name)
    if not match:
        raise ValueError(f"Not a note name: {name}")
    letter, accidental, octave = match.groups()
    pitch = (int(octave) + 1 + octave_offset) * 12 + NOTE_PITCH[letter.upper()]
    if accidental in ("#", "s", "♯"):
        pitch += 1
    elif accidental in ("b", "♭"):
        pitch -= 1
    return pitch


NOTE_IN_NAME = re.compile(r"(?:^|[_\-\s])([A-Ga-g](?:#|b|s|♯|♭)?-?\d)(?=v\d|[_\-\s.]|$)")


def named_note(path: str) -> int | None:
    """The note a file's name says ("c4_pp_rr1.wav", "DCClar_susLong_F#5_v1.wav"), with C4 = 60, or None. Collections
    count octaves their own way: compare it only with other files of the same one."""
    match = NOTE_IN_NAME.search(Path(path).name)
    return note_from_name(match.group(1)) if match else None


def recorded_note(spec: dict, path: str) -> int | None:
    """The MIDI note a recipe states for a file (`parse.keycenter`, a pattern on the file's name), or None."""
    for pattern, note in spec.get("keycenter", {}).items():
        if re.search(pattern, Path(path).name):
            return int(note)
    return None


def folder_note(spec: dict, inner: str) -> int | None:
    """The MIDI note a folder spec reads off a file's name with its `pattern`: `note` ("C#4", `octaveOffset` octaves up),
    `midi` (plus `midiOffset`) or `token` (through `notes`). `inner` is the path under the spec's root. None where the name
    says nothing, and where the key is not read from it at all (a kit's pads, one key per texture)."""
    if any(key in spec for key in ("pad", "pads", "padMap", "sequentialFrom")) or not spec.get("pattern"):
        return None
    match = re.search(spec["pattern"], inner)
    groups = match.groupdict() if match else {}
    if groups.get("note"):
        return note_from_name(groups["note"].replace("♯", "#"), int(spec.get("octaveOffset", 0)))
    if groups.get("midi"):
        return int(groups["midi"]) + int(spec.get("midiOffset", 0))
    return {str(token): int(note) for token, note in spec.get("notes", {}).items()}.get(groups.get("token") or "")


def folder_layer(spec: dict, inner: str) -> int | None:
    """The dynamic a folder spec reads off a file's name (`layer` in its `pattern`), 0 the softest: through `layers`, else the
    number itself, else 0. None where the spec's `layers` do not list it: the file is left out."""
    match = re.search(spec["pattern"], inner) if spec.get("pattern") else None
    token = (match.groupdict().get("layer") if match else None) or ""
    if spec.get("layers"):
        layer = {str(name): index for name, index in spec["layers"].items()}.get(token)
        return None if layer is None else int(layer)
    return int(token) - 1 if token.isdigit() else 0


def _inner(spec: dict, path: str) -> str:
    """A file's path under the spec's root, the part a folder spec's patterns read."""
    root = spec.get("root", "").strip("/")
    return path[len(root) + 1:] if root and path.startswith(root + "/") else path


def stated_note(spec: dict, path: str) -> int | None:
    """The note a recipe puts a file on: the one it states (`recorded_note`), else, for a folder, the one it reads off the
    name (`folder_note`, moved by `pitchShift`), as a build does. None where only the library's program knows it (SFZ)."""
    note = recorded_note(spec, path)
    if note is None and spec["type"] == "folder":
        note = folder_note(spec, _inner(spec, path))
        note = None if note is None else note + int(spec.get("pitchShift", 0))
    return note


def release_layers(spec: dict, files: list[tuple[str, int]]) -> list[int]:
    """The dynamics of a folder of release samples (`releaseLayers`), one per (path, note) in `files`, stretched over the
    layers the folder has as `from_folder` does it; 0 for all of them where the recipe does not ask for layers."""
    if spec["type"] != "folder" or not spec.get("releaseLayers"):
        return [0] * len(files)
    found = [Region(file=path, pitch=note, layer=folder_layer(spec, _inner(spec, path)) or 0, kind=1) for path, note in files]
    _stretch_releases(found)
    return [region.layer for region in found]


def file_gain(patterns: dict | None, path: str) -> float | None:
    """The level a recipe gives a file (`fileGain`: a pattern on the file's name → dB; the first that answers), or None."""
    return next((float(gain) for pattern, gain in (patterns or {}).items() if re.search(pattern, Path(path).name)), None)


FOLDER_INCLUDE = r"\.(wav|flac|ogg)$"


def accepts(spec: dict, path: str) -> bool:
    """Whether a parse spec takes this file of its collection, by the filters a recipe writes (root, include, exclude,
    pattern). An SFZ program names its own files, so for one of those only the filters are judged."""
    if spec["type"] == "folder":
        root = spec.get("root", "").strip("/")
        if root and not path.startswith(root + "/"):
            return False
        path = path[len(root) + 1:] if root else path
        if not re.search(spec.get("include", FOLDER_INCLUDE), path, re.I) or (spec.get("pattern") and not re.search(spec["pattern"], path)):
            return False
    elif spec.get("include") and not re.search(spec["include"], path):
        return False
    return not (spec.get("exclude") and re.search(spec["exclude"], path))


def left_out(layers: dict | None, path: str, top: int) -> bool:
    """Whether a recipe keeps a file out of the velocity layer that ends at `top` (parse.layerExclude: {velocity top:
    file pattern}), though another layer may play it."""
    pattern = (layers or {}).get(str(top))
    return bool(pattern and re.search(pattern, path))


# MARK: SFZ

def _cc_ok(region: dict, defaults: dict[int, int]) -> bool:
    """A sampler at rest: CC conditions are judged against the program's set_cc values (else 0)."""
    for key, value in region.items():
        match = re.fullmatch(r"(lo|hi)cc(\d+)", key)
        if not match:
            continue
        cc = int(match.group(2))
        current = defaults.get(cc, 0)
        limit = float(value)
        if match.group(1) == "lo" and current < limit:
            return False
        if match.group(1) == "hi" and current > limit:
            return False
    return True


def _at_rest(region: dict, name: str, defaults: dict[int, int]) -> float:
    """An opcode with the controllers where the program leaves them (set_cc, else 0): `<name>_onccN` adds its amount times
    the controller's position, 0…1, or −1…1 on the bipolar curve 1. Read for `pan` (84): the packs of the brush kit and the
    African drums, built without it, hold their drums in the left channel only. The Karoryfer kits move `tune` the same way;
    the recipes state that one ("tune": 1200), so it is not read here."""
    value = float(region.get(name, 0))
    for key, amount in region.items():
        match = re.fullmatch(rf"{name}_(?:on)?cc(\d+)", key)
        if match:
            position = defaults.get(int(match.group(1)), 0) / 127
            value += float(amount) * (2 * position - 1 if region.get(f"{name}_curvecc{match.group(1)}") == "1" else position)
    return value


def from_sfz(collection_root: Path, program: str, spec: dict) -> list[Region]:
    path = collection_root / program
    raw = sfz.parse(path, spec.get("defines"))
    defaults: dict[int, int] = {}
    for region in raw:
        for key, value in region.items():
            match = re.fullmatch(r"set_cc(\d+)", key)
            if match:
                defaults.setdefault(int(match.group(1)), int(float(value)))
    defaults.update({int(k): int(v) for k, v in spec.get("cc", {}).items()})
    keep = re.compile(spec["include"]) if spec.get("include") else None
    drop = re.compile(spec["exclude"]) if spec.get("exclude") else None
    keyswitch = spec.get("keyswitch")
    octave = int(spec.get("octaveOffset", 0))
    out: list[Region] = []
    for region in raw:
        if "sample" not in region or region["sample"].startswith("*"):
            continue
        if not _cc_ok(region, defaults):
            continue
        if keyswitch is not None and "sw_last" in region and sfz.note_number(region["sw_last"]) != keyswitch:
            continue
        trigger = region.get("trigger", "attack")
        if trigger in ("legato",) and not spec.get("legato"):
            continue
        sample_path = (path.parent / region["sample"]).resolve()
        try:
            relative = str(sample_path.relative_to(collection_root.resolve()))
        except ValueError:
            continue
        if keep and not keep.search(relative):
            continue
        if drop and drop.search(relative):
            continue
        def note(name, fallback=None):
            return sfz.note_number(region[name], octave) if name in region else fallback
        key = note("key")
        lokey = note("lokey", key)
        hikey = note("hikey", key)
        pitched = float(region.get("pitch_keytrack", 100)) != 0
        if key is None and "pitch_keycenter" not in region and lokey != hikey and pitched and "padMap" not in spec \
                and recorded_note(spec, relative) is None:
            # 84: the note recorded was guessed here (the lowest key), and six instruments played C4 a semitone sharp:
            # their programs leave the opcode out for the keys 59…61, because its default is 60.
            keys = f"{0 if lokey is None else lokey}…{127 if hikey is None else hikey}"
            raise ValueError(f"{program}: {relative} plays the keys {keys} and the program does not say which note it is "
                             f"(no key, no pitch_keycenter): state it in the recipe's parse.keycenter")
        centre = note("pitch_keycenter", key if key is not None else lokey)
        if centre is None:
            centre = 60
        if lokey is None:
            lokey = hikey = centre
        loop = None
        mode = region.get("loop_mode", region.get("loopmode", ""))
        start = region.get("loop_start", region.get("loopstart"))
        end = region.get("loop_end", region.get("loopend"))
        if mode in ("loop_continuous", "loop_sustain") and start is not None and end is not None:
            loop = (int(float(start)), int(float(end)) + 1)
        elif mode in ("loop_continuous", "loop_sustain"):
            loop = (-1, -1)   # read the WAV smpl chunk later
        seq = int(region.get("seq_position", 0) or 0)
        out.append(Region(
            file=relative, pitch=centre, lokey=lokey, hikey=hikey,
            lovel=int(region.get("lovel", 1)), hivel=int(region.get("hivel", 127)),
            rr=max(0, seq - 1) if seq else 0, kind=1 if trigger == "release" else 0,
            offset=int(float(region.get("offset", 0))), end=int(float(region.get("end", 0))),
            loop=loop, tune=float(region.get("tune", 0)) + 100 * float(region.get("transpose", 0)),
            volume=float(region.get("volume", 0)), pitched=pitched,
            extra={"lorand": float(region.get("lorand", 0)), "hirand": float(region.get("hirand", 1)),
                   "group": region.get("group"), "off_by": region.get("off_by"),
                   "ampeg_release": float(region["ampeg_release"]) if "ampeg_release" in region else None,
                   "order": region["_order"], "pan": _at_rest(region, "pan", defaults),
                   "seq_length": int(region.get("seq_length", 0) or 0)},
        ))
    if spec.get("stack"):
        out = _stack(out, spec)
    _number_layers_and_rr(out)
    return out


def _stack(regions: list[Region], spec: dict) -> list[Region]:
    """Multi-mic kits: regions that trigger together (same keys, velocities, round-robin slot and
    trigger) are one hit recorded by several microphones. They become one region whose `stack`
    lists every file with its gain and pan; decoding mixes them (`audio.decode_stack`)."""
    gains = {re.compile(k): float(v) for k, v in spec.get("stackGains", {}).items()}
    groups: dict[tuple, list[Region]] = {}
    for region in regions:
        key = (region.lokey, region.hikey, region.lovel, region.hivel, region.rr, region.extra["seq_length"],
               round(region.extra["lorand"], 3), round(region.extra["hirand"], 3), region.kind)
        groups.setdefault(key, []).append(region)
    out = []
    for members in groups.values():
        members.sort(key=lambda r: r.extra["order"])
        first = members[0]
        stack = []
        for member in members:
            gain = member.volume + sum(v for pattern, v in gains.items() if pattern.search(member.file))
            stack.append({"file": member.file, "gainDB": gain, "pan": member.extra["pan"], "offset": member.offset,
                          "end": member.end})
        sides = {-1 if item["pan"] <= -99 else 1 if item["pan"] >= 99 else 0 for item in stack}
        if len(sides) == 1 and 0 not in sides:   # 84: a drum in one ear; all of the brush kit but the bass drum went out so
            raise ValueError(f"{first.file}: every microphone of the hit is panned hard to one side ({stack[0]['pan']:+.0f}), it would "
                             f"play in one ear only; a pan controller moves it back: state its value in the recipe's parse.cc")
        first.extra["stack"] = stack
        first.volume = 0.0
        out.append(first)
    return out


def _number_layers_and_rr(regions: list[Region]) -> None:
    """Layers from distinct velocity ranges (soft → hard, per key); RR from seq_position or the
    random ranges of regions that share key, layer and kind."""
    # Velocity splits can differ by register, so layers are ranked per key range and then
    # stretched to the instrument's largest layer count (0 = softest, n-1 = hardest everywhere).
    per_key: dict[tuple, list[int]] = {}
    for region in regions:
        per_key.setdefault((region.lokey, region.hikey, region.kind), set()).add(region.hivel)
    per_key = {key: sorted(values) for key, values in per_key.items()}
    most = max((len(v) for (lo, hi, kind), v in per_key.items() if kind == 0), default=1)
    for region in regions:
        tops = per_key[(region.lokey, region.hikey, region.kind)]
        rank = tops.index(region.hivel)
        region.layer = rank if len(tops) == 1 and most == 1 else round(rank * (most - 1) / max(1, len(tops) - 1)) if len(tops) > 1 else most - 1
        region.layer_name = f"vel{region.lovel}-{region.hivel}"
    groups: dict[tuple, list[Region]] = {}
    for region in regions:
        groups.setdefault((region.pitch, region.lokey, region.layer, region.kind, region.articulation), []).append(region)
    for members in groups.values():
        if len(members) > 1 and all(m.rr == 0 for m in members):
            members.sort(key=lambda m: (m.extra.get("lorand", 0), m.extra.get("order", 0)))
            for index, member in enumerate(members):
                member.rr = index


# MARK: Folders

def from_folder(collection_root: Path, spec: dict) -> list[Region]:
    """Files under `root` matching `include`; `pattern` (a regex with named groups note / midi /
    layer / rr / pad / kind / art) maps each file name to a region. `layers` maps layer tokens to
    indices (soft → hard); `pads` maps a token to a pad number for kits; `notes` maps a token to a
    MIDI note for files without note names."""
    base = collection_root / spec.get("root", "")
    include = re.compile(spec.get("include", FOLDER_INCLUDE), re.I)
    exclude = re.compile(spec["exclude"]) if spec.get("exclude") else None
    pattern = re.compile(spec["pattern"]) if spec.get("pattern") else None
    pad_map = {str(k): v for k, v in spec.get("pads", {}).items()}
    release = re.compile(spec["release"]) if spec.get("release") else None
    out: list[Region] = []
    for path in sorted(base.rglob("*")):
        if not path.is_file():
            continue
        relative = str(path.relative_to(collection_root))
        inner = str(path.relative_to(base))
        if not include.search(inner) or (exclude and exclude.search(inner)):
            continue
        match = pattern.search(inner) if pattern else None
        if pattern and not match:
            continue
        groups = match.groupdict() if match else {}
        pitch = folder_note(spec, inner)
        pad = None
        if "pad" in spec:   # one folder spec per kit pad
            pitch = int(spec["pad"])
        elif "sequentialFrom" in spec:   # unpitched textures: one key per file
            pitch = int(spec["sequentialFrom"]) + len(out) * int(spec.get("sequentialStep", 2))
        if pad_map:
            token = groups.get("pad") or groups.get("token") or inner
            pad = next((v for k, v in pad_map.items() if re.search(k, token)), None)
            if pad is None:
                continue
            pitch = pad
        if pitch is None:
            if spec.get("defaultPitch") is None:
                continue
            pitch = int(spec["defaultPitch"])
        layer_token, layer = groups.get("layer") or "", folder_layer(spec, inner)
        if layer is None:
            continue
        rr_token = groups.get("rr") or ""
        rr = int(re.sub(r"\D", "", rr_token) or 1) - 1 if rr_token else 0
        kind = 1 if (release and release.search(inner)) else 0
        pitched = not pad_map and "pad" not in spec and "sequentialFrom" not in spec and spec.get("pitched", True)
        out.append(Region(file=relative, pitch=pitch, layer=layer, layer_name=layer_token, rr=max(0, rr), kind=kind,
                          lokey=pitch, hikey=pitch, pitched=pitched, articulation=groups.get("art") or ""))
    if spec.get("releaseLayers") and out and all(r.kind == 1 for r in out):
        # 65: a folder of release samples recorded at several dynamics keeps them as layers (stretched over
        # their own count); without the key they fold into one layer as before.
        _stretch_releases(out)
    else:
        stretch_layers(out)
    # Renumber RR densely per (pitch, layer, kind) so variants are 0, 1, 2… as the kernel expects.
    groups_by_slot: dict[tuple, list[Region]] = {}
    for region in out:
        groups_by_slot.setdefault((region.pitch, region.layer, region.kind, region.articulation), []).append(region)
    for members in groups_by_slot.values():
        members.sort(key=lambda m: (m.rr, m.file))
        for index, member in enumerate(members):
            member.rr = index
    return out


def _stretch_releases(regions: list[Region]) -> None:
    stretch_layers(regions, most=max(len({r.layer for r in regions if r.pitch == p}) for p in {r.pitch for r in regions}))


def stretch_layers(regions: list[Region], most: int | None = None) -> None:
    """Some notes are recorded at fewer dynamics than others. Rank each note's layers and stretch
    them over the largest count, so layer 0 is the softest and most − 1 the hardest at every pitch."""
    per_pitch: dict[tuple, list[int]] = {}
    for region in regions:
        per_pitch.setdefault((region.pitch, region.kind), set()).add(region.layer)
    per_pitch = {key: sorted(values) for key, values in per_pitch.items()}
    most = most or max((len(v) for (p, kind), v in per_pitch.items() if kind == 0), default=1)
    for region in regions:
        layers = per_pitch[(region.pitch, region.kind)]
        rank = layers.index(region.layer)
        region.layer = round(rank * (most - 1) / (len(layers) - 1)) if len(layers) > 1 else most - 1


def load(collection_root: Path, spec: dict) -> list[Region]:
    kind = spec["type"]
    if kind == "sfz":
        regions = from_sfz(collection_root, spec["program"], spec)
    elif kind == "folder":
        regions = from_folder(collection_root, spec)
    else:
        raise ValueError(f"Unknown parse type {kind}")
    if "pitchShift" in spec:
        for region in regions:
            region.pitch += int(spec["pitchShift"])
            region.lokey = None if region.lokey is None else region.lokey + int(spec["pitchShift"])
            region.hikey = None if region.hikey is None else region.hikey + int(spec["pitchShift"])
    if "minPitch" in spec or "maxPitch" in spec:
        lo, hi = int(spec.get("minPitch", 0)), int(spec.get("maxPitch", 127))
        regions = [r for r in regions if lo <= r.pitch <= hi]
    if "maxLayer" in spec:
        regions = [r for r in regions if r.layer <= int(spec["maxLayer"])]
    if "gainDB" in spec:   # 65: a level the source's own program applies (Accurate-Salamander plays its release samples at −21 dB)
        for region in regions:
            region.volume += float(spec["gainDB"])
    if spec.get("filter"):   # 73: an ffmpeg -af chain applied to this spec's source files when they are decoded
        for region in regions:
            region.extra["filter"] = spec["filter"]
    if "padMap" in spec:   # SFZ kits: GM key → pad
        mapping = {int(k): v for k, v in spec["padMap"].items()}
        kept = []
        for region in regions:
            pad = mapping.get(region.pitch)
            if pad is None and region.lokey is not None:
                pad = next((mapping[k] for k in range(region.lokey, (region.hikey or region.lokey) + 1) if k in mapping), None)
            if pad is not None:
                region.pitch = pad
                region.pitched = False
                kept.append(region)
        regions = kept
        _renumber(regions)
    return regions


def _renumber(regions: list[Region]) -> None:
    slots: dict[tuple, list[Region]] = {}
    for region in regions:
        slots.setdefault((region.pitch, region.layer, region.kind), []).append(region)
    for members in slots.values():
        members.sort(key=lambda m: (m.rr, m.file, m.offset))
        for index, member in enumerate(members):
            member.rr = index
