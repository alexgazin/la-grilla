"""Unit tests for the recorded notes, tuning, levels and silent takes of the zone tables (84). Standard library only, no sources:

  cd scripts/instruments && python3 -m unittest
"""
from __future__ import annotations

import array
import json
import math
import os
import shutil
import sys
import tarfile
import tempfile
import unittest
import wave
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import audio  # noqa: E402
import core  # noqa: E402
import formats  # noqa: E402
import packs  # noqa: E402
import pick  # noqa: E402
import previews  # noqa: E402
import recipes  # noqa: E402
import regions  # noqa: E402
import retune  # noqa: E402
import verify  # noqa: E402

RATE = 32_000
SECOND = RATE


def row(pitch, top=127, variant=0, source="C4.wav", frames=SECOND, offset=0, tune=0.0, gain=0.0, kind=0, library=None, collection="lab"):
    return formats.zone(pitch, top, variant, kind, offset, frames, tune_cents=tune, gain_db=gain, source=source,
                        source_sha256="0" * 64, collection=collection, library_cents=library)


def table(rows, measured=None, kind="melodic", codec="aac-lc 128k mono", rate=RATE):
    """Rows laid end to end in a stream, unless they say where they are."""
    at = 0
    for z in rows:
        if not z["offset"]:
            z["offset"] = at
        at = max(at, z["offset"] + z["frames"])
    digest = {"zones": [{"peakDB": -3.0, "measuredCents": m} for m in measured]} if measured else {}
    return {"id": "lab", "kind": kind, "rate": rate, "channels": 1, "codec": codec, "flags": formats.FLAG_HERMITE, "frames": at,
            "layers": sorted({z["velocityTop"] for z in rows if z["kind"] == 0}), "digest": digest, "level": {"levelZones": [60], "makeupDB": 0.0}, "zones": rows}


def recipe(kind="melodic", core_spec=None, full=None, **spec):
    parse = dict({"type": "sfz", "collection": "lab", "program": "lab.sfz"}, **spec)
    return {"id": "lab", "kind": kind, "range": [0, 127], "parse": parse, "_core": dict({"step": 3}, **(core_spec or {})), "full": full or {}}


def retuned(rows, recipe_, was=None, full=False, measured=None):
    """The rows after `retune`, and what it says it changed. The recipe's own hash needs its file, so it is stood in for."""
    with mock.patch.object(recipes, "sha256", return_value="r" * 64):
        fitted, changes = retune.retune_table(table(rows, measured), recipe_, full=full, was=was)
    return fitted, changes


class RecordedNotes(unittest.TestCase):
    """What an SFZ program says about the note in a file, and what happens when it says nothing."""

    def load(self, text, **spec):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "lab.sfz").write_text(text)
            for name in ("c4.wav", "kick.wav"):
                (root / name).write_bytes(b"")
            return regions.load(root, dict({"type": "sfz", "collection": "lab", "program": "lab.sfz"}, **spec))

    def test_a_group_of_keys_without_a_note_stops_the_build(self):
        with self.assertRaisesRegex(ValueError, "keycenter"):
            self.load("<region> sample=c4.wav lokey=59 hikey=61")

    def test_the_recipe_can_state_the_note(self):
        found = self.load("<region> sample=c4.wav lokey=59 hikey=61", keycenter={"^c4": 60})
        self.assertEqual(regions.recorded_note({"keycenter": {"^c4": 60}}, found[0].file), 60)

    def test_single_keys_and_stated_notes_load_as_before(self):
        self.assertEqual(self.load("<region> sample=kick.wav lokey=36 hikey=36")[0].pitch, 36)
        self.assertEqual(self.load("<region> sample=kick.wav key=38")[0].pitch, 38)
        self.assertEqual(self.load("<region> sample=c4.wav lokey=59 hikey=61 pitch_keycenter=60")[0].pitch, 60)

    def test_note_names_in_file_names(self):
        for name, note in {"sustain/c4_pp_rr1.wav": 60, "a#3_ff.wav": 58, "eb2_p.wav": 39, "bb2_p.wav": 46, "DCClar_susLong_F#5_v1_rr1_sum.wav": 78,
                           "Banjo_Common - G#3_2.wav": 56, "A#-1_vl1.wav": 10, "flexatone2.wav": None, "Timpani2A_hit_v2_rr1_main.wav": None,
                           "open_highgain_23.flac": None}.items():
            self.assertEqual(regions.named_note(name), note, name)


class Microphones(unittest.TestCase):
    """Where the drums of a kit stand: Karoryfer's programs pan every microphone hard left and back with a controller."""
    HIT = "<global> pan=-100 {}\n<region> sample=close.wav key=38\n<region> sample=room.wav key=38 volume=-6"

    def pans(self, text, **spec):
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "kit.sfz").write_text(text)
            hits = regions.load(Path(folder), dict({"type": "sfz", "program": "kit.sfz", "stack": True, "padMap": {"38": 1}}, **spec))
            return [[round(m["pan"]) for m in hit.extra["stack"]] for hit in hits]

    def test_a_pan_controller_stands_where_the_program_leaves_it(self):
        self.assertEqual(self.pans("<control> set_cc10=64\n" + self.HIT.format("pan_oncc10=200")), [[1, 1]])
        self.assertEqual(self.pans("<control> set_cc10=127\n" + self.HIT.format("pan_cc10=150")), [[50, 50]])
        self.assertEqual(self.pans(self.HIT.format("pan_oncc10=200"), cc={"10": 64}), [[1, 1]], "the recipe states it")
        self.assertEqual(self.pans("<control> set_cc10=127\n" + self.HIT.replace("-100", "0").format("pan_oncc10=80 pan_curvecc10=1")), [[80, 80]])

    def test_a_hit_that_would_play_in_one_ear_stops_the_build(self):
        with self.assertRaisesRegex(ValueError, "one ear"):
            self.pans(self.HIT.format("pan_oncc10=200"))
        pair = "<region> sample=l.wav key=38 pan=-100\n<region> sample=r.wav key=38 pan=100"
        self.assertEqual(self.pans(pair), [[-100, 100]], "a stereo pair is not one-sided")


