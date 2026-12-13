#!/usr/bin/env python3
"""68 · Real drummers' phrases for Claude's songs: `Resources/Phrases/drums.json` from the Groove MIDI Dataset.

    python3 -I scripts/phrases/make_drum_phrases.py <GMD folder with info.csv> [output folder, default Resources/Phrases]

The Groove MIDI Dataset (Google LLC, CC BY 4.0, https://magenta.tensorflow.org/datasets/groove) holds 13.6 hours
of ten drummers playing a Roland TD-11 to a click at the listed tempo. Unlike `LiveBeats` (two bars read onto
the sixteenths), this keeps the performance itself: every hit at the time it was played, in ticks at ppq 960
from the phrase's first downbeat (tick = seconds * bpm / 60 * 960, never quantized), the velocity as played,
ghost notes, hat openness, ride against crash and the cross-stick.

Phrases: 4/4 only. Beats are cut into 8-bar phrases from a downbeat (a 4-bar phrase for what is left); the
phrases of one take keep their order (`take`, `seq`), so a part can play a drummer's take on. Fills
(beat_type fill) are 1- or 2-bar phrases that end at the bar line. Each phrase is tagged with its style,
tempo, drummer, density (hits per bar) and mean velocity. Curated: no phrase with an empty or broken bar,
too few hits or off the click, no tempo outside 60…200, and at most `BAR_CAP` bars per style and drummer
(taken round-robin over the takes, for variety), so the file stays near a megabyte.

Standard library only (a small MIDI reader below); the output is deterministic (sorted, fixed rounding).
"""
import csv
import json
import os
import struct
import sys

PPQ = 960
BAR = 4 * PPQ
BAR_CAP = 96          # beat bars per (style, drummer)
FILL_CAP = 24         # fills per (style, drummer)
TEMPO_RANGE = (60, 200)
EARLY = 48            # a hit up to this many ticks before a bar line belongs to that bar

# Roland TD-11 notes (the dataset's own map) → the app's pads:
# 0 kick, 1 snare, 2 closed hat, 3 open hat, 5 rim, 6/7/8 low/mid/high tom, 9 crash, 10 ride.
PADS = {
    36: 0,                      # kick
    38: 1, 40: 1,               # snare head, snare rim (rimshot)
    37: 5,                      # snare cross-stick
    42: 2, 22: 2, 44: 2,        # hi-hat closed (bow, edge), pedal
    46: 3, 26: 3,               # hi-hat open (bow, edge)
    43: 6, 58: 6,               # tom 3 (floor) head, rim
    47: 7, 45: 7,               # tom 2 head, rim
    48: 8, 50: 8,               # tom 1 head, rim
    49: 9, 55: 9, 57: 9, 52: 9,  # crash 1 bow/edge, crash 2 bow/edge
    51: 10, 59: 10, 53: 10,     # ride bow, edge, bell
}

# GMD styles → the phrase styles the app asks for; None drops the style.
STYLES = {
    "rock": "rock", "punk": "punk", "funk": "funk", "soul": "soul", "hiphop": "hiphop", "jazz": "jazz",
    "latin": "latin", "afrocuban": "afrocuban", "afrobeat": "afrobeat", "highlife": "afrobeat", "reggae": "reggae",
    "pop": "pop", "country": "country", "gospel": "gospel", "neworleans": "neworleans", "blues": "blues",
    "dance": None, "middleeastern": None,
}


# MARK: - MIDI

def read_midi(path):
    """(ticks per beat, [(tick, kind, data)]) of a standard MIDI file, all tracks merged."""
    with open(path, "rb") as handle:
        data = handle.read()
    if data[:4] != b"MThd":
        raise ValueError("not a MIDI file: " + path)
    length = struct.unpack(">I", data[4:8])[0]
    _, tracks, division = struct.unpack(">HHH", data[8:14])
    if division & 0x8000:
        raise ValueError("SMPTE time is not supported: " + path)
    position = 8 + length
    events = []
    for _ in range(tracks):
        if data[position:position + 4] != b"MTrk":
            raise ValueError("bad track: " + path)
        size = struct.unpack(">I", data[position + 4:position + 8])[0]
        position += 8
        end = position + size
        tick, status = 0, 0
        while position < end:
            delta, position = varlen(data, position)
            tick += delta
            byte = data[position]
            if byte == 0xFF:
                kind = data[position + 1]
                count, position = varlen(data, position + 2)
                if kind == 0x51:
                    events.append((tick, "tempo", int.from_bytes(data[position:position + 3], "big")))
                position += count
                continue
            if byte in (0xF0, 0xF7):
                count, position = varlen(data, position + 1)
                position += count
                continue
            if byte & 0x80:
                status = byte
                position += 1
            high = status & 0xF0
            if high in (0xC0, 0xD0):
                position += 1
                continue
            first, second = data[position], data[position + 1]
            position += 2
            if high == 0x90 and second > 0:
                events.append((tick, "note", (first, second)))
        position = end
    events.sort(key=lambda event: event[0])
    return division, events


