#!/usr/bin/env python3
"""68 · Real guitar comping cells from GuitarSet (NYU MARL, CC BY 4.0) for `GuitarPhrases`.

    python3 -I scripts/phrases/guitarset.py --zip <download>/annotation.zip --out Resources/Phrases \
        --notices Resources/Acknowledgements

Reads only the JAMS annotations (Zenodo record 3371780, v1.1.0, `annotation.zip`, md5 pinned below; the
audio is never needed) and writes `guitar.json` and `LICENSE-GuitarSet.txt` (its copy
`GuitarSet-NOTICE.txt` goes to the app's third-party notices). Standard library only (JAMS
files are JSON). Deterministic: the same zip writes the same bytes.

What it keeps: the COMP excerpts only (6 players x 5 styles x 3 progressions x 2 tempi = 180). Each
excerpt is cut by its PERFORMED chord annotation (the second `chord` annotation, the transcription of
what was played; its segment times are the lead sheet's) and by bars into one-chord cells of at most a
bar. Times become ticks at 960 per beat through the excerpt's `beat_position` annotation (each note's
onset is placed between the two beats around it, so a player's push and drag stay exactly as played).

A note belongs to the cell its onset falls in after a 32nd of anticipation, so a strum that lands a
hair before the bar line is that bar's strum (its offset is then slightly negative). A note rings at
most until the next note on its string and until its cell ends (the next chord's strum damps it).

Per cell: root (0-11), quality (the app's `Quality` raw value, read from the pitch classes actually
played over the lead sheet's quality; "5" is a power chord), the notes as
[tick, duration, pitch - (36 + root), string 0-5 (low E = 0), velocity], style, player, tempo, length in
beats, the beat it starts on and whether that is a strong beat (1 or 3).

Velocity: GuitarSet has no loudness annotation, so it is derived (documented in the file's
`velocity` field): a style base (Rock 92, Funk 88, Singer-Songwriter 84, Jazz 78, Bossa Nova 74),
+8 on the bar's downbeat, +4 on beat 3, +0 on 2 and 4, -6 on an eighth off-beat, -12 on a sixteenth;
within a strum (onsets within 45 ms) a down-strum (low to high) gets +4 and an up-strum (high to low)
-6, each later string of the strum -1, and +1 per string over three; a note shorter than a 16th
(a muted chop or a ghost) -14. Clamped to 30...120.

Phrases: a player's continuous comping, consecutive cells of the same excerpt in groups of 4 bars
(the last group 2 or 3 bars when the excerpt ends; 1-bar leftovers are not a phrase).

Curation: an excerpt whose chord changes do not fall on its beats (more than 60 ms off) is dropped;
duplicated notes (same string, onset within 10 ms) are merged; a cell with fewer than three notes or
fewer than two pitch classes is dropped.
"""
import argparse
import bisect
import hashlib
import json
import os
import zipfile

ANNOTATION_MD5 = "b39b78e63d3446f2e54ddb7a54df9b10"
PPQ = 960
STYLES = {"BN": "BN", "Funk": "Funk", "Jazz": "Jazz", "Rock": "Rock", "SS": "SS"}
STYLE_VELOCITY = {"Rock": 92, "Funk": 88, "SS": 84, "Jazz": 78, "BN": 74}
NOTE_NAMES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}

LICENSE_TEXT = """GuitarSet
=========

The guitar comping cells in guitar.json are derived from the annotations of GuitarSet:

GuitarSet, Q. Xi, R. Bittner, J. Pauwels, X. Ye, J. P. Bello, NYU MARL, CC BY 4.0, https://guitarset.weebly.com

Q. Xi, R. Bittner, J. Pauwels, X. Ye and J. P. Bello, "GuitarSet: A Dataset for Guitar Transcription",
19th International Society for Music Information Retrieval Conference (ISMIR), Paris, France, 2018.
Data: https://zenodo.org/records/3371780 (version 1.1.0, annotation.zip).

Licence: Creative Commons Attribution 4.0 International (CC BY 4.0),
https://creativecommons.org/licenses/by/4.0/

Changes: only the comping excerpts' note, chord and beat annotations were used; they were cut into
one-chord cells, converted from seconds to musical ticks, given derived velocities (GuitarSet has none)
and re-expressed relative to each chord's root. No audio from GuitarSet is included.
"""