class FileCents(unittest.TestCase):
    def test_by_name_and_by_a_longer_tail(self):
        cents = {"C4_1.wav": 7, "Soft/C4_1.wav": -3, "D4_1.wav": 0}
        self.assertEqual(core.file_cents(cents, "Library/Loud/C4_1.wav"), 7)
        self.assertEqual(core.file_cents(cents, "Library/Soft/C4_1.wav"), -3, "the longest tail wins")
        self.assertEqual(core.file_cents(cents, "D4_1.wav"), 0, "in tune as recorded is an entry too")
        self.assertIsNone(core.file_cents(cents, "E4_1.wav"))


class SilentTakes(unittest.TestCase):
    def test_a_silent_note_goes(self):
        self.assertEqual(pick.sounding([(0, 60, 60), (0, 60, 60), (0, 62, 60)], [True, False, True]), [False, True, False])

    def test_a_silent_release_stays_where_no_other_release_is_near(self):
        slots = [(1, 60, 127), (1, 62, 127), (1, 90, 127), (1, 90, 127)]
        self.assertEqual(pick.sounding(slots, [True, False, True, True]), [False, True, True, False])

    def test_the_next_harder_layer_fills_the_gap_quieter(self):
        rows = [row(48, 60, source="a"), row(48, 127, source="b", gain=1), row(60, 127, source="c", gain=1), row(60, 104, source="c", gain=1)]
        filled = pick.ordered(pick.fill_layers(rows, {"60": -9.5}))
        self.assertEqual([(z["pitch"], z["velocityTop"], z["source"], z["gainDB"]) for z in filled],
                         [(48, 60, "a", 0), (48, 127, "b", 1), (60, 60, "c", -8.5), (60, 104, "c", 1), (60, 127, "c", 1)])
        self.assertEqual(pick.fill_layers(rows, None), rows)

    def test_a_key_that_two_soft_notes_leave_between_them_borrows_too(self):
        # 63 lies three keys from 60, but key 64 is four from both soft notes: the kernel played the hard 63 there at full level.
        soft, hard = [row(p, 88, source=f"s{p}") for p in (56, 60, 68)], [row(p, 127, source=f"h{p}") for p in (56, 60, 63, 68)]
        filled = pick.fill_layers(soft + hard, {"88": -7})
        self.assertEqual([(z["pitch"], z["source"], z["gainDB"]) for z in filled[7:]], [(63, "h63", -7)])
        whole = [row(p, 88, source=f"s{p}") for p in (57, 60, 66)]   # every key from 57 to 66 has a soft note within three
        self.assertEqual(len(pick.fill_layers(whole + hard, {"88": -7})), 7)


class LayerExclude(unittest.TestCase):
    """Takes that stay out of one velocity layer and play in another: soft finger strokes filed among the hardest picks."""
    RULE = {"127": "_finger_"}

    def notes(self, rule=None):
        """One note: a soft layer of two finger strokes, a hard one of a pick stroke and the same finger strokes."""
        strokes = [(0, 0, "c4_finger_1.wav"), (0, 1, "c4_finger_2.wav"), (1, 0, "c4_finger_1.wav"), (1, 1, "c4_pick_1.wav"), (1, 2, "c4_finger_2.wav")]
        return [regions.Region(file, 60, layer=layer, rr=rr, extra={"layerExclude": rule} if rule else {}) for layer, rr, file in strokes]

    def test_a_pack_and_a_bank_pick_only_the_takes_a_layer_may_play(self):
        def picked(zones):
            return [(top, variant, region.file) for region, top, variant in zones]
        soft = [(60, 0, "c4_finger_1.wav"), (60, 1, "c4_finger_2.wav")]
        full, bank = {"tops": [60, 127]}, {"layers": 2, "tops": [60, 127], "rr": 2, "step": 3}
        self.assertEqual(picked(pick.full_zones(self.notes(self.RULE), full, kit=False)), soft + [(127, 0, "c4_pick_1.wav")])
        self.assertEqual(len(pick.full_zones(self.notes(), full, kit=False)), 5, "without the rule they all play")
        self.assertEqual(picked(pick.core_zones(self.notes(self.RULE), bank, (60, 60), kit=False)), soft + [(127, 0, "c4_pick_1.wav")])
        self.assertEqual(picked(pick.core_zones(self.notes(self.RULE), dict(bank, rr=2), (60, 60), kit=True)), soft + [(127, 0, "c4_pick_1.wav")])

    def test_a_finished_table_loses_them_from_that_layer_only(self):
        rows = [row(60, 60, source="c4_finger_1.wav"), row(60, 127, source="c4_finger_1.wav", offset=1), row(60, 127, 1, source="c4_pick_1.wav")]
        fitted, changes = retuned(rows, recipe(layerExclude=self.RULE), was=recipe(), full=True)
        self.assertEqual([(z["velocityTop"], z["variant"], z["source"]) for z in fitted["zones"]], [(60, 0, "c4_finger_1.wav"), (127, 0, "c4_pick_1.wav")])
        self.assertEqual(changes, ["1 excluded takes dropped"])


