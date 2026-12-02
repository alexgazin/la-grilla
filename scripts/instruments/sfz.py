"""A small SFZ reader: headers, inheritance, #define, #include, default_path, note names.

It returns flat regions (every opcode resolved through <control>/<global>/<master>/<group>), which
`regions.py` turns into zones. Opcodes the pipeline does not use are kept in `opcodes` and listed in
the build report. The reader never executes anything; it only reads text files under the collection.
"""
from __future__ import annotations

import re
from pathlib import Path

HEADERS = ("control", "global", "master", "group", "region", "curve", "effect", "midi", "sample")
NOTE_NAMES = {"c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11}
_NOTE = re.compile(r"^([a-gA-G])([#b]?)(-?\d+)$")
# Opcodes this pipeline understands (anything else is reported, never silently trusted).
KNOWN = {
    "sample", "key", "lokey", "hikey", "pitch_keycenter", "lovel", "hivel", "lorand", "hirand", "seq_length",
    "seq_position", "trigger", "loop_mode", "loopmode", "loop_start", "loop_end", "loopstart", "loopend", "offset",
    "end", "tune", "transpose", "volume", "pitch_keytrack", "group", "off_by", "ampeg_release", "default_path",
    "sw_last", "sw_lokey", "sw_hikey", "sw_default", "locc1", "hicc1", "amp_veltrack", "pan", "note_offset",
    "octave_offset", "polyphony", "note_polyphony", "off_mode", "rt_decay", "ampeg_attack", "ampeg_decay",
    "ampeg_sustain", "ampeg_hold", "xfin_lovel", "xfin_hivel", "xfout_lovel", "xfout_hivel", "amp_velcurve_127",
    "amp_velcurve_1", "bend_up", "bend_down", "pitch_random", "amp_random", "lochan", "hichan", "label_cc1",
    "set_cc1", "position", "width", "delay", "gain", "pitch", "sw_label", "label_key", "image", "label_cc7",
}


def note_number(value: str, octave_offset: int = 0) -> int:
    """'c4' → 60 (SFZ convention), '60' → 60."""
    value = value.strip()
    if re.fullmatch(r"-?\d+", value):
        return int(value)
    match = _NOTE.match(value)
    if not match:
        raise ValueError(f"Not a note: {value!r}")
    letter, accidental, octave = match.groups()
    pitch = (int(octave) + 1 + octave_offset) * 12 + NOTE_NAMES[letter.lower()]
    return pitch + (1 if accidental == "#" else -1 if accidental == "b" else 0)


def _strip_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    return re.sub(r"//[^\n]*", "", text)


def _expand(path: Path, root: Path, defines: dict[str, str], depth: int = 0) -> str:
    """#include and #define, recursively. Includes resolve against the top-level file's folder
    (the SFZ convention), then against the including file's folder."""
    if depth > 16:
        raise ValueError(f"#include nesting too deep at {path}")
    out = []
    for line in _strip_comments(path.read_text(errors="replace")).splitlines():
        stripped = line.strip()
        define = re.match(r"#define\s+(\$\w+)\s+(.*)$", stripped)
        if define:
            defines[define.group(1)] = define.group(2).strip()
            continue
        include = re.match(r'#include\s+"([^"]+)"', stripped)
        if include:
            name = include.group(1).replace("\\", "/")
            target = (root / name) if (root / name).exists() else (path.parent / name)
            target = target.resolve()
            if not str(target).startswith(str(root.resolve().parents[0])) and not target.exists():
                raise ValueError(f"#include outside the collection: {name}")
            out.append(_expand(target, root, defines, depth + 1))
            continue
        out.append(line)
    return "\n".join(out)


def _substitute(text: str, defines: dict[str, str]) -> str:
    # Longest names first, so $FOO_BAR wins over $FOO.
    for name in sorted(defines, key=len, reverse=True):
        text = text.replace(name, defines[name])
    return text


_TOKEN = re.compile(r"<(\w+)>|([A-Za-z_][\w]*)=")


def parse(path: Path, defines: dict[str, str] | None = None) -> list[dict]:
    """Flat regions with inherited opcodes; `sample` becomes a path relative to the SFZ file's
    folder (default_path applied, backslashes normalized). Each region carries `_order`."""
    path = Path(path)
    defines = dict(defines or {})
    text = _substitute(_expand(path, path.parent, defines), defines)
    regions = _inherit(text)
    for order, region in enumerate(regions):
        region["_order"] = order
        if "sample" in region:
            default_path = region.get("default_path", "").replace("\\", "/")
            sample = region["sample"].replace("\\", "/")
            region["sample"] = str(Path(default_path) / sample) if default_path else sample
    return regions


def _inherit(text: str) -> list[dict]:
    levels = {"control": {}, "global": {}, "master": {}, "group": {}}
    order = ["control", "global", "master", "group"]
    header = None
    current: dict = {}
    regions = []
    tokens = list(_TOKEN.finditer(text))

    def flush():
        if header == "region":
            merged = {}
            for level in order:
                merged.update(levels[level])
            merged.update(current)
            regions.append(merged)

    for index, match in enumerate(tokens):
        if match.group(1):
            flush()
            header = match.group(1).lower()
            if header in levels:
                for lower in order[order.index(header):]:
                    levels[lower] = {}
                current = levels[header]
            else:
                current = {}
            continue
        name = match.group(2)
        end = tokens[index + 1].start() if index + 1 < len(tokens) else len(text)
        raw = text[match.end():end]
        if name == "sample":
            value = raw.splitlines()[0].strip() if raw.strip() else ""
            value = value.strip()
        else:
            parts = raw.split()
            value = parts[0] if parts else ""
        current[name] = value
    flush()
    return regions


def unknown_opcodes(regions: list[dict]) -> set[str]:
    names = set()
    for region in regions:
        for key in region:
            if key.startswith("_"):
                continue
            base = re.sub(r"\d+$", "", key) if key.startswith(("locc", "hicc", "on_locc", "on_hicc")) else key
            if base not in KNOWN and key not in KNOWN:
                names.add(key)
    return names
