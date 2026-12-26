#!/usr/bin/env python3
"""The joined receipt: accepted only when every part passed; fixtures describe receipts, not real device passes."""
import copy
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from merge_native_parts import merge, read_receipts, report
from native_scope import functional_inventory, inventory_part, parse_part, validate_scope_receipt

REPO, SHA, RUN = "owner/repo", "a" * 40, "91"


class InventoryPartTests(unittest.TestCase):
    def setUp(self):
        self.tests = [f"Class{name}/test{index}" for name, size in (("A", 9), ("B", 5), ("C", 4), ("D", 4), ("E", 1)) for index in range(size)]

    def test_the_parts_are_the_whole_suite_once_with_classes_undivided(self):
        parts = [inventory_part(self.tests, part, 3) for part in (1, 2, 3)]
        self.assertEqual(sorted(sum(parts, [])), sorted(self.tests))
        owners = [{test.split("/")[0] for test in part} for part in parts]
        self.assertFalse(owners[0] & owners[1] or owners[0] & owners[2] or owners[1] & owners[2])
        self.assertLessEqual(max(map(len, parts)) - min(map(len, parts)), 5)

    def test_the_division_does_not_depend_on_the_order_of_the_tests(self):
        self.assertEqual(inventory_part(self.tests, 2, 3), inventory_part(list(reversed(self.tests)), 2, 3))

    def test_impossible_parts_are_refused(self):
        for part, count in ((0, 3), (4, 3), (1, 6), (True, 3)):
            with self.subTest(part=part, count=count), self.assertRaises(ValueError):
                inventory_part(self.tests, part, count)
        for text in ("", "0/3", "4/3", "1/", "2 / 3", "a/b"):
            with self.subTest(text=text), self.assertRaises(ValueError):
                parse_part(text)
        self.assertEqual(parse_part("2/6"), (2, 6))

    def test_this_source_divides_into_six_even_parts(self):
        inventory = functional_inventory(Path(__file__).resolve().parents[2] / "UITests")
        sizes = [len(inventory_part(inventory, part, 6)) for part in range(1, 7)]
        self.assertEqual(sum(sizes), len(inventory))
        self.assertLessEqual(max(sizes) - min(sizes), 6)


class WorkflowTests(unittest.TestCase):
    def test_ios_yml_runs_exactly_the_parts_it_joins(self):
        text = (Path(__file__).resolve().parents[2] / ".github/workflows/ios.yml").read_text()
        lists = re.findall(r"'(\[\"1\"[^']*\])'", text)
        self.assertEqual([json.loads(value) for value in lists], [list("123456"), list("123456") + ["captures"]])
        self.assertIn("GRILLA_PARTS: '6'", text)
        self.assertIn("merge_native_parts.py --receipts NativeParts --parts 6 ", text)
        self.assertIn("name: native-part-${{ matrix.part }}", text)