class Retune(unittest.TestCase):
    def test_an_entry_adds_to_the_librarys_tuning_once(self):
        now = recipe(fileTune={"C4.wav": 12})
        first, changes = retuned([row(60, tune=-5)], now, was=recipe())
        self.assertEqual((first["zones"][0]["tuneCents"], first["zones"][0]["libraryCents"]), (7, -5))
        self.assertEqual(changes, ["1 of 1 takes tuned"])
        again, changes = retuned(first["zones"], now)
        self.assertEqual(again["zones"], first["zones"])
        self.assertEqual(changes, [])

    def test_a_table_written_since_84_says_whose_tuning_every_row_plays(self):
        # A row without `libraryCents` plays the library's: an entry of 0 and one that comes later both start from there.
        rows = [row(60, tune=-20, source="C4.wav"), row(62, tune=-5, source="D4.wav"), row(64, tune=-3, source="E4.wav")]
        entries = {"C4.wav": 0, "D4.wav": 12}
        first, _ = retuned(rows, recipe(fileTune=entries), was=recipe())
        self.assertEqual([z["tuneCents"] for z in first["zones"]], [-20, 7, -3])
        self.assertEqual(retuned(first["zones"], recipe(fileTune=entries))[1], [])
        later, _ = retuned(first["zones"], recipe(fileTune=dict(entries, **{"E4.wav": 8})))
        self.assertEqual([z["tuneCents"] for z in later["zones"]], [-20, 7, 5])

    def test_a_table_from_before_84_whose_recipe_had_an_entry_ends_at_the_new_total(self):
        fitted, _ = retuned([row(60, tune=-85)], recipe(fileTune={"C4.wav": 10}), was=recipe(fileTune={"C4.wav": -80}))
        self.assertEqual((fitted["zones"][0]["tuneCents"], fitted["zones"][0]["libraryCents"]), (5, -5))

    def test_it_asks_whose_tuning_an_old_row_plays(self):
        with self.assertRaisesRegex(ValueError, "--was"):
            retuned([row(60, tune=-85)], recipe(fileTune={"C4.wav": 10}))

    def test_a_row_without_an_entry_keeps_what_the_build_measured(self):
        rows = [row(60, tune=-8.2, source="C4.wav"), row(62, tune=0, source="D4.wav")]
        fitted, changes = retuned(rows, recipe(), was=recipe(), measured=[8.2, 1.0])
        self.assertEqual([z["tuneCents"] for z in fitted["zones"]], [-8.2, 0])
        self.assertEqual(changes, [])

    def test_a_note_moves_with_its_takes_and_the_rows_stay_in_order(self):
        rows = [row(59, 60, source="c4_p.wav"), row(59, 127, source="c4_f.wav"), row(60, 127, source="c#4_f.wav")]
        fitted, changes = retuned(rows, recipe(keycenter={"^c4_": 60, "^c#4_": 61}), was=recipe())
        self.assertEqual([(z["pitch"], z["velocityTop"], z["variant"]) for z in fitted["zones"]], [(60, 60, 0), (60, 127, 0), (61, 127, 0)])
        self.assertIn("recorded notes 59→60, 60→61", changes)
        self.assertEqual(packs.kernel_problems(fitted), [])

    def test_silent_and_excluded_takes_go_and_the_rest_is_renumbered(self):
        rows = [row(60, source="a.wav", frames=64), row(60, variant=1, source="b.wav"), row(60, variant=2, source="x.wav"), row(60, variant=3, source="d.wav")]
        fitted, changes = retuned(rows, recipe(exclude=r"x\.wav$"), was=recipe())
        self.assertEqual([(z["variant"], z["source"]) for z in fitted["zones"]], [(0, "b.wav"), (1, "d.wav")])
        self.assertEqual(changes, ["1 silent takes dropped", "1 excluded takes dropped"])
        self.assertEqual(len(rows), 4, "the table handed in is left as it was")

    def test_two_notes_that_turn_out_to_be_one_keep_the_layers_own_takes(self):
        # Drum B was filed a fourth too low; both drums sound the same note, and B lends its one take to two layers.
        rows = [row(48, 60, source="b.wav"), row(48, 127, source="b.wav"), row(53, 60, source="a1.wav"), row(53, 127, source="a2.wav")]
        fitted, changes = retuned(rows, recipe(keycenter={"^b": 53}), was=recipe())
        self.assertEqual([(z["pitch"], z["velocityTop"], z["source"]) for z in fitted["zones"]], [(53, 60, "a1.wav"), (53, 127, "a2.wav")])
        self.assertIn("2 lent takes dropped", changes)

    def test_a_hard_take_lent_to_a_softer_layer_plays_softer_there(self):
        rows = [row(44, 60, source="hard.wav"), row(44, 127, source="hard.wav"), row(48, 60, source="soft.wav"), row(48, 127, source="loud.wav")]
        now = dict(recipe(), layerFillDB={"60": -12})
        fitted, changes = retuned(rows, now, was=recipe())
        self.assertEqual([(z["pitch"], z["velocityTop"], z["gainDB"]) for z in fitted["zones"]], [(44, 60, -12), (44, 127, 0), (48, 60, 0), (48, 127, 0)])
        self.assertEqual(changes, ["1 takes at the recipe's level"])
        self.assertEqual(retuned(fitted["zones"], now)[1], [], "once")

    def test_a_level_is_the_recipes_whatever_the_row_played_before(self):
        rows = [row(57, source="A2_p.wav", gain=1.5), row(60, source="C3_p.wav", gain=1.5)]
        def levels(now, full=False, start=rows):
            made = dict(table([dict(z) for z in start]), level={"makeupDB": 1.5})
            with mock.patch.object(recipes, "sha256", return_value="r" * 64):
                fitted, changes = retune.retune_table(made, now, full=full, was=recipe())
                self.assertEqual(retune.retune_table(fitted, now, full=full)[1], [], "once")
            return [z["gainDB"] for z in fitted["zones"]], changes
        self.assertEqual(levels(recipe(fileGain={"^A2_": -6, "^A": 3})), ([-4.5, 1.5], ["1 takes at the recipe's level"]))
        pack_only = recipe(fileGain={"^A2_": -6}, full={"fileGain": {"^A2_": -9}})
        self.assertEqual(levels(pack_only)[0], [-4.5, 1.5], "full.fileGain is not for the bank in the app")
        self.assertEqual(levels(pack_only, full=True)[0], [-7.5, 1.5])
        spoilt = [dict(rows[0], gainDB=-4.5), dict(rows[1], gainDB=-9.5)]
        self.assertEqual(levels(recipe(), start=spoilt)[0], [1.5, 1.5], "a level nobody asked for goes")

    def test_a_layer_trim_stands_once_in_the_rows_or_in_the_audio(self):
        now = recipe(brightnessLayers=2, layerGainDB=[-3, 0])
        rows = [row(60, 80, source="dark.wav", gain=-6), row(60, 127, source="bright.wav")]
        def soft(digest):
            with mock.patch.object(recipes, "sha256", return_value="r" * 64):
                fitted, _ = retune.retune_table(dict(table([dict(z) for z in rows]), digest=dict(digest, recipeSha256="r" * 64)), now, full=True)
                self.assertEqual(retune.retune_table(fitted, now, full=True)[1], [])
            return [z["gainDB"] for z in fitted["zones"]]
        self.assertEqual(soft({"retabled": {}}), [-3, 0], "an older pack plays it from its rows")
        self.assertEqual(soft({}), [0, 0], "a full build has it in the audio")
        self.assertEqual(soft({"retabled": {}, "layerGainInAudio": True}), [0, 0], "and still has it after a re-mapping")

    def test_a_re_mapped_pack_table_plays_the_same_after_every_run(self):
        # The hang of `world-full` lost 3 dB of its soft strokes with every `retable-packs`.
        def region(file, layer, trim):
            return regions.Region(file, 60, layer=layer, extra={"collection": "lab", "libraryTune": 0.0, "fileGain": 0.0, "layerGainDB": trim})
        now = recipe(brightnessLayers=2, layerGainDB=[-3, 0], full={"tops": [80, 127]})
        made = table([row(60, 127, source="dark.wav"), row(60, 127, 1, source="bright.wav")])
        with mock.patch.object(core, "load_regions", return_value=[region("dark.wav", 0, -3.0), region("bright.wav", 1, 0.0)]), \
                mock.patch.object(packs.sources, "load_sources", return_value={"lab": {}}), mock.patch.object(recipes, "sha256", return_value="r" * 64):
            for run in range(3):
                made, _ = packs.retable(made, now)
                self.assertEqual([(z["velocityTop"], z["source"], z["gainDB"]) for z in made["zones"]], [(80, "dark.wav", -3), (127, "bright.wav", 0)], run)
            self.assertEqual(retune.recipe_problems(made, now, full=True), [])

    def test_a_pack_plays_the_librarys_tuning_where_the_recipe_has_no_entry(self):
        fitted, changes = retuned([row(60, tune=-3)], recipe(), was=recipe(), full=True)
        self.assertEqual(fitted["zones"][0]["tuneCents"], -3)
        self.assertEqual(changes, [])


    def test_a_changed_octave_in_the_recipe_moves_the_takes(self):
        # The clavisynth: files named two octaves under what they sound.
        named = dict(type="folder", pattern=r"_(?P<note>[A-G]#?-?\d)_vl(?P<layer>\d)")
        rows = [row(36, source="Clavisynth_C2_vl1.wav"), row(40, source="Clavisynth_E2_vl1.wav")]
        self.assertEqual(retuned(rows, recipe(**named), full=True)[1], [])
        moved, changes = retuned(rows, recipe(**named, octaveOffset=2), full=True)
        self.assertEqual([z["pitch"] for z in moved["zones"]], [60, 64])
        self.assertEqual(changes, ["recorded notes 36→60, 40→64"])
        stated = regions.stated_note(dict(recipe(**named, octaveOffset=2)["parse"], keycenter={"_E2_": 65}, pitchShift=1), "Clavisynth_E2_vl1.wav")
        self.assertEqual(stated, 65, "a note the recipe states was read off the recording: nothing is added to it")
        self.assertIsNone(regions.stated_note(dict(recipe(**named)["parse"], pad=3), "Clavisynth_E2_vl1.wav"), "a pad is not a note")

    def test_key_ups_play_after_notes_of_their_own_strength(self):
        # Recorded at three strengths and taken by turns: a soft note could end louder than it began.
        sustains = {"type": "folder", "collection": "lab", "root": "Sus", "pattern": r"sus_(?P<note>[A-G]\d)_v(?P<layer>\d)"}
        key_ups = {"type": "folder", "collection": "lab", "root": "Rel", "pattern": r"rel_(?P<note>[A-G]\d)_v(?P<layer>\d)", "release": "."}
        def kawai(**more):
            return dict(recipe(full={"releaseTops": [72, 104, 127]}), parse=[sustains, dict(key_ups, **more)])
        rows = [row(60, source="Sus/sus_C4_v1.wav")] + [row(60, 127, i, f"Rel/rel_C4_v{i + 2}.wav", kind=1) for i in range(3)] + \
            [row(62, 127, i, f"Rel/rel_D4_v{i + 2}.wav", kind=1) for i in range(2)] + [row(64, 127, 0, "Rel/rel_E4_v4.wav", kind=1)]
        self.assertEqual(retuned(rows, kawai(), full=True)[1], [])
        laid, changes = retuned(rows, kawai(releaseLayers=True), full=True)
        self.assertEqual([(z["pitch"], z["velocityTop"], z["variant"], z["source"][-6:-4]) for z in laid["zones"] if z["kind"] == 1],
                         [(60, 72, 0, "v2"), (60, 104, 0, "v3"), (60, 127, 0, "v4"), (62, 72, 0, "v2"), (62, 127, 0, "v3"), (64, 127, 0, "v4")])
        self.assertEqual(changes, ["3 key-ups on the layer they were recorded at"])
        self.assertEqual(laid["layers"], [127], "the layers of a table are those of its notes")
        self.assertEqual(retuned(laid["zones"], kawai(releaseLayers=True), full=True)[1], [], "a second run changes nothing")


