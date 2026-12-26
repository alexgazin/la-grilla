"""Zone choice: which source regions become core zones, and which become pack zones.

Core: a pitch grid every `step` semitones over the playable range, `layers` velocity layers spread
over the source's dynamics, `rr` round-robin variants, no release samples. Full: everything.
Kits: every mapped pad, with its layers and up to `rr` variants.
"""
from __future__ import annotations

from regions import Region, left_out

TOPS = {1: [127], 2: [88, 127], 3: [60, 104, 127], 4: [40, 72, 104, 127], 5: [32, 60, 88, 112, 127],
        6: [24, 48, 72, 96, 112, 127], 7: [20, 40, 60, 80, 100, 114, 127], 8: [16, 32, 48, 64, 80, 96, 112, 127]}


def spread_layers(available: list[int], count: int) -> list[int]:
    """`count` layer indices spread over the available ones, always including the hardest."""
    available = sorted(available)
    if count >= len(available):
        return available
    if count == 1:
        return [available[-1]]
    # Evenly spread, softest and hardest included: after regions.stretch_layers those two are
    # recorded at every pitch, the ones between only where the source has them.
    picks = [available[round(i * (len(available) - 1) / (count - 1))] for i in range(count)]
    return sorted(set(picks))


def tops_for(count: int) -> list[int]:
    """Velocity tops for `count` layers: the fixed table up to 8, an even spread up to the kernel's 16 (65)."""
    if count in TOPS:
        return TOPS[count]
    if not 8 < count <= 16:
        raise ValueError(f"{count} layers (the kernel plays 1…16)")
    return [round(127 * (i + 1) / count) for i in range(count)]


def plays(region: Region, top: int) -> bool:
    """Whether the recipe lets a take into the layer that ends at velocity `top` (parse.layerExclude)."""
    return not left_out(region.extra.get("layerExclude"), region.file, top)


def core_zones(regions: list[Region], spec: dict, range_: tuple[int, int], kit: bool) -> list[tuple[Region, int, int]]:
    """[(region, velocityTop, variant)] sorted by (pitch, top, variant) as the kernel wants."""
    notes = [r for r in regions if r.kind == 0]
    if not notes:
        raise ValueError("no note regions")
    layers_available = sorted({r.layer for r in notes})
    wanted_layers = spec.get("layerIndices") or spread_layers(layers_available, int(spec.get("layers", 2)))
    tops = spec.get("tops") or tops_for(len(wanted_layers))
    top_of = dict(zip(wanted_layers, tops))
    rr_max = int(spec.get("rr", 1))
    chosen: list[tuple[Region, int]] = []
    if kit:
        pads = sorted({r.pitch for r in notes})
        for pad in pads:
            everything = [r for r in notes if r.pitch == pad]
            pad_layers = sorted({r.layer for r in everything})
            # A pad with fewer layers maps its own layers onto the kit's tops (hardest → 127).
            own = spread_layers(pad_layers, len(wanted_layers))
            own_tops = tops[-len(own):] if len(own) < len(tops) else tops
            for layer, top in zip(own, own_tops):
                pad_regions = [r for r in everything if plays(r, top)]
                variants = sorted((r for r in pad_regions if r.layer == layer), key=lambda r: r.rr)[:rr_max]
                # A pad recorded in many fine velocity steps but without round robins (Virtuosity's
                # snare: 36 layers × 1) lends its neighbouring, unused steps as variants, so repeated
                # hits never machine-gun.
                spare = sorted((l for l in pad_layers if l not in own), key=lambda l: (abs(l - layer), l))
                for neighbour in spare:
                    if len(variants) >= rr_max:
                        break
                    variants += sorted((r for r in pad_regions if r.layer == neighbour), key=lambda r: r.rr)[:rr_max - len(variants)]
                chosen += [(r, top) for r in variants]
    else:
        lo, hi = range_
        step = int(spec.get("step", 3))
        explicit = spec.get("pitches")
        all_pitches = sorted({r.pitch for r in notes})
        grid = explicit or _grid(all_pitches, lo, hi, step)
        for layer in wanted_layers:
            for pitch in grid:
                best = min(all_pitches, key=lambda p: (abs(p - pitch), p))
                here = [r for r in notes if r.pitch == best and plays(r, top_of[layer])]
                if not here:
                    continue
                # A note recorded at fewer dynamics lends its nearest layer (as a sampler would).
                source_layer = min({r.layer for r in here}, key=lambda l: (abs(l - layer), -l))
                variants = sorted((r for r in here if r.layer == source_layer), key=lambda r: r.rr)[:rr_max]
                chosen += [(r, top_of[layer]) for r in variants]
    # Dedupe (two grid points can land on one sample) and sort.
    unique = {}
    for region, top in chosen:
        unique[(region.pitch, top, region.file, region.offset)] = (region, top)
    ordered = sorted(unique.values(), key=lambda item: (item[0].pitch, item[1], item[0].rr, item[0].file))
    return renumber_variants(ordered)


