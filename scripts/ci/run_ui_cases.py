#!/usr/bin/env python3
"""84 · Runs a selection of interface tests, and goes on with the rest when the simulator's system shell crashes.

    run_ui_cases.py <device id> -- xcodebuild -only-testing:Target/Class/test ... -resultBundlePath X.xcresult ... test-without-building

On 23 December the shell of one machine's simulator died while a test opened the app. A new one came up at once, but the test runner
never got an answer again: the 13 tests after it failed on every try after 150 seconds each ("Timed out while setting device orientation"),
65 minutes of the machine. Nothing in a test can prevent that. So the run ends at the crash, the simulator starts anew, and a new xcodebuild
with a result bundle of its own takes the test that crashed and those that were not decided yet. The log holds all of it one after another:
the last attempt counts (`native_scope.observed_outcomes`), and run_native.py names every test that needed more than one.

The same evening another simulator, minutes after its first boot, did not answer the test runner at all: "Timed out waiting for AX loaded
notification", and xcodebuild ended before the first test. It starts anew too.
"""
import os
import re
import signal
import subprocess
import sys
import threading
from native_scope import observed_attempts

# Only this line says it. "kAXErrorServerNotFound" also stands in the log of tests that pass.
CRASH = re.compile(rb"The system shell \(SpringBoard:\d+\) probably crashed")
UNHEARD = "The test runner failed to initialize for UI testing"
RESTARTS = 2
# After an interrupt xcodebuild still writes its result bundle: the recordings of the tests before the crash.
PATIENCE = [(signal.SIGINT, 120), (signal.SIGTERM, 20), (signal.SIGKILL, 10)]


def say(text):
    sys.stdout.buffer.write((text + "\n").encode())
    sys.stdout.buffer.flush()


def run_once(command, patience):
    """One xcodebuild with its output passed on: (exit code, whether the shell crashed, the output before the crash)."""
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    crashed, before = threading.Event(), []

    def copy():
        for line in process.stdout:
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()
            if CRASH.search(line):
                crashed.set()
            if not crashed.is_set():
                before.append(line)

    reader = threading.Thread(target=copy, daemon=True)
    reader.start()
    while process.poll() is None:
        if crashed.wait(0.5):
            for number, seconds in patience:
                if process.poll() is None:
                    process.send_signal(number)
                    try:
                        process.wait(seconds)
                    except subprocess.TimeoutExpired:
                        pass
    reader.join(5)
    code = process.returncode
    return (128 - code if code < 0 else code), crashed.is_set(), b"".join(before).decode(errors="replace")


def undecided(cases, output, tries):
    """(the cases to run again, whether one of the others failed for good)."""
    attempts, rest, failed = observed_attempts(output), [], False
    for case in cases:
        ended = attempts.get("/".join(case.split("/")[-2:]), [])
        if ended and ended[-1] == "passed":
            continue
        if None not in ended and len(ended) >= tries:
            failed = True
        else:
            rest.append(case)
    return rest, failed


def with_cases(command, cases, run):
    """The same command for `cases`, with a result bundle of its own."""
    words, bundle = [], False
    for word in command:
        if word.startswith("-only-testing:"):
            if word.split(":", 1)[1] not in cases:
                continue
        elif bundle:
            stem, suffix = os.path.splitext(word)
            word = f"{stem}-{run}{suffix}"
        bundle = word == "-resultBundlePath"
        words.append(word)
    return words


def restart_simulator(device):
    steps = [(120, ["shutdown", device]), (120, ["boot", device]), (int(os.environ.get("GRILLA_BOOT_SECONDS", "300")), ["bootstatus", device, "-b"])]
    code = 0
    for seconds, words in steps:
        try:
            code = subprocess.run(["xcrun", "simctl", *words], timeout=seconds, stderr=subprocess.STDOUT).returncode
        except subprocess.TimeoutExpired:
            code = 124
    return code == 0  # The last one counts: "shutdown" and "boot" also complain when there is nothing to do.


def main(arguments, patience=PATIENCE):
    if len(arguments) < 3 or arguments[1] != "--":
        sys.exit(__doc__)
    device, original = arguments[0], arguments[2:]
    # run_native.py interrupts the whole group when the time is up: xcodebuild ends by itself, and nothing starts anew.
    stopped = []
    for number in (signal.SIGINT, signal.SIGTERM):
        signal.signal(number, lambda number, _: stopped.append(number))
    cases = [word.split(":", 1)[1] for word in original if word.startswith("-only-testing:")]
    tries = int(original[original.index("-test-iterations") + 1]) if "-test-iterations" in original else 1
    command, failed, code = original, False, 1
    for run in range(1, RESTARTS + 2):
        code, crashed, output = run_once(command, patience)
        unheard = not crashed and code != 0 and UNHEARD in output  # xcodebuild has ended by itself
        if stopped or not (crashed or unheard):
            break
        cases, lost = undecided(cases, output, tries)
        failed, code = failed or lost, code or 1
        what = "The simulator did not answer the test runner" if unheard else "The simulator's system shell crashed"
        say(f"{what} (run {run}): {len(cases)} tests are not decided.")
        if run > RESTARTS or not cases:
            break
        if not restart_simulator(device) or stopped:
            say("The simulator did not come back.")
            break
        command = with_cases(original, set(cases), run + 1)
        say("The simulator started anew. Again: " + ", ".join(cases))
    return code or int(failed)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