class PackVersions(unittest.TestCase):
    AUDIO = {"lab.m4a": b"the audio", "other.m4a": b"other audio"}

    def retuned_pack(self, tables, known, was=None):
        """A pack of two instruments at version 4 through `retune`: its new packs.json rows, the members before and after."""
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            members = [(f"{i}.m4a", self.AUDIO[f"{i}.m4a"]) for i in tables] + [(f"{i}.json", json.dumps(t).encode()) for i, t in tables.items()]
            items = [{"id": i, "file": f"{i}.m4a", "zonesFile": f"{i}.json", "installBytes": 1, "layers": 1, "roundRobin": 1, "zones": 1, "releaseZones": 0}
                     for i in tables]
            manifest = {"id": "lab-full", "version": 4, "minAppBuild": 61, "instruments": items,
                        "files": [{"path": name, "bytes": len(data), "sha256": ""} for name, data in members]}
            formats.write_pack_tar(root / "lab-full-v4.tar", [("pack.json", json.dumps(manifest).encode())] + members)
            (root / "packs.json").write_text(json.dumps({"packs": [{"id": "lab-full", "version": 4, "file": "lab-full-v4.tar", "minAppBuild": 61,
                                                                    "bytes": 1, "installBytes": 2, "instruments": items}]}))
            with mock.patch.object(recipes, "load", side_effect=known.get), mock.patch.object(recipes, "sha256", return_value="r" * 64), \
                    mock.patch.object(recipes, "load_at", side_effect=lambda commit, rid: known[rid]):
                entries = retune.retune_packs(root, ["lab-full"], was)
            self.assertTrue((root / "lab-full-v4.tar").exists())
            if not entries:
                return entries, dict(members), {}
            with tarfile.open(root / entries[0]["file"]) as tar:
                return entries, dict(members), {m.name: tar.extractfile(m).read() for m in tar.getmembers()}

    def test_a_changed_pack_is_written_as_its_next_version_with_the_same_audio(self):
        tables = {"lab": table([row(60)], codec="aac"), "other": table([row(60)], codec="aac")}
        entries, before, now = self.retuned_pack(tables, {"lab": recipe(type="folder", fileTune={"C4.wav": 14}), "other": recipe(type="folder")})
        self.assertEqual([(e["version"], e["file"], e["minAppBuild"]) for e in entries], [(5, "lab-full-v5.tar", 61)])
        self.assertEqual({name: now[name] for name in self.AUDIO}, self.AUDIO)
        self.assertEqual(json.loads(now["lab.json"])["zones"][0]["tuneCents"], 14)
        self.assertEqual(now["other.json"], before["other.json"], "an instrument without corrections stays byte for byte")

    def test_a_table_that_plays_as_before_notes_the_librarys_tuning_only_in_a_pack_that_changes(self):
        old = table([row(60, tune=-17.3)], codec="aac")
        old["digest"]["retabled"] = {"recipeSha256": "0" * 64}   # written with this entry, before rows said so
        other = recipe(fileTune={"C4.wav": -17.3})
        tables = {"lab": table([row(60)], codec="aac"), "other": old}
        self.assertEqual(self.retuned_pack(tables, {"lab": recipe(type="folder"), "other": other}, was="then")[0], [])
        entries, _, now = self.retuned_pack(tables, {"lab": recipe(type="folder", fileTune={"C4.wav": 14}), "other": other}, was="then")
        self.assertEqual(len(entries), 1)
        noted = json.loads(now["other.json"])
        self.assertEqual((noted["zones"][0]["tuneCents"], noted["zones"][0]["libraryCents"]), (-17.3, 0))
        self.assertEqual(retuned(noted["zones"], other, full=True)[1], [], "the next run needs no older commit")