def varlen(data, position):
    value = 0
    while True:
        byte = data[position]
        position += 1
        value = (value << 7) | (byte & 0x7F)
        if not byte & 0x80:
            return value, position


def onsets(path, bpm):
    """[(tick at ppq 960 at the dataset's tempo, pad, velocity)], sorted, with doubled hits merged."""
    division, events = read_midi(path)
    tempo, last_tick, seconds = 500000, 0, 0.0
    hits = []
    for tick, kind, value in events:
        seconds += (tick - last_tick) / division * tempo / 1e6
        last_tick = tick
        if kind == "tempo":
            tempo = value
        elif value[0] in PADS:
            hits.append((int(round(seconds * bpm / 60 * PPQ)), PADS[value[0]], value[1]))
    hits.sort()
    merged = []
    # One stroke the kit reports twice (head and rim of a rimshot, a cymbal's bow and edge): the louder.
    for hit in hits:
        twin = next((n for n in range(len(merged) - 1, max(-1, len(merged) - 6), -1)
                     if merged[n][1] == hit[1] and hit[0] - merged[n][0] <= 20), None)
        if twin is None:
            merged.append(hit)
        elif hit[2] > merged[twin][2]:
            merged[twin] = (merged[twin][0], hit[1], hit[2])
    return merged


# MARK: - Bars

def grid_error(tick):
    """Distance in ticks to the nearest sixteenth or eighth-note triplet."""
    sixteenth = PPQ // 4
    triplet = PPQ // 3
    return min(abs(tick - round(tick / sixteenth) * sixteenth), abs(tick - round(tick / triplet) * triplet))


