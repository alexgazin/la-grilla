#!/usr/bin/env python3
"""Actual XCTest inventory and source/run-correlated native scope receipts."""
from pathlib import Path
import re

OPT_IN_DIAGNOSTICS = {"AudioRuntimeContinuityTests/testDiagnosticOnlyFreshInputLifecycleControls"}
# 61 · The iPad layout (BUILD61_DESIGN §4.10): these classes run on the iPad simulators of the `ipad` job in
# ios.yml, which requires each of their tests to pass there. The iPhone run leaves them out of its inventory.
# 66: Build66iPadUITests (sidebar, number keys) joins them; ios.yml lists both classes in the ipad job and skips both
# on iPhone.
IPAD_ONLY_CLASSES = {"Build61iPadUITests", "Build66iPadUITests"}


def _declared_tests(directory):
    """Every Class/testMethod declared by an XCTestCase class in the directory."""
    tests = set()
    for path in sorted(Path(directory).glob("*.swift")):
        # UI test declarations are standard XCTestCase classes. Strip comments
        # so examples in documentation cannot create an expected test case.
        source = re.sub(r"/\*.*?\*/|//[^\n]*", "", path.read_text(), flags=re.S)
        classes = list(re.finditer(r"\bclass\s+(\w+)\s*:\s*XCTestCase\b", source))
        for index, declaration in enumerate(classes):
            name = declaration[1]
            if name == "ScreenshotTests":
                continue  # Capture-only methods are separate from functional acceptance.
            body = source[declaration.end():classes[index + 1].start() if index + 1 < len(classes) else len(source)]
            tests.update(name + "/" + method for method in re.findall(r"\bfunc\s+(test\w+)\s*\(", body))
    return tests


def functional_inventory(directory):
    tests = {test for test in _declared_tests(directory) if test.split("/", 1)[0] not in IPAD_ONLY_CLASSES}
    tests -= OPT_IN_DIAGNOSTICS
    if not tests:
        raise ValueError("No functional XCTest inventory found in the selected source.")
    return sorted(tests)


def ipad_inventory(directory):
    """The tests the `ipad` job requires on the iPad simulators."""
    tests = {test for test in _declared_tests(directory) if test.split("/", 1)[0] in IPAD_ONLY_CLASSES}
    if not tests:
        raise ValueError("No iPad XCTest inventory found in the selected source.")
    return sorted(tests)


def inventory_part(tests, part, count):
    """The functional tests that part `part` of `count` runs (parts are counted from 1).

    83: one machine needs over five hours for the whole suite and its job is cut off after 95 minutes, so two thirds of
    the tests never started. ios.yml runs the parts side by side. A class is never divided; the largest go first, each to
    the part with the fewest tests, so every checkout of one source divides the suite the same way.
    """
    if type(part) is not int or type(count) is not int or not 1 <= part <= count:
        raise ValueError("A part of the suite is a number from 1 to the count of parts.")
    sizes = {}
    for test in tests:
        name = test.split("/", 1)[0]
        sizes[name] = sizes.get(name, 0) + 1
    if len(sizes) < count:
        raise ValueError("There are more parts than test classes.")
    loads, owner = [0] * count, {}
    for name, size in sorted(sizes.items(), key=lambda item: (-item[1], item[0])):
        lightest = min(range(count), key=lambda index: (loads[index], index))
        loads[lightest] += size
        owner[name] = lightest + 1
    return sorted(test for test in tests if owner[test.split("/", 1)[0]] == part)


def parse_part(value):
    """"2/6" as (2, 6)."""
    match = re.fullmatch(r"([1-9]\d?)/([1-9]\d?)", value)
    if not match or int(match[1]) > int(match[2]):
        raise ValueError("A part of the suite is written like 2/6.")
    return int(match[1]), int(match[2])


TIME_EXCEEDED = "time-allowance-exceeded"
_CASE_LINE = re.compile(r"(?P<head>^[ \t]*)?Test Case '-\[(?P<suite>[^\s\]]+) (?P<method>[^\]\s]+)\]' "
                        r"(?P<word>started|passed|failed|skipped|exceeded execution time allowance\b)", re.M)