class RecipeAndTable(unittest.TestCase):
    """What `verify` and `check-packs` say when a table and its recipe, or a pack and the bank in the app, drift apart."""

    def problems(self, rows, now, full=False, measured=None):
        with mock.patch.object(recipes, "sha256", return_value="r" * 64):
            return retune.recipe_problems(dict(table(rows, measured), digest={"recipeSha256": "r" * 64, "zones": [
                {"peakDB": -3.0, "measuredCents": m} for m in measured]} if measured else {"recipeSha256": "r" * 64}), now, full=full)

    def test_a_table_that_plays_what_its_recipe_says_passes(self):
        now = recipe(keycenter={"^c4_": 60}, fileTune={"d4_f.wav": 7})
        self.assertEqual(self.problems([row(60, source="c4_f.wav", tune=-3), row(62, source="d4_f.wav", tune=5, library=-2)], now), [])

    def test_a_note_back_on_the_wrong_key_fails(self):
        found = self.problems([row(59, source="c4_f.wav")], recipe(keycenter={"^c4_": 60}))
        self.assertEqual(len(found), 1)
        self.assertIn("c4_f.wav plays note 59 at +0 cents and +0 dB, the recipe says 60 at +0 and +0", found[0])

    def test_a_note_an_octave_from_the_one_the_recipe_reads_off_the_name_fails(self):
        named = dict(type="folder", pattern=r"_(?P<note>[A-G]#?-?\d)_vl(?P<layer>\d)")
        rows = [row(36, source="Clavisynth_C2_vl1.wav")]
        self.assertEqual(self.problems(rows, recipe(**named), full=True), [])
        self.assertIn("plays note 36 at +0 cents and +0 dB, the recipe says 60", self.problems(rows, recipe(**named, octaveOffset=2), full=True)[0])

    def test_an_entry_that_changed_after_the_table_was_written_fails(self):
        for full in (False, True):
            rows = [row(60, source="c4_f.wav", tune=7, library=0)]
            self.assertEqual(self.problems(rows, recipe(fileTune={"c4_f.wav": 7}), full=full), [])
            self.assertIn("plays note 60 at +7 cents and +0 dB, the recipe says 60 at -33", self.problems(rows, recipe(fileTune={"c4_f.wav": -33}), full=full)[0])

    def test_a_row_at_a_level_the_recipe_does_not_give_fails(self):
        self.assertIn("at +0 cents and -11 dB, the recipe says 60 at +0 and +0", self.problems([row(60, source="c4_f.wav", gain=-11)], recipe())[0])
        self.assertEqual(self.problems([row(60, source="c4_f.wav", gain=-11)], recipe(fileGain={"^c4_f": -11})), [])

    def test_a_take_the_recipe_has_since_left_out_fails(self):
        rows = [row(60, source="c4_a.wav"), row(60, variant=1, source="c4_b.wav")]
        self.assertIn("c4_b.wav should be out of layer 127", self.problems(rows, recipe(exclude="_b"))[0])

    def test_an_entry_that_names_no_recording_is_told(self):
        files = {("lab", "Loud/C4_1.wav"), ("lab", "Soft/C4_1.wav"), ("other", "D4_1.wav")}
        self.assertEqual(retune.idle_entries(recipe(fileTune={"C4_1.wav": 3, "Soft/C4_1.wav": 2}, keycenter={"^C4_": 60}), files), [])
        self.assertEqual(retune.idle_entries(recipe(fileGain={"^C4_1": 3}, full={"fileGain": {"^D4": 2}}), files), [], "a pack's level counts for every collection")
        idle = retune.idle_entries(recipe(fileTune={"C4_2.wav": 3, "D4_1.wav": 2}, keycenter={"^E4_": 64}, fileGain={"^D4": 3}, full={"fileGain": {"^E4": 2}}), files)
        self.assertEqual(len(idle), 5)
        findings = verify.Findings()
        verify.check_names(recipe(type="folder", root="Loud", include="^C", fileTune={"C4_1.wav": 3, "D4_1.wav": 2}), findings)
        self.assertEqual(findings.failures, ["lab: fileTune names D4_1.wav, a file the recipe does not read"])

    def test_a_take_the_app_and_the_pack_share_plays_the_same(self):
        bank = table([row(60, source="c4.wav", tune=2), row(62, source="d4.wav")])
        self.assertEqual(packs.bank_problems(table([row(60, source="c4.wav", tune=6), row(60, variant=1, source="c4_2.wav", tune=60)]), bank), [])
        self.assertIn("plays note 59 here and [60]", packs.bank_problems(table([row(59, source="c4.wav")]), bank)[0])
        self.assertIn("plays +40 cents here and +0", packs.bank_problems(table([row(62, source="d4.wav", tune=40)]), bank)[0])

    def test_a_bank_that_is_off_as_a_whole_fails(self):
        # The library's own tuning of every row went up by 40 cents: no entry says so, the build's readings do.
        def failures(tune, measured):
            rows, findings = [row(60 + i, source=f"{i}.wav", tune=tune) for i in range(8)], verify.Findings()
            verify.check_table("lab", dict(recipe(core_spec={"step": 200}), tier="standard"), table(rows, measured), findings)
            return [f for f in findings.failures if "as a whole" in f]
        read = [3, -2, 1, 0, 4, 2380, -1, 2]
        self.assertEqual(failures(0, read), [], "one reading on a wrong partial says nothing")
        self.assertIn("+41 cents off", failures(40, read)[0])