def downbeat(hits):
    """The beat (0…3) the bars start on: kicks and crashes on 1 and 3, the backbeat on 2 and 4."""
    scores = []
    for rotation in range(4):
        score = 0.0
        for tick, pad, velocity in hits:
            beat, rest = divmod(tick + PPQ // 8, PPQ)
            if rest > PPQ // 4:
                continue
            position = (beat - rotation) % 4
            if pad == 0:
                score += 2 if position == 0 else 1 if position == 2 else -0.5
            elif pad == 1 and velocity >= 60:
                score += 1.5 if position in (1, 3) else -0.5
            elif pad == 9:
                score += 2 if position == 0 else -0.5
        scores.append(score)
    best = max(range(4), key=lambda rotation: (scores[rotation], -rotation))
    return best if scores[best] > 1.2 * max(scores[0], 0) + 2 else 0


def cut(hits, start, bars):
    """The hits of `bars` bars from tick `start`, relative to it (a hit just before the bar line is on it)."""
    end = start + bars * BAR
    return [(max(0, tick - start), pad, velocity) for tick, pad, velocity in hits if start - EARLY <= tick < end - EARLY]


def sound(phrase, bars, fill=False):
    """True when every bar is played, there are enough hits and they sit on the click."""
    if not phrase:
        return False
    if fill:
        # A fill plays up to the bar line it leads over.
        return len(phrase) >= 4 and phrase[-1][0] >= bars * BAR - 3 * PPQ // 2
    per_bar = [0] * bars
    for tick, _, _ in phrase:
        per_bar[min(bars - 1, tick // BAR)] += 1
    if min(per_bar) < max(4, 0.35 * len(phrase) / bars) or len(phrase) < 8 * bars or max(per_bar) > 96:
        return False
    # It starts on its downbeat (not a pickup into the next bar).
    if phrase[0][0] >= PPQ // 4:
        return False
    errors = sorted(grid_error(tick) for tick, pad, _ in phrase if pad in (0, 1))
    if not errors:
        return False
    # The kick and snare of a drummer playing to the click stay near the grid; a take that drifted away does not.
    return errors[len(errors) // 2] <= 70


def tags(phrase, bars):
    density = round(len(phrase) / bars, 1)
    velocity = round(sum(hit[2] for hit in phrase) / max(1, len(phrase)), 1)
    return density, velocity


# MARK: - Main

def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    folder = sys.argv[1]
    output = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../Resources/Phrases")
    with open(os.path.join(folder, "info.csv"), newline="") as handle:
        rows = sorted(csv.DictReader(handle), key=lambda row: row["midi_filename"])
    beats, fills = {}, {}
    take = 0
    for row in rows:
        style = STYLES.get(row["style"].split("/")[0])
        bpm = int(row["bpm"])
        if row["time_signature"] != "4-4" or style is None or not TEMPO_RANGE[0] <= bpm <= TEMPO_RANGE[1]:
            continue
        take += 1
        hits = onsets(os.path.join(folder, row["midi_filename"]), bpm)
        if not hits:
            continue
        drummer = int(row["drummer"].replace("drummer", ""))
        sub = row["style"].split("/")[1] if "/" in row["style"] else ""
        base = {"style": style, "sub": sub, "drummer": drummer, "bpm": bpm, "take": take}
        if row["beat_type"] == "fill":
            last = hits[-1][0]
            # A hit on (or just around) the next bar line is the landing, which the next part plays.
            bars = 1 if last < BAR + PPQ // 4 else 2 if last < 2 * BAR + PPQ // 4 else 0
            if bars == 0:
                continue
            phrase = cut(hits, 0, bars)
            if sound(phrase, bars, fill=True):
                fills.setdefault((style, drummer), []).append(dict(base, kind="fill", bars=bars, seq=0, hits=phrase))
            continue
        # Bar 1: the takes are recorded to a click that starts on a bar line, so bars run every four beats
        # from time zero; a take that starts on another beat starts on its bar's downbeat only when its
        # kicks, crashes and backbeat say so too.
        entry = (hits[0][0] + PPQ // 4) // PPQ % 4
        rotation = entry if entry and downbeat(hits) == entry else 0
        first = hits[0][0] + EARLY
        start = rotation * PPQ + ((first - rotation * PPQ) // BAR) * BAR
        seq = 0
        while True:
            remaining = (hits[-1][0] + EARLY - start) // BAR
            bars = 8 if remaining >= 8 else 4 if remaining >= 4 else 0
            if bars == 0:
                break
            phrase = cut(hits, start, bars)
            if sound(phrase, bars):
                seq += 1
                beats.setdefault((style, drummer), []).append(dict(base, kind="beat", bars=bars, seq=seq, hits=phrase))
                start += bars * BAR
            else:
                seq += 100  # a broken phrase breaks the take's chain; the next one starts a bar later
                start += BAR
    phrases = []
    for key in sorted(beats):
        phrases += curate(beats[key], BAR_CAP)
    for key in sorted(fills):
        candidates = sorted(fills[key], key=lambda phrase: phrase["take"])
        phrases += candidates[:FILL_CAP]
    counts = {}
    entries = []
    for phrase in sorted(phrases, key=lambda p: (p["style"], p["kind"], p["drummer"], p["take"], p["seq"])):
        counts[(phrase["style"], phrase["kind"])] = counts.get((phrase["style"], phrase["kind"]), 0) + 1
        density, velocity = tags(phrase["hits"], phrase["bars"])
        flat = []
        for tick, pad, vel in phrase["hits"]:
            flat += [tick, pad, vel]
        entries.append({
            "id": "%s-%s-d%d-t%d-%d" % (phrase["style"], phrase["kind"], phrase["drummer"], phrase["take"], phrase["seq"]),
            "style": phrase["style"], "sub": phrase["sub"], "kind": phrase["kind"], "drummer": phrase["drummer"],
            "bpm": phrase["bpm"], "bars": phrase["bars"], "take": phrase["take"], "seq": phrase["seq"],
            "density": density, "velocity": velocity, "hits": flat,
        })
    library = {
        "version": 1, "ppq": PPQ, "license": "CC-BY-4.0",
        "source": "Groove MIDI Dataset, Google LLC, CC BY 4.0, https://magenta.tensorflow.org/datasets/groove",
        "phrases": entries,
    }
    os.makedirs(output, exist_ok=True)
    with open(os.path.join(output, "drums.json"), "w") as handle:
        json.dump(library, handle, separators=(",", ":"), sort_keys=True)
        handle.write("\n")
    with open(os.path.join(output, "LICENSE-GMD.txt"), "w") as handle:
        handle.write(LICENSE)
    for (style, kind), count in sorted(counts.items()):
        print("%-11s %-4s %4d" % (style, kind, count))
    print("phrases", len(entries), "bytes", os.path.getsize(os.path.join(output, "drums.json")))


def curate(candidates, cap):
    """Up to `cap` bars, round-robin over the takes (each take's phrases in order), so the takes all speak."""
    by_take = {}
    for phrase in sorted(candidates, key=lambda p: (p["take"], p["seq"])):
        by_take.setdefault(phrase["take"], []).append(phrase)
    chosen, bars, round_ = [], 0, 0
    while bars < cap and any(round_ < len(list_) for list_ in by_take.values()):
        for take in sorted(by_take):
            if round_ < len(by_take[take]) and bars + by_take[take][round_]["bars"] <= cap:
                chosen.append(by_take[take][round_])
                bars += by_take[take][round_]["bars"]
        round_ += 1
    return chosen


LICENSE = """drums.json: drum phrases from the Groove MIDI Dataset

Groove MIDI Dataset, Google LLC, CC BY 4.0, https://magenta.tensorflow.org/datasets/groove

The phrases are performances by ten drummers recorded on a Roland TD-11 electronic kit by Google's
Magenta team (Jon Gillick, Adam Roberts, Jesse Engel, Douglas Eck and David Bamman, "Learning to Groove
with Inverse Sequence Transformations", ICML 2019). They are licensed under the Creative Commons
Attribution 4.0 International License: https://creativecommons.org/licenses/by/4.0/

Changes made by La Grilla (scripts/phrases/make_drum_phrases.py): 4/4 takes only; cut into 4- and 8-bar
beat phrases and 1- and 2-bar fills from a downbeat; the kit's notes mapped to the app's drum pads; doubled
hits of one stroke merged; times written in beats (ticks at 960 per quarter note) at the listed tempo;
a selection per style and drummer.
"""

if __name__ == "__main__":
    main()