def observed_attempts(output):
    """{Class/testMethod: [the outcome of each attempt]}; None for an attempt whose end the log does not show.

    84: ios.yml lets xcodebuild run a failed test a second time (`-retry-tests-on-failure -test-iterations 2`), because
    the simulator loses about one touch in some hundreds: on 23 December it attached its touch screen again under a
    finger and cancelled the tap (part of 642 gestures of build 83's run). Both attempts stay in the log.
    """
    attempts = {}
    for match in _CASE_LINE.finditer(output):
        word = match["word"]
        if word.startswith("exceeded"):
            # Match actual raw-log protocol lines, not quoted examples or prose.
            if match["head"] is None:
                continue
            word = TIME_EXCEEDED
        tries = attempts.setdefault(match["suite"].rsplit(".", 1)[-1] + "/" + match["method"], [])
        if word == "started":
            tries.append(None)
        elif tries and tries[-1] is None:
            tries[-1] = word
        elif tries and TIME_EXCEEDED in (word, tries[-1]):
            # XCTest can emit an explicit allowance violation and then a late PASS for that same attempt. Its terminal
            # label cannot erase the budget failure.
            tries[-1] = TIME_EXCEEDED
        else:
            tries.append(word)
    return attempts


def observed_outcomes(output):
    """{Class/testMethod: the outcome that counts}: the last attempt that ended."""
    return {test: ended[-1] for test, tries in observed_attempts(output).items() if (ended := [outcome for outcome in tries if outcome])}


def retried_tests(output):
    """{Class/testMethod: [outcomes]} of the tests that needed more than one attempt."""
    return {test: [outcome or "not-finished" for outcome in tries] for test, tries in sorted(observed_attempts(output).items()) if len(tries) > 1}


def validate_scope_receipt(document, repo, sha, run_id, run_attempt, expected_tests):
    def require(condition, message):
        if not condition:
            raise ValueError(message)
    require(isinstance(document, dict) and type(document.get("schemaVersion")) is int and document["schemaVersion"] == 1, "Native scope receipt is missing or unsupported.")
    for key, expected in (("repository", repo), ("sourceSHA", sha), ("runID", str(run_id)), ("runAttempt", str(run_attempt))):
        require(document.get(key) == expected, "Native scope receipt does not match its source/run/attempt.")
    require(document.get("status") == "completed" and type(document.get("exitCode")) is int and document["exitCode"] == 0 and type(document.get("subprocessExitCode")) is int and document["subprocessExitCode"] == 0 and document.get("timedOut") is False and document.get("receivedSignal") is None, "Native process did not complete successfully.")
    require(document.get("scope") in ("full", "ui-only") and document.get("scopeStatus") == "full-functional-pass" and document.get("functionalInventoryVerified") is True, "Native artifact does not declare verified full functional scope.")
    expected = set(expected_tests)
    recorded = document.get("expectedFunctionalTests")
    require(expected and isinstance(recorded, list) and all(isinstance(item, str) for item in recorded) and len(recorded) == len(set(recorded)) and set(recorded) == expected, "Native functional inventory does not match this exact source.")
    outcomes = document.get("requiredTestOutcomes")
    require(isinstance(outcomes, dict) and all(outcomes.get(identifier) == "passed" for identifier in expected), "A required functional test did not actually pass; zero-test and skipped success are not acceptance.")
    return {"scope": document["scope"], "scopeStatus": document["scopeStatus"], "functionalTestCount": len(expected)}


if __name__ == "__main__":
    import sys
    # `native_scope.py --ipad-inventory UITests` prints the iPad job's required tests, one per line.
    if len(sys.argv) == 3 and sys.argv[1] == "--ipad-inventory":
        print("\n".join(ipad_inventory(sys.argv[2])))
    # `native_scope.py --part-classes 2/6 UITests` prints the classes of that part of the iPhone suite, one per line.
    elif len(sys.argv) == 4 and sys.argv[1] == "--part-classes":
        selected = inventory_part(functional_inventory(sys.argv[3]), *parse_part(sys.argv[2]))
        print("\n".join(sorted({test.split("/", 1)[0] for test in selected})))
    else:
        raise SystemExit("usage: native_scope.py --ipad-inventory <UITests directory> | --part-classes <K/N> <UITests directory>")