class HeardKeys(unittest.TestCase):
    """What `verify` and `check-packs` ask of the audio itself: does a take sound the key it stands on?"""
    OWN = {"levels": [-3, 0, -6, -10, -12, -20], "between": [-60, -58, -61], "strongest": 12.0}
    TWO_UP = {"levels": [-47, -52, -40, 0, -50, -45], "between": [-60, -58, -61], "strongest": 24.0}    # the clavisynth
    OCTAVE_UP = {"levels": [-45, 0, -50, -6, -48, -10], "between": [-60, -58, -61], "strongest": 12.0}
    TWELFTH_UP = {"levels": [-45, -50, 0, -44, -48, -6], "between": [-60, -58, -61], "strongest": 19.0}
    OCTAVE_DOWN = {"levels": [-8, -14, -20, -26, -30, -40], "between": [0, -9, -15], "strongest": 0.0}

    def problems(self, *takes, kind="melodic", sounds_at=0):
        return verify.key_problems(table([row(60 + i, source=f"{i}.wav") for i in range(len(takes))], kind=kind), list(takes), sounds_at)

    def test_a_table_two_octaves_under_its_sound_fails(self):
        self.assertEqual(self.problems(*[self.OWN] * 9), [])
        self.assertEqual(self.problems(*[self.TWO_UP] * 9), ["9 of 9 takes hold none of the first three harmonics of their notes; "
                                                             "their strongest partial lies +24 semitones away"])
        one = self.problems(*[self.OWN] * 8, self.TWO_UP)
        self.assertEqual(len(one), 1)
        self.assertIn("8.wav plays as note 68 and holds none of its first three harmonics", one[0])

    def test_a_table_an_octave_or_a_twelfth_off_fails_but_not_a_few_takes_of_it(self):
        for off, where in ((self.OCTAVE_UP, "an octave above"), (self.TWELFTH_UP, "a twelfth above"), (self.OCTAVE_DOWN, "an octave below")):
            self.assertEqual(self.problems(*[off] * 9), [f"9 of 9 takes sound {where} their notes"])
            self.assertEqual(self.problems(*[self.OWN] * 7, off, off), [], "a bell or a muted fifth may lack the odd harmonics")

    def test_a_sound_that_reads_elsewhere_by_nature_and_sounds_without_a_note_pass(self):
        self.assertEqual(self.problems(*[self.OCTAVE_DOWN] * 9, sounds_at=-12), [], "a 16-foot organ stop")
        for kind in ("kit", "texture"):
            self.assertEqual(self.problems(*[self.TWO_UP] * 9, kind=kind), [])

    @unittest.skipUnless(audio.have_ffmpeg() and shutil.which(os.environ.get("CXX", "c++")), "needs ffmpeg and a C++ compiler")
    def test_the_audio_of_a_bank_and_of_a_pack_is_read_where_the_table_says(self):
        def tone(pitch, cents=0.0, seconds=1.0):
            hertz = 440 * 2 ** ((pitch - 69) / 12 + cents / 1200)
            return [0.2 * sum(math.sin(2 * math.pi * hertz * h * i / RATE) / h for h in range(1, 7)) for i in range(int(seconds * RATE))]
        rest = [0.0] * 4_000
        takes = [rest, tone(60), rest, tone(67, cents=-40), rest, tone(72)]
        samples = array.array("h", (round(32_767 * x) for take in takes for x in take for _ in range(2)))
        at = [sum(map(len, takes[:i])) for i in (1, 3, 5)]
        rows = [row(60, offset=at[0], source="own.wav"), row(67, offset=at[1], tune=40, source="flat.wav"), row(48, offset=at[2], source="wrong.wav")]
        made = dict(table(rows), channels=2)
        with tempfile.TemporaryDirectory() as folder:
            bank, pack = Path(folder) / "bank.wav", Path(folder) / "pack.tar"
            with wave.open(str(bank), "wb") as file:
                file.setnchannels(2), file.setsampwidth(2), file.setframerate(RATE)
                file.writeframes(samples.tobytes() if sys.byteorder == "little" else samples.byteswap() or samples.tobytes())
            pack.write_bytes(b"x" * 1_536 + bank.read_bytes() + b"x" * 700)
            for heard in (verify.partials(made, bank), verify.partials(made, pack, (1_536, 1_536 + bank.stat().st_size))):
                for take in heard[:2]:
                    self.assertLess(abs(take["strongest"]), 0.2)
                    self.assertGreater(min(take["levels"]), -17)
                    self.assertLess(max(take["between"]), -40)
                self.assertAlmostEqual(heard[2]["strongest"], 24, delta=0.2)
                self.assertEqual([p.split()[0] for p in verify.key_problems(made, heard)], ["wrong.wav"])


