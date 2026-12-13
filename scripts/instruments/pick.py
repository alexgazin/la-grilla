"""Zone choice: which source regions become core zones, and which become pack zones.

Core: a pitch grid every `step` semitones over the playable range, `layers` velocity layers spread
over the source's dynamics, `rr` round-robin variants, no release samples. Full: everything.
Kits: every mapped pad, with its layers and up to `rr` variants.
"""
from __future__ import annotations

from regions import Region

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


def core_zones(regions: list[Region], spec: dict, range_: tuple[int, int], kit: bool) -> list[tuple[Region, int]]:
    """[(region, velocityTop)] sorted by (pitch, top, variant) as the kernel wants."""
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
            pad_regions = [r for r in notes if r.pitch == pad]
            pad_layers = sorted({r.layer for r in pad_regions})
            # A pad with fewer layers maps its own layers onto the kit's tops (hardest → 127).
            own = spread_layers(pad_layers, len(wanted_layers))
            own_tops = tops[-len(own):] if len(own) < len(tops) else tops
            for layer, top in zip(own, own_tops):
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
                # A note recorded at fewer dynamics lends its nearest layer (as a sampler would).
                layers_here = sorted({r.layer for r in notes if r.pitch == best})
                source_layer = min(layers_here, key=lambda l: (abs(l - layer), -l))
                variants = sorted((r for r in notes if r.layer == source_layer and r.pitch == best), key=lambda r: r.rr)[:rr_max]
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
