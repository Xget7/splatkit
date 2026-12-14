import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]

# Stands in for gh: each call answers with the run in the next line of $WAIT_STATES (status,
# conclusion and attempt, "-" for none, or "missing") and drops it; the last line repeats. The script's --jq
# filter runs for real through jq, so an expression gh would reject fails the test.
GH = """#!/usr/bin/env python3
import json
import os
import subprocess
import sys

args = sys.argv[1:]
url = [arg for arg in args[args.index("api") + 1:] if "/" in arg][0]
assert "workflows/ios.yml/runs" in url, url
with open(os.environ["WAIT_STATES"]) as states:
    lines = states.read().splitlines()
with open(os.environ["WAIT_STATES"], "w") as states:
    states.write("\\n".join(lines[1:]) + "\\n")
status, conclusion, attempt = (lines[0].split() + ["-", "-"])[:3]
conclusion = "" if conclusion == "-" else conclusion
run = {} if status == "missing" else {
    "status": status, "conclusion": conclusion, "run_attempt": int(attempt)}
response = json.dumps({"workflow_runs": [run]})
sys.stdout.write(subprocess.run(
    ["jq", "-r", args[args.index("--jq") + 1]], input=response,
    capture_output=True, text=True, check=True).stdout)
"""

SLEEP = """#!/usr/bin/env python3
"""


def wait(states, grace=60, timeout=600):
    """Run the wait on one workflow through the given states; returns the completed process."""
    with tempfile.TemporaryDirectory() as directory:
        tools = Path(directory) / "tools"
        tools.mkdir()
        for name, source in (("gh", GH), ("sleep", SLEEP)):
            tool = tools / name
            tool.write_text(source)
            tool.chmod(0o755)
        state_file = Path(directory) / "states"
        state_file.write_text("\n".join(states) + "\n")
        env = {
            **os.environ,
            "PATH": f"{tools}{os.pathsep}{os.environ['PATH']}",
            "GITHUB_REPOSITORY": "owner/repository",
            "WAIT_WORKFLOWS": "ios.yml",
            "WAIT_SHA": "abc123",
            "WAIT_STATES": str(state_file),
            "WAIT_RERUN_SECONDS": str(grace),
            "WAIT_TIMEOUT_SECONDS": str(timeout),
        }
        return subprocess.run(
            ["bash", str(SCRIPTS / "wait-for-checks.sh")],
            env=env, capture_output=True, text=True, timeout=30,
        )


class TestWaitForChecks(unittest.TestCase):
    def test_a_run_rerun_after_failing_is_waited_for(self):
        result = wait(["completed failure 1", "in_progress - 2", "completed success 2"])
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("All required workflows succeeded", result.stdout)

    def test_every_rerun_gets_its_own_grace(self):
        result = wait(["completed cancelled 1", "completed failure 2", "completed success 3"])
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_failed_run_nobody_reruns_fails_the_wait_after_the_grace(self):
        result = wait(["completed failure 1"], grace=0)
        self.assertEqual(result.returncode, 1)
        self.assertIn("ios.yml concluded failure on abc123", result.stdout)

    def test_a_rerun_that_fails_for_good_fails_the_wait(self):
        result = wait(["completed failure 1", "completed failure 2"], grace=0)
        self.assertEqual(result.returncode, 1)
        self.assertIn("ios.yml concluded failure on abc123", result.stdout)

    def test_a_run_that_does_not_exist_yet_is_waited_for(self):
        result = wait(["missing", "in_progress - 1", "completed success 1"])
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_a_run_that_stays_unfinished_times_out(self):
        result = wait(["in_progress - 1"], timeout=0)
        self.assertEqual(result.returncode, 1)
        self.assertIn("timed out waiting for: ios.yml(in_progress)", result.stdout)

    def test_a_wait_that_outlives_its_deadline_while_awaiting_a_rerun_times_out(self):
        result = wait(["completed failure 1"], grace=600, timeout=0)
        self.assertEqual(result.returncode, 1)
        self.assertIn("timed out waiting for: ios.yml(failure, awaiting a rerun)", result.stdout)


if __name__ == "__main__":
    unittest.main()