class PackPreviews(unittest.TestCase):
    """An instrument that only a pack holds is heard in the library before the pack is in: it must sound as the pack plays."""

    @unittest.skipUnless(audio.have_ffmpeg(), "needs ffmpeg")
    def test_the_preview_plays_the_packs_own_takes(self):
        # Every take is a level of its own, so a frame of the cut stream tells the take it came from.
        rows, stream = [], array.array("h")
        for pitch in (48, 60, 66, 72, 84):
            for top in (60, 104, 127):
                looped, frames = (pitch, top) == (66, 104), 6 * RATE if pitch in (60, 66) and top == 104 else RATE // 10
                rows.append(row(pitch, top, source=f"{pitch}_{top}.wav", offset=len(stream) // 2, frames=frames, tune=pitch / 10, gain=-3.0))
                rows[-1].update(loopStart=RATE if looped else 0, loopEnd=frames if looped else 0)
                stream.extend(array.array("h", [pitch * 100 + top]) * (2 * frames))
        rows.append(row(60, 127, source="key-up.wav", kind=1))
        made = dict(table(rows, codec="flac"), channels=2, flags=formats.FLAG_HERMITE | formats.FLAG_STEREO | formats.FLAG_STREAMED)
        clav = dict(recipe(), id="lab", family="keys", range=[48, 84])
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "lab.pcm").write_bytes(stream.tobytes() if sys.byteorder == "little" else stream.byteswap() or stream.tobytes())
            audio.encode_flac(root / "lab.pcm", root / "lab.flac", RATE, 2)
            items = [{"id": "lab", "file": "lab.flac", "zonesFile": "lab.json"}]
            formats.write_pack_tar(root / "lab-full-v2.tar", [("pack.json", json.dumps({"instruments": items}).encode()),
                                                              ("lab.flac", root / "lab.flac"), ("lab.json", json.dumps(made).encode())])
            (root / "packs.json").write_text(json.dumps({"packs": [{"id": "voice", "kind": "model"},
                                                                   {"id": "lab-full", "file": "lab-full-v2.tar", "instruments": items}]}))
            with mock.patch.dict(os.environ, {"LG_SOUND_PACKS": folder}):
                played, raw = previews.from_pack(clav, root)
                self.assertIsNone(previews.from_pack(dict(clav, id="other"), root))
            heard = array.array("h", raw.read_bytes())
            if sys.byteorder != "little":
                heard.byteswap()
        # The phrase plays C4, E4, G4 and C5 at strengths 92 to 104: the layer that ends at 104, and the hardest for the bank's sake.
        self.assertEqual([(z["pitch"], z["velocityTop"]) for z in played["zones"]], [(p, top) for p in (60, 66, 72) for top in (104, 127)])
        for z in played["zones"]:
            self.assertEqual(set(heard[z["offset"]:z["offset"] + z["frames"]]), {z["pitch"] * 100 + z["velocityTop"]}, z["source"])
            self.assertEqual((z["tuneCents"], z["gainDB"]), (z["pitch"] / 10, -3.0))
        self.assertEqual([z["frames"] for z in played["zones"] if z["velocityTop"] == 104], [5 * RATE, 6 * RATE, RATE // 10],
                         "no longer than the preview, but a loop stays whole")
        self.assertEqual((played["channels"], played["flags"], played["frames"]), (1, formats.FLAG_HERMITE, len(heard)))


class Checks(unittest.TestCase):
    def problems(self, rows, kind="melodic", **spec):
        return verify.take_problems(table(rows, kind=kind), recipes.parse_specs(recipe(**spec)))

    def test_a_take_of_two_milliseconds_is_a_silent_note(self):
        self.assertEqual(len(self.problems([row(60, frames=64), row(60, 60, frames=SECOND)])), 1)
        self.assertEqual(self.problems([row(60), row(60, kind=1, frames=64)]), [], "a release sample may hold next to nothing")

    def test_a_file_on_another_note_than_its_name_says(self):
        # This collection counts octaves one higher than the table; the other files show it.
        rows = [row(36, source="c3_f.wav"), row(39, source="d#3_f.wav"), row(47, source="c4_f.wav")]
        found = self.problems(rows)
        self.assertEqual(len(found), 1)
        self.assertIn("c4_f.wav plays as note 47, -1 semitones", found[0])
        self.assertEqual(self.problems(rows, keycenter={"^c4_": 47}), [], "a note the recipe states was read off the recording")
        self.assertEqual(self.problems([row(1, source="kick_c4.wav"), row(2, source="snare_c4.wav")], kind="kit"), [], "a kit's pads are not notes")

    def test_two_layers_may_share_a_take_but_not_a_part_of_one(self):
        full = dict(recipe(core_spec={"step": 200}), tier="standard")
        def failures(rows):
            findings = verify.Findings()
            verify.check_table("lab", full, table(rows), findings)
            return findings.failures
        shared = [row(60, 88, offset=2_048), row(60, 127, offset=2_048)]
        self.assertEqual(failures(shared), [])
        self.assertTrue(any("overlaps" in f for f in failures([row(60, 88, offset=2_048), row(60, 127, offset=4_096)])))

    def test_a_bank_that_reads_an_octave_off_says_so_in_its_recipe(self):
        def failures(**extra):
            findings, shifted = verify.Findings(), table([row(60)])
            shifted["digest"]["medianSemitoneOffset"] = -12
            verify.check_table("lab", dict(recipe(core_spec={"step": 200}), tier="standard", **extra), shifted, findings)
            return findings.failures
        self.assertTrue(any("-12 semitones" in f for f in failures()))
        self.assertEqual(failures(soundsAt=-12), [])

    def test_a_rebuild_is_compared_by_its_takes_where_the_stream_holds_dropped_ones(self):
        def bank(rows, pcm, dropped=0):
            made = dict(table(rows), pcmSha256=pcm)
            made["frames"] += (len(rows) + 1) * formats.GAP_FRAMES + dropped
            return made
        def takes(tune=0.0):
            return [row(60, source="C4.wav", tune=tune), row(62, source="D4.wav")]
        self.assertIsNone(verify.rebuild_problem(bank(takes(), "a" * 64), bank(takes(), "a" * 64)))
        self.assertIsNone(verify.rebuild_problem(bank(takes(), "a" * 64, dropped=SECOND), bank(takes(), "b" * 64)))
        self.assertIn("PCM differs", verify.rebuild_problem(bank(takes(), "a" * 64), bank(takes(), "b" * 64)), "nothing was dropped here")
        self.assertIn("60/127/0 C4.wav +7", verify.rebuild_problem(bank(takes(), "a" * 64, dropped=SECOND), bank(takes(7.0), "b" * 64)))
        self.assertIn("60/127/0 C4.wav +7", verify.rebuild_problem(bank(takes(), "a" * 64), bank(takes(7.0), "a" * 64)),
                      "the same audio on another note or in another tuning is not the same bank")

    def test_every_recipe_states_only_what_the_pipeline_reads(self):
        for one in recipes.load_all():
            for spec in recipes.parse_specs(one) + recipes.pack_specs(one):
                self.assertTrue(all(isinstance(c, (int, float)) and abs(c) <= 200 for c in spec.get("fileTune", {}).values()), one["id"])
                self.assertTrue(all(0 <= note <= 127 for note in spec.get("keycenter", {}).values()), one["id"])
                self.assertTrue(all(abs(gain) <= packs.MAX_GAIN_DB for gain in spec.get("fileGain", {}).values()), one["id"])
            self.assertTrue(all(abs(gain) <= packs.MAX_GAIN_DB for gain in one.get("full", {}).get("fileGain", {}).values()), one["id"])


if __name__ == "__main__":
    unittest.main()