def parse_root(label):
    name = label.split(":")[0]
    root = NOTE_NAMES[name[0]]
    for accidental in name[1:]:
        root += 1 if accidental == "#" else -1 if accidental == "b" else 0
    return root % 12


def quality(instructed, weights):
    """The app's quality for the pitch classes played (weights: interval -> seconds sounding)."""
    total = sum(weights.values()) or 1.0

    def has(interval, share=0.04):
        return weights.get(interval, 0.0) / total >= share

    kind = instructed.split(":")[1] if ":" in instructed else "maj"
    major3, minor3 = has(4), has(3)
    if kind == "hdim7":
        return "m7b5"
    if kind == "7":
        if has(1) and not has(2):
            return "7b9"
        if minor3 and major3:
            return "7#9"
        if has(9) and has(10):
            return "13"
        if has(2):
            return "9"
        return "7"
    if kind == "min" or (minor3 and not major3):
        if has(10):
            return "m9" if has(2) else "m7"
        if has(9):
            return "m6"
        if not minor3 and not major3:
            return "5"
        return "m"
    # Major lead-sheet chords.
    if not major3 and not minor3:
        if has(5, 0.08):
            return "sus4"
        if has(2, 0.08):
            return "sus2"
        return "5"
    if has(11):
        return "maj9" if has(2) else "maj7"
    if has(10):
        return "9" if has(2) else "7"
    if has(9):
        return "6/9" if has(2) else "6"
    if has(2):
        return "add9"
    return ""


class BeatMap:
    """Seconds <-> beats through the annotated beats (linear between them, the last interval beyond)."""

    def __init__(self, beats):
        self.times = [b["time"] for b in beats]
        self.positions = [b["value"]["position"] for b in beats]

    def beat(self, seconds):
        t = self.times
        i = bisect.bisect_right(t, seconds) - 1
        if i < 0:
            return (seconds - t[0]) / (t[1] - t[0])
        if i >= len(t) - 1:
            i = len(t) - 2
        return i + (seconds - t[i]) / (t[i + 1] - t[i])