class MergedReceiptTests(unittest.TestCase):
    def setUp(self):
        self.inventory = sorted(f"Class{name}/test{index}" for name in "ABCD" for index in range(3))
        self.receipts = {}
        for part in (1, 2):
            tests = inventory_part(self.inventory, part, 2)
            self.receipts[part] = dict(schemaVersion=1, repository=REPO, sourceSHA=SHA, runID=RUN, runAttempt="1", status="completed",
                                       exitCode=0, subprocessExitCode=0, timedOut=False, receivedSignal=None, scope="part",
                                       inventoryPart=f"{part}/2", scopeStatus="part-pass", expectedFunctionalTests=tests,
                                       requiredTestOutcomes={test: "passed" for test in tests}, elapsedSeconds=600.0)

    def merged(self):
        return merge(self.receipts, self.inventory, 2, "full", REPO, SHA, RUN, "3")

    def test_two_passed_parts_make_the_receipt_the_release_check_accepts(self):
        merged = self.merged()
        self.assertEqual(validate_scope_receipt(merged, REPO, SHA, 91, 3, self.inventory),
                         dict(scope="full", scopeStatus="full-functional-pass", functionalTestCount=12))
        self.assertIn("12 of 12 tests passed", report(merged))

    def test_a_part_of_an_earlier_attempt_counts_when_only_the_failed_part_ran_again(self):
        self.receipts[2]["runAttempt"] = "2"
        self.assertEqual(self.merged()["exitCode"], 0)

    def test_a_missing_failed_or_foreign_part_is_never_accepted(self):
        whole = copy.deepcopy(self.receipts)
        broken = [("exitCode", 124), ("exitCode", False), ("subprocessExitCode", 65), ("timedOut", True), ("receivedSignal", 15), ("sourceSHA", "b" * 40),
                  ("runID", "92"), ("repository", "other/repo"), ("inventoryPart", "1/2"), ("scope", "focused"), ("scopeStatus", "not-accepted"),
                  ("status", "running"), ("expectedFunctionalTests", []), ("requiredTestOutcomes", {}), ("schemaVersion", True)]
        for key, value in broken:
            with self.subTest(key=key, value=value):
                self.receipts = copy.deepcopy(whole)
                self.receipts[2][key] = value
                self.assertRejected()
        self.receipts = copy.deepcopy(whole)
        del self.receipts[1]
        self.assertRejected()
        self.assertIn("left no receipt", report(self.merged()))

    def assertRejected(self):
        merged = self.merged()
        self.assertEqual((merged["exitCode"], merged["scopeStatus"], merged["functionalInventoryVerified"]), (1, "not-accepted", False))
        with self.assertRaises(ValueError):
            validate_scope_receipt(merged, REPO, SHA, 91, 3, self.inventory)

    def test_failed_and_never_started_tests_are_named(self):
        tests = inventory_part(self.inventory, 1, 2)
        outcomes = self.receipts[1]["requiredTestOutcomes"]
        outcomes[tests[0]] = "failed"
        del outcomes[tests[1]]
        self.receipts[1].update(exitCode=65, subprocessExitCode=65, scopeStatus="not-accepted")
        text = report(self.merged())
        self.assertIn("10 of 12 tests passed", text)
        self.assertIn(f"failed (1):\n- {tests[0]}", text)
        self.assertIn(f"not-observed (1):\n- {tests[1]}", text)

    def test_a_test_that_passed_only_when_it_ran_again_is_listed(self):
        tests = inventory_part(self.inventory, 1, 2)
        self.assertNotIn("further attempt", report(self.merged()))
        self.receipts[1]["retriedTests"] = {tests[0]: ["failed", "passed"], "Other/test0": ["failed", "passed"]}
        merged = self.merged()
        self.assertEqual((merged["exitCode"], merged["retriedTests"]), (0, {tests[0]: ["failed", "passed"]}))
        self.assertIn(f"passed only on a further attempt (1):\n- {tests[0]}: failed, passed", report(merged))
        # One that failed twice is among the failures, not here.
        self.receipts[1]["requiredTestOutcomes"][tests[0]] = "failed"
        self.receipts[1]["retriedTests"] = {tests[0]: ["failed", "failed"]}
        self.assertNotIn("further attempt", report(self.merged()))

    def test_the_command_reads_downloaded_receipts_and_reports_through_its_exit_code(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "UITests").mkdir()
            (root / "UITests/All.swift").write_text("".join(
                f"final class Class{name}: XCTestCase {{ func test0(){{}} func test1(){{}} func test2(){{}} }}\n" for name in "ABCD"))
            for part, receipt in self.receipts.items():
                (root / f"in/native-part-{part}").mkdir(parents=True)
                (root / f"in/native-part-{part}/native-process-status.json").write_text(json.dumps(receipt))
            self.assertEqual(set(read_receipts(root / "in", 2)), {1, 2})
            command = [sys.executable, str(Path(__file__).with_name("merge_native_parts.py")), "--receipts", str(root / "in"), "--parts", "2",
                       "--inventory", str(root / "UITests"), "--scope", "full", "--output", str(root / "out.json"), "--summary", str(root / "summary.md")]
            environment = dict(GITHUB_REPOSITORY=REPO, GITHUB_SHA=SHA, GITHUB_RUN_ID=RUN, GITHUB_RUN_ATTEMPT="1")
            self.assertEqual(subprocess.run(command, env=environment, capture_output=True).returncode, 0)
            self.assertTrue(json.loads((root / "out.json").read_text())["functionalInventoryVerified"])
            self.assertIn("12 of 12", (root / "summary.md").read_text())
            (root / "in/native-part-2/native-process-status.json").write_text("{")
            self.assertEqual(subprocess.run(command, env=environment, capture_output=True).returncode, 1)


if __name__ == "__main__":
    unittest.main()
