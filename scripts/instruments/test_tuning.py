"""Unit tests for the recorded notes, tuning, levels and silent takes of the zone tables (84). Standard library only, no sources:

  cd scripts/instruments && python3 -m unittest
"""
from __future__ import annotations

import json
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import core  # noqa: E402
import formats  # noqa: E402
import packs  # noqa: E402
import pick  # noqa: E402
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
