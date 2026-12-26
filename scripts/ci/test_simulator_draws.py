import os, pathlib, subprocess, tempfile, unittest

SCRIPT = pathlib.Path(__file__).with_name("simulator_draws.sh")
# Each launch takes the next word: "stays" is a live process, "closes" one that has ended, "refuses" a failed launch.
STUB = """#!/bin/bash
echo "$*" >> "$CALLS"
case "$2" in
launch) N=$(grep -c '^simctl launch' "$CALLS"); W=$(echo $LAUNCHES | cut -d' ' -f$N)
  if [ "$W" = refuses ]; then exit 1; fi
  if [ "$W" = stays ]; then sleep 30 >/dev/null 2>&1 & echo "com.alexgazin.LaGrilla: $!"; exit 0; fi
  true & P=$!; wait $P; echo "com.alexgazin.LaGrilla: $P";;
bootstatus) exit ${BOOT:-0};;
esac
"""


class SimulatorDraws(unittest.TestCase):
    def look(self, launches, **extra):
        with tempfile.TemporaryDirectory() as folder:
            folder = pathlib.Path(folder)
            stub = folder / "xcrun"; stub.write_text(STUB); stub.chmod(0o755)
            calls, output = folder / "calls", folder / "output"; output.touch()
            done = subprocess.run(["bash", str(SCRIPT), "DEVICE", "0.2"], capture_output=True, text=True, timeout=30,
                                  env=dict(os.environ, PATH=f"{folder}:{os.environ['PATH']}", CALLS=str(calls), LAUNCHES=launches, GITHUB_OUTPUT=str(output), **extra))
            self.assertEqual(done.returncode, 0, done.stderr)
            return output.read_text(), [line.split()[1] for line in calls.read_text().splitlines()]

    def test_an_app_that_stays_open_costs_one_look(self):
        self.assertEqual(self.look("stays"), ("", ["launch", "terminate"]))

    def test_a_restart_that_helps_is_enough(self):
        self.assertEqual(self.look("closes stays"), ("", ["launch", "spawn", "shutdown", "boot", "bootstatus", "launch", "terminate"]))

    def test_an_app_that_closes_twice_stops_the_cases(self):
        self.assertEqual(self.look("closes closes")[0], "broken=1\n")

    def test_other_trouble_decides_nothing(self):
        self.assertEqual(self.look("refuses"), ("", ["launch"]))
        self.assertEqual(self.look("closes stays", BOOT="1")[0], "")


if __name__ == "__main__":
    unittest.main()