def velocity(style, start_beat_in_bar, tick_in_beat, strum_index, strum_size, direction, short):
    v = STYLE_VELOCITY[style]
    sixteenth = PPQ // 4
    if abs(tick_in_beat) <= PPQ // 12 or abs(tick_in_beat - PPQ) <= PPQ // 12:
        v += {0: 8, 2: 4}.get(start_beat_in_bar, 0)
    elif abs(tick_in_beat - PPQ // 2) <= PPQ // 12:
        v -= 6
    elif min(abs(tick_in_beat - sixteenth), abs(tick_in_beat - 3 * sixteenth)) <= PPQ // 12:
        v -= 12
    else:
        v -= 8
    if direction > 0:
        v += 4
    elif direction < 0:
        v -= 6
    v -= strum_index
    v += max(0, strum_size - 3)
    if short:
        v -= 14
    return max(30, min(120, v))


def excerpt_cells(name, doc):
    style_code = name.split("_")[1].split("-")[0].rstrip("0123456789")
    style = STYLES[style_code]
    player = int(name.split("_")[0])
    tempo = int(round(next(a for a in doc["annotations"] if a["namespace"] == "tempo")["data"][0]["value"]))
    beats = next(a for a in doc["annotations"] if a["namespace"] == "beat_position")["data"]
    chords = [a for a in doc["annotations"] if a["namespace"] == "chord"]
    instructed, performed = chords[0]["data"], chords[1]["data"]
    beat_map = BeatMap(beats)
    # Chord changes on beats, or the excerpt's annotation is off.
    for event in performed:
        b = beat_map.beat(event["time"])
        nearest = min(len(beat_map.times) - 1, max(0, int(round(b))))
        if abs(beat_map.times[nearest] - event["time"]) > 0.06:
            return None
    # Notes per string, duplicates merged, each ringing until the next on its string.
    notes = []
    strings = [a for a in doc["annotations"] if a["namespace"] == "note_midi"]
    for annotation in strings:
        string = int(annotation["annotation_metadata"]["data_source"])
        played = sorted(annotation["data"], key=lambda n: n["time"])
        merged = []
        for n in played:
            if merged and abs(n["time"] - merged[-1]["time"]) < 0.01:
                continue
            merged.append(dict(n))
        for i, n in enumerate(merged):
            end = n["time"] + n["duration"]
            if i + 1 < len(merged):
                end = min(end, merged[i + 1]["time"])
            if end - n["time"] <= 0.005:
                continue
            notes.append({"time": n["time"], "end": end, "pitch": int(round(n["value"])), "string": string})
    notes.sort(key=lambda n: (n["time"], n["string"]))
    for n in notes:
        n["beat"] = beat_map.beat(n["time"])
        n["endBeat"] = beat_map.beat(n["end"])
    # Strums: onsets within 45 ms of the strum's first note.
    strum_of = {}
    i = 0
    while i < len(notes):
        j = i
        while j + 1 < len(notes) and notes[j + 1]["time"] - notes[i]["time"] <= 0.045:
            j += 1
        group = list(range(i, j + 1))
        if len(group) >= 2:
            first, last = notes[group[0]], notes[group[-1]]
            direction = 1 if last["pitch"] > first["pitch"] else -1 if last["pitch"] < first["pitch"] else 0
        else:
            direction = 0
        for k, index in enumerate(group):
            strum_of[index] = (k, len(group), direction)
        i = j + 1
    # Bars from the beat annotation (every excerpt is 4/4 from beat 0).
    bar_starts = [i for i, p in enumerate(beat_map.positions) if p == 1]
    cells = []
    for c, event in enumerate(performed):
        start = int(round(beat_map.beat(event["time"])))
        end = int(round(beat_map.beat(event["time"] + event["duration"])))
        root = parse_root(event["value"])
        lead = instructed[c]["value"] if c < len(instructed) else "N"
        if lead == "N" or event["value"] == "N":
            continue
        cuts = sorted(set([start, end] + [b for b in bar_starts if start < b < end]))
        for a, b in zip(cuts, cuts[1:]):
            lo, hi = a - 0.125, b - 0.125
            members = [k for k, n in enumerate(notes) if lo <= n["beat"] < hi]
            if not members:
                continue
            weights = {}
            out = []
            for k in members:
                n = notes[k]
                tick = int(round((n["beat"] - a) * PPQ))
                end_tick = min(int(round((n["endBeat"] - a) * PPQ)), (b - a) * PPQ)
                duration = max(30, end_tick - tick)
                interval = (n["pitch"] - root) % 12
                weights[interval] = weights.get(interval, 0.0) + duration
                index, size, direction = strum_of[k]
                position = (a - bar_start(bar_starts, a)) + max(0, tick) // PPQ
                vel = velocity(style, position % 4, max(0, tick) % PPQ, index, size, direction, duration < PPQ // 4)
                out.append([tick, duration, n["pitch"] - (36 + root), n["string"], vel])
            pcs = {(row[2] + root) % 12 for row in out}
            if len(out) < 3 or len(pcs) < 2:
                continue
            beat_in_bar = a - bar_start(bar_starts, a)
            cells.append({
                "excerpt": name, "style": style, "player": player, "tempo": tempo, "root": root,
                "quality": quality(lead, weights), "beats": b - a, "beat": beat_in_bar,
                "strong": beat_in_bar in (0, 2), "bar": bar_starts.index(bar_start(bar_starts, a)),
                "notes": sorted(out),
            })
    return cells


def bar_start(bar_starts, beat):
    i = bisect.bisect_right(bar_starts, beat) - 1
    return bar_starts[max(0, i)]


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--zip", required=True, help="GuitarSet annotation.zip (Zenodo 3371780)")
    parser.add_argument("--out", default="Resources/Phrases")
    parser.add_argument("--notices", default="Resources/Acknowledgements", help="where the app's third-party notices are")
    args = parser.parse_args()
    with open(args.zip, "rb") as handle:
        digest = hashlib.md5(handle.read()).hexdigest()
    if digest != ANNOTATION_MD5:
        raise SystemExit(f"annotation.zip md5 {digest}, expected {ANNOTATION_MD5}")
    cells, phrases, dropped = [], [], []
    with zipfile.ZipFile(args.zip) as archive:
        names = sorted(n for n in archive.namelist() if n.endswith("_comp.jams"))
        for member in names:
            name = os.path.basename(member)[: -len(".jams")]
            found = excerpt_cells(name, json.loads(archive.read(member)))
            if found is None:
                dropped.append(name)
                continue
            first = len(cells)
            cells.extend(found)
            # Phrases: 4 bars of the same excerpt (2 or 3 at its end).
            by_bar = {}
            for index in range(first, len(cells)):
                by_bar.setdefault(cells[index]["bar"], []).append(index)
            bars = sorted(by_bar)
            for g in range(0, len(bars), 4):
                group = [b for b in bars[g:g + 4]]
                if len(group) < 2 or group[-1] - group[0] != len(group) - 1:
                    continue
                phrases.append({"style": found[0]["style"], "player": found[0]["player"], "tempo": found[0]["tempo"],
                                "bars": len(group), "cells": [i for b in group for i in by_bar[b]]})
    for cell in cells:
        del cell["bar"]
    library = {
        "version": 1,
        "license": "CC-BY-4.0",
        "source": "GuitarSet, Q. Xi, R. Bittner, J. Pauwels, X. Ye, J. P. Bello, NYU MARL, CC BY 4.0, https://guitarset.weebly.com",
        "ppq": PPQ,
        "pitchBase": "pitch = 36 + root + value",
        "velocity": ("derived (GuitarSet has none): style base Rock 92, Funk 88, SS 84, Jazz 78, BN 74; downbeat +8, beat 3 +4, "
                     "eighth off-beat -6, sixteenth -12; down-strum +4, up-strum -6, -1 per later string, +1 per string over 3; "
                     "shorter than a 16th -14; clamped 30-120"),
        "cells": cells,
        "phrases": phrases,
    }
    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "guitar.json"), "w", encoding="utf-8") as handle:
        json.dump(library, handle, separators=(",", ":"), sort_keys=True)
        handle.write("\n")
    with open(os.path.join(args.out, "LICENSE-GuitarSet.txt"), "w", encoding="utf-8") as handle:
        handle.write(LICENSE_TEXT)
    os.makedirs(args.notices, exist_ok=True)
    with open(os.path.join(args.notices, "GuitarSet-NOTICE.txt"), "w", encoding="utf-8") as handle:
        handle.write(LICENSE_TEXT)
    counts = {}
    for cell in cells:
        counts.setdefault(cell["style"], [0, 0])[0] += 1
    for phrase in phrases:
        counts.setdefault(phrase["style"], [0, 0])[1] += 1
    size = os.path.getsize(os.path.join(args.out, "guitar.json"))
    print(f"guitar.json: {len(cells)} cells, {len(phrases)} phrases, {size} bytes; dropped {len(dropped)}: {' '.join(dropped)}")
    for style in sorted(counts):
        print(f"  {style}: {counts[style][0]} cells, {counts[style][1]} phrases")


if __name__ == "__main__":
    main()