def _grid(available: list[int], lo: int, hi: int, step: int) -> list[int]:
    """Available pitches spaced about `step` apart that cover [lo, hi]."""
    inside = [p for p in available if lo - step <= p <= hi + step] or available
    picks = []
    target = lo + step // 2 if step > 2 else lo
    while target <= hi + step // 2:
        best = min(inside, key=lambda p: (abs(p - target), p))
        if not picks or best != picks[-1]:
            picks.append(best)
        target = max(target + step, best + max(1, step - 1))
    # Make sure both ends are covered.
    for edge in (lo, hi):
        nearest = min(inside, key=lambda p: abs(p - edge))
        if nearest not in picks:
            picks.append(nearest)
    # Fill holes: wherever a pitch is farther than the contract allows (⌈step/2⌉ + 1) from every
    # pick, add the nearest available sample (irregularly sampled sources).
    allowed = (step + 1) // 2 + 1
    for pitch in range(lo, hi + 1):
        if min(abs(p - pitch) for p in picks) > allowed:
            nearest = min(inside, key=lambda p: (abs(p - pitch), p))
            if nearest not in picks:
                picks.append(nearest)
    return sorted(set(picks))


def renumber_variants(items: list[tuple[Region, int]]) -> list[tuple[Region, int, int]]:
    out = []
    previous = None
    variant = 0
    for region, top in items:
        key = (region.pitch, top)
        variant = variant + 1 if key == previous else 0
        previous = key
        out.append((region, top, variant))
    return out


def full_zones(regions: list[Region], spec: dict, kit: bool) -> list[tuple[Region, int, int]]:
    """Every note region (layers → evenly spread tops) and every release region (kind 1)."""
    notes = [r for r in regions if r.kind == 0]
    layers_available = sorted({r.layer for r in notes})
    # 65: `keepLayers` (indices into the source's layers, softest first) keeps exactly those layers and
    # leaves the others out instead of folding them in as variants: a lighter pack of a source with many
    # velocity steps (Accurate-Salamander: every other one of its 16).
    if spec.get("keepLayers"):
        keep = [layers_available[i] for i in spec["keepLayers"]]
        notes = [r for r in notes if r.layer in keep]
        layers_available = keep
    # 65: `maxLayers` (default 8, the kernel plays up to 16) keeps more of a finely sampled source's
    # dynamics (Accurate-Salamander records 16 velocity steps).
    most = max(1, min(16, int(spec.get("maxLayers", 8))))
    tops = spec.get("tops") or tops_for(min(most, len(layers_available)))
    kept = spread_layers(layers_available, most) if len(layers_available) > most else layers_available
    # A source with more velocity steps than kept layers (Virtuosity's snare has 36) folds every
    # step into the nearest kept layer as extra variants, so no hit is dropped.
    top_of = {layer: tops[kept.index(min(kept, key=lambda k: (abs(k - layer), k)))] for layer in layers_available}
    rr_max = int(spec.get("rr", 16))
    slots: dict[tuple, list[Region]] = {}
    for region in notes:
        if plays(region, top_of[region.layer]):
            slots.setdefault((region.pitch, top_of[region.layer]), []).append(region)
    chosen = []
    for (pitch, top), members in slots.items():
        members.sort(key=lambda r: (r.layer, r.rr, r.file, r.offset))
        if len(members) > rr_max:   # at most 16 variants: keep an even spread
            members = [members[round(i * (len(members) - 1) / (rr_max - 1))] for i in range(rr_max)]
        chosen += [(r, top) for r in members]
    ordered = sorted(chosen, key=lambda item: (item[0].pitch, item[1], item[0].layer, item[0].rr, item[0].file, item[0].offset))
    out = renumber_variants(ordered)
    if spec.get("releases", True):
        releases = sorted((r for r in regions if r.kind == 1), key=lambda r: (r.pitch, r.layer, r.rr, r.file))
        rel_layers = sorted({r.layer for r in releases})
        # 65: `releaseTops` gives the release layers' velocity tops (the source program's own splits).
        rel_tops = dict(zip(rel_layers, spec.get("releaseTops") or tops_for(min(8, len(rel_layers))))) if rel_layers else {}
        rel = renumber_variants([(r, rel_tops.get(r.layer, 127)) for r in releases if r.rr < rr_max])
        out += rel
    return out


