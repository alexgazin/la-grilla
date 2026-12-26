#!/usr/bin/env python3
"""Join the receipts of the UI suite's parts into the one receipt the release check reads.

83: ios.yml divides the iPhone suite between machines (native_scope.inventory_part), because one machine is cut off long
before the last test. Every part leaves the receipt run_native.py wrote. The suite is accepted only when each part of
this source and run finished by itself, each of its tests actually passed, and the parts together are exactly the
functional tests the source declares. Anything else exits 1 and names the tests that failed or never started.
"""
import argparse
import json
import os
from pathlib import Path
import sys
from native_scope import functional_inventory, inventory_part

RECEIPT = "native-process-status.json"


def read_receipts(directory, count):
    """{part: receipt} from `native-part-K/native-process-status.json`, as actions/download-artifact lays them out."""
    receipts = {}
    for part in range(1, count + 1):
        path = Path(directory) / f"native-part-{part}" / RECEIPT
        try:
            document = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        if isinstance(document, dict):
            receipts[part] = document
    return receipts


def part_problems(receipt, part, count, expected, repo, sha, run_id):
    """What keeps one part from being accepted, in words; empty when it is."""
    if receipt is None:
        return ["left no receipt: its machine never came or stopped before the tests"]
    problems = []
    for key, value in (("schemaVersion", 1), ("repository", repo), ("sourceSHA", sha), ("runID", str(run_id)),
                       ("scope", "part"), ("inventoryPart", f"{part}/{count}")):
        if receipt.get(key) != value or type(receipt.get(key)) is not type(value):
            problems.append(f"{key} is {receipt.get(key)!r}, not {value!r}")
    if receipt.get("expectedFunctionalTests") != expected:
        problems.append("its list of tests is not this source's")
    if receipt.get("timedOut") is not False:
        problems.append("ran out of time")
    if receipt.get("receivedSignal") is not None:
        problems.append("was stopped from outside")
    for key in ("exitCode", "subprocessExitCode"):
        if type(receipt.get(key)) is not int or receipt[key] != 0:
            problems.append(f"{key} {receipt.get(key)}")
    if receipt.get("status") != "completed" or receipt.get("scopeStatus") != "part-pass":
        problems.append(f"{receipt.get('status')}, {receipt.get('scopeStatus')}")
    return problems


def merge(receipts, inventory, count, scope, repo, sha, run_id, run_attempt):
    outcomes, retried, problems, summary = {}, {}, {}, []
    for part in range(1, count + 1):
        expected = inventory_part(inventory, part, count)
        receipt = receipts.get(part)
        recorded = (receipt or {}).get("requiredTestOutcomes")
        recorded = recorded if isinstance(recorded, dict) else {}
        attempts = (receipt or {}).get("retriedTests")
        attempts = attempts if isinstance(attempts, dict) else {}
        for test in expected:
            outcomes[test] = recorded.get(test, "not-observed")
            if isinstance(attempts.get(test), list):
                retried[test] = attempts[test]
        found = part_problems(receipt, part, count, expected, repo, sha, run_id)
        if found:
            problems[part] = found
        summary.append(dict(part=part, tests=len(expected), passed=sum(outcomes[test] == "passed" for test in expected),
                            runAttempt=(receipt or {}).get("runAttempt"), startedAtUTC=(receipt or {}).get("startedAtUTC"),
                            endedAtUTC=(receipt or {}).get("endedAtUTC"), elapsedSeconds=(receipt or {}).get("elapsedSeconds"),
                            problems=found))
    accepted = not problems and set(outcomes) == set(inventory) and all(value == "passed" for value in outcomes.values())
    return dict(schemaVersion=1, label="full-native-ui", repository=repo, sourceSHA=sha, runID=str(run_id),
                runAttempt=str(run_attempt), status="completed", exitCode=0 if accepted else 1,
                subprocessExitCode=0 if accepted else 1, timedOut=False, receivedSignal=None, scope=scope,
                scopeStatus="full-functional-pass" if accepted else "not-accepted", functionalInventoryVerified=accepted,
                expectedFunctionalTests=sorted(inventory), requiredTestOutcomes=dict(sorted(outcomes.items())),
                retriedTests=dict(sorted(retried.items())), parts=summary)


def report(merged):
    """The result in Markdown: one line per part, every test that did not pass, then those that passed only when they ran
    again (84: read them each time; the simulator loses a touch now and then, but a real race looks the same)."""
    outcomes = merged["requiredTestOutcomes"]
    passed = sum(value == "passed" for value in outcomes.values())
    lines = [f"iPhone UI suite: {passed} of {len(outcomes)} tests passed.", ""]
    for part in merged["parts"]:
        minutes = f", {part['elapsedSeconds'] / 60:.0f} min" if isinstance(part["elapsedSeconds"], (int, float)) else ""
        lines.append(f"- Part {part['part']}: {part['passed']} of {part['tests']}{minutes}" +
                     (": " + "; ".join(part["problems"]) if part["problems"] else ""))
    for outcome in sorted({value for value in outcomes.values() if value != "passed"}):
        names = [test for test, value in outcomes.items() if value == outcome]
        lines += ["", f"{outcome} ({len(names)}):"] + [f"- {name}" for name in names]
    second = {test: attempts for test, attempts in merged["retriedTests"].items() if outcomes.get(test) == "passed"}
    if second:
        lines += ["", f"passed only on a further attempt ({len(second)}):"]
        lines += [f"- {test}: {', '.join(map(str, attempts))}" for test, attempts in second.items()]
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--receipts", type=Path, required=True, help="Directory with native-part-K folders")
    parser.add_argument("--parts", type=int, required=True)
    parser.add_argument("--inventory", type=Path, required=True, help="The UITests directory of this source")
    parser.add_argument("--scope", choices=("full", "ui-only"), required=True)
    parser.add_argument("--output", type=Path, default=Path(RECEIPT))
    parser.add_argument("--summary", type=Path, help="Markdown file to append the result to")
    arguments = parser.parse_args()
    environment = {key: os.environ.get(key, "") for key in ("GITHUB_REPOSITORY", "GITHUB_SHA", "GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT")}
    if not all(environment.values()):
        parser.error("the workflow's repository, source, run and attempt must be set")
    merged = merge(read_receipts(arguments.receipts, arguments.parts), functional_inventory(arguments.inventory), arguments.parts,
                   arguments.scope, *environment.values())
    arguments.output.write_text(json.dumps(merged, indent=2, sort_keys=True) + "\n")
    text = report(merged)
    print(text)
    if arguments.summary:
        with arguments.summary.open("a") as output:
            output.write(text)
    return merged["exitCode"]


if __name__ == "__main__":
    sys.exit(main())
