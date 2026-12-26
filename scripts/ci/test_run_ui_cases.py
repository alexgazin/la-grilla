#!/usr/bin/env python3
"""The shell-crash run with stand-ins for xcodebuild and simctl: real processes, signals and output."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest

HERE = Path(__file__).resolve().parent
CASES = ["ATests/testOne", "ATests/testTwo", "BTests/testThree", "BTests/testFour", "CTests/testFive"]
# Prints what XCTest prints. PLAN: {case: outcomes of its tries, one list per run}; "crash" is the shell's end, after which it hangs.
XCODEBUILD = r'''
import json, os, signal, sys, time
root = os.environ["STAND_IN"]
runs = os.path.join(root, "runs.jsonl")
number = sum(1 for _ in open(runs)) if os.path.exists(runs) else 0
open(runs, "a").write(json.dumps(sys.argv[1:]) + "\n")
plan = json.load(open(os.path.join(root, "plan.json")))
def end(*_):
    print("** TEST INTERRUPTED **", flush=True)
    sys.exit(75)
signal.signal(signal.SIGINT, signal.SIG_IGN if os.environ.get("STUBBORN") else end)
if number < int(os.environ.get("UNHEARD", "0")):
    print("LaGrillaUITests-Runner (36132) encountered an error (The test runner failed to initialize for UI testing. (Underlying Error: Timed out waiting for AX loaded notification))\n** TEST EXECUTE FAILED **", flush=True)
    sys.exit(65)
code = 0
for word in sys.argv[1:]:
    if not word.startswith("-only-testing:"): continue
    case = "/".join(word.split("/")[-2:]); name = "-[UITests." + case.replace("/", " ") + "]"
    outcomes = plan.get(case, [["passed"]])
    for outcome in outcomes[min(number, len(outcomes) - 1)]:
        print("Test Case '" + name + "' started.", flush=True)
        if outcome == "slow": time.sleep(30)
        if outcome == "crash":
            # One write: on a busy machine the interrupt came between the two lines.
            print("error = The system shell (SpringBoard:30624) probably crashed.\nTest Case '" + name + "' failed (38.741 seconds).", flush=True)
            time.sleep(30)
        print("Test Case '" + name + "' " + outcome + " (1.000 seconds).", flush=True)
        code = 65 if outcome == "failed" else 0 if outcome == "passed" else code
sys.exit(code)
'''
SIMCTL = '#!/bin/sh\necho "$@" >> "$STAND_IN/simctl.txt"\ncase "$2" in "$BROKEN") exit 1;; esac\n'
DRIVER = "import signal, sys, run_ui_cases as r; sys.exit(r.main(sys.argv[1:], [(signal.SIGINT, 1), (signal.SIGTERM, 1), (signal.SIGKILL, 2)]))"


class ShellCrashTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "xcodebuild.py").write_text(XCODEBUILD)
        (self.root / "xcrun").write_text(SIMCTL)
        (self.root / "xcrun").chmod(0o755)
        self.environment = dict(os.environ, STAND_IN=str(self.root), PYTHONPATH=str(HERE), BROKEN="none", PATH=str(self.root) + os.pathsep + os.environ["PATH"])

    def command(self):
        return ["DEVICE", "--", sys.executable, str(self.root / "xcodebuild.py"), *["-only-testing:UITests/" + case for case in CASES],
                "-retry-tests-on-failure", "-test-iterations", "2", "-resultBundlePath", "TestResults.xcresult", "test-without-building"]

    def invoke(self, plan, **extra):
        (self.root / "plan.json").write_text(json.dumps(plan))
        result = subprocess.run([sys.executable, "-c", DRIVER, *self.command()], capture_output=True, timeout=40, env=dict(self.environment, **extra))
        return result.returncode, result.stdout.decode(), result.stderr.decode()

    def runs(self):
        """[(cases, result bundle)] of every xcodebuild."""
        runs = []
        for line in (self.root / "runs.jsonl").read_text().splitlines():
            words = json.loads(line)
            runs.append(([word.split("/", 1)[1] for word in words if word.startswith("-only-testing:")], words[words.index("-resultBundlePath") + 1]))
        return runs

    def restarts(self):
        file = self.root / "simctl.txt"
        return file.read_text().splitlines() if file.exists() else []

    def test_without_a_crash_nothing_changes(self):
        code, output, _ = self.invoke({"ATests/testTwo": [["failed", "passed"]]})
        self.assertEqual((code, self.runs(), self.restarts()), (0, [(CASES, "TestResults.xcresult")], []))
        self.assertNotIn("simulator", output)

    def test_an_ordinary_failure_keeps_its_exit_code(self):
        code, _, _ = self.invoke({"CTests/testFive": [["failed", "failed"]]})
        self.assertEqual((code, len(self.runs()), self.restarts()), (65, 1, []))

    def test_after_a_crash_the_undecided_tests_run_on_a_restarted_simulator(self):
        code, output, errors = self.invoke({"ATests/testTwo": [["failed", "passed"]], "BTests/testThree": [["crash"], ["passed"]]})
        self.assertEqual(code, 0, output + errors)
        self.assertEqual(self.runs(), [(CASES, "TestResults.xcresult"), (CASES[2:], "TestResults-2.xcresult")])
        self.assertEqual(self.restarts(), ["simctl shutdown DEVICE", "simctl boot DEVICE", "simctl bootstatus DEVICE -b"])
        self.assertIn("** TEST INTERRUPTED **", output)  # xcodebuild ended by itself and could write its result bundle

    def test_a_test_that_failed_before_the_crash_is_not_forgotten(self):
        code, _, _ = self.invoke({"ATests/testOne": [["failed", "failed"]], "BTests/testFour": [["crash"], ["passed"]]})
        self.assertEqual(code, 1)
        self.assertEqual(self.runs()[1][0], CASES[3:])

    def test_a_first_try_before_the_crash_does_not_decide(self):
        code, _, _ = self.invoke({"BTests/testThree": [["failed", "crash"], ["passed"]]})
        self.assertEqual((code, self.runs()[1][0]), (0, CASES[2:]))

    def test_it_gives_up_after_two_restarts(self):
        code, output, _ = self.invoke({"BTests/testThree": [["crash"]]})
        self.assertEqual((code != 0, len(self.runs()), len(self.restarts())), (True, 3, 6))
        self.assertIn("(run 3): 3 tests are not decided", output)

    def test_a_simulator_that_does_not_come_back_ends_the_run(self):
        code, output, _ = self.invoke({"BTests/testThree": [["crash"]]}, BROKEN="bootstatus")
        self.assertEqual((code != 0, len(self.runs())), (True, 1))
        self.assertIn("did not come back", output)

    def test_an_xcodebuild_that_ignores_the_interrupt_is_ended(self):
        code, _, _ = self.invoke({"BTests/testThree": [["crash"], ["passed"]]}, STUBBORN="1")
        self.assertEqual((code, len(self.runs())), (0, 2))

    def test_a_simulator_that_never_answered_the_runner_starts_anew_with_all_tests(self):
        code, output, _ = self.invoke({}, UNHEARD="1")
        self.assertEqual((code, self.runs()), (0, [(CASES, "TestResults.xcresult"), (CASES, "TestResults-2.xcresult")]))
        self.assertEqual(len(self.restarts()), 3)
        self.assertIn("did not answer the test runner (run 1): 5 tests are not decided", output)

    def test_a_simulator_that_never_answers_fails(self):
        code, _, _ = self.invoke({}, UNHEARD="9")
        self.assertEqual((code, len(self.runs())), (65, 3))

    def supervised(self, plan, seconds):
        """Under run_native.py, as in the workflow."""
        (self.root / "plan.json").write_text(json.dumps(plan))
        required = [word for case in CASES for word in ("--require-test", case)]
        result = subprocess.run([sys.executable, str(HERE / "run_native.py"), "--timeout-seconds", str(seconds), "--interrupt-grace-seconds", "3", "--terminate-grace-seconds", "1",
                                 *required, "--log", str(self.root / "log.txt"), "--status", str(self.root / "status.json"), "--",
                                 sys.executable, "-c", DRIVER, *self.command()], capture_output=True, timeout=40, env=self.environment)
        return result.returncode, json.loads((self.root / "status.json").read_text())

    def test_the_receipt_counts_the_last_attempt_and_names_the_repeated_test(self):
        code, state = self.supervised({"BTests/testThree": [["crash"], ["passed"]]}, 30)
        self.assertEqual((code, set(state["requiredTestOutcomes"].values())), (0, {"passed"}))
        self.assertEqual(state["retriedTests"], {"BTests/testThree": ["failed", "passed"]})

    def test_the_end_of_the_time_starts_nothing_anew(self):
        began = time.monotonic()
        code, state = self.supervised({"BTests/testFour": [["slow"]]}, 2)
        self.assertEqual((code, state["timedOut"], len(self.runs()), self.restarts()), (124, True, 1, []))
        self.assertEqual(state["requiredTestOutcomes"]["CTests/testFive"], "not-observed")
        self.assertLess(time.monotonic() - began, 20)


if __name__ == "__main__":
    unittest.main(verbosity=2)