# The kernel's own distance (GrillaKernel.cpp lg_sample_seal): a layer with no zone within 3 semitones of a note plays
# the nearest layer that has one, at that layer's level.
LAYER_REACH = 3


def sounding(slots: list[tuple[int, int, int]], silent: list[bool]) -> list[bool]:
    """Which zones stay when some recordings hold no sound: `slots` are their (kind, pitch, velocityTop). A silent note
    goes, and its neighbour (take, note or layer) plays instead. A silent release goes only while a release of its layer
    within 3 semitones sounds; else one of them stays, as the recording of a damper that is not heard, so that a far
    note's release is not transposed into its place."""
    heard: dict[tuple[int, int], set[int]] = {}
    for (kind, pitch, top), quiet in zip(slots, silent):
        if not quiet:
            heard.setdefault((kind, top), set()).add(pitch)
    keep, stand_ins = [], set()
    for (kind, pitch, top), quiet in zip(slots, silent):
        stays = not quiet
        if quiet and kind == 1 and (pitch, top) not in stand_ins:
            stays = not any(abs(p - pitch) <= LAYER_REACH for p in heard.get((kind, top), ()))
            if stays:
                stand_ins.add((pitch, top))
        keep.append(stays)
    return keep


def fill_layers(zones: list[dict], fill_db: dict | None) -> list[dict]:
    """Note zones a layer lacks, taken from the next harder layer at the recipe's `layerFillDB` (dB by layer top): the
    row points at the harder take and plays it that much quieter, so soft playing does not jump to the harder
    layer's level where soft recordings are missing. A take the layer already borrows from there gets the same level.
    Layers without an entry stay as they are."""
    out = [dict(z) for z in zones]
    for top_text, level in (fill_db or {}).items():
        top = int(top_text)
        layer = [z for z in out if z["kind"] == 0 and z["velocityTop"] == top]
        harder = min((z["velocityTop"] for z in out if z["kind"] == 0 and z["velocityTop"] > top), default=None)
        lenders = [z for z in out if z["kind"] == 0 and z["velocityTop"] == harder]
        have = {z["pitch"] for z in layer}
        # Keys between the layer's own notes that none of them reaches: the kernel would play the harder take there at full level.
        bare = [k for k in range(min(have), max(have) + 1) if min(abs(p - k) for p in have) > LAYER_REACH] if have else []
        for z in lenders:
            gain = round(z["gainDB"] + float(level), 2)
            for lent in layer:
                if lent["pitch"] == z["pitch"] and lent.get("source") == z.get("source"):
                    lent["gainDB"] = gain
            if have and z["pitch"] not in have and (min(abs(p - z["pitch"]) for p in have) > LAYER_REACH
                                                    or any(abs(k - z["pitch"]) <= LAYER_REACH for k in bare)):
                out.append(dict(z, velocityTop=top, gainDB=gain))
    return out


def ordered(zones: list[dict]) -> list[dict]:
    """The rows as the kernel wants them: notes then releases, by pitch and velocity layer, each group's takes numbered
    0, 1, 2… in the order they had."""
    out, previous = [], None
    for z in sorted(zones, key=lambda z: (z["kind"], z["pitch"], z["velocityTop"])):
        slot = (z["kind"], z["pitch"], z["velocityTop"])
        out.append(dict(z, variant=out[-1]["variant"] + 1 if slot == previous else 0))
        previous = slot
    return out


def coverage_gaps(zones: list[dict], range_: tuple[int, int], allowed: int) -> list[tuple[int, int, int]]:
    """(layerTop, pitch, distance) where the nearest zone of a layer is farther than `allowed`."""
    gaps = []
    notes = [z for z in zones if z.get("kind", 0) == 0]
    for top in sorted({z["velocityTop"] for z in notes}):
        pitches = sorted({z["pitch"] for z in notes if z["velocityTop"] == top})
        for pitch in range(range_[0], range_[1] + 1):
            distance = min(abs(p - pitch) for p in pitches)
            if distance > allowed:
                gaps.append((top, pitch, distance))
    return gaps
