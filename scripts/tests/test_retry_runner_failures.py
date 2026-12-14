import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]

NOT_ACQUIRED = "The job was not acquired by Runner of type hosted even after multiple attempts"
LOST = "The hosted runner lost communication with the server. Verify the runner machine is healthy."
SUPERSEDED = "Canceling since a higher priority waiting request for 'lint' exists"
STEP_FAILED = "Process completed with exit code 1."

# Stands in for gh with a scripted run: $RETRY_WORLD holds its attempt, its jobs and each job's
# annotations, and every rerun request is appended to $RETRY_POSTS. The script's --jq filters
# run for real through jq, so an expression gh would reject fails the test.
GH = """#!/usr/bin/env python3
import json
import os
import subprocess
import sys

args = sys.argv[1:]
method = args[args.index("--method") + 1] if "--method" in args else "GET"
url = [arg for arg in args[args.index("api") + 1:] if "/" in arg][0]
with open(os.environ["RETRY_WORLD"]) as world_file:
    world = json.load(world_file)
if method == "POST":
    assert url.endswith("/rerun-failed-jobs"), url
    with open(os.environ["RETRY_POSTS"], "a") as posts:
        posts.write(url + "\\n")
else:
    if url.endswith("/jobs?per_page=100"):
        response = {"jobs": world["jobs"]}
    elif "/check-runs/" in url:
        response = world["annotations"].get(url.split("/check-runs/")[1].split("/")[0], [])
    else:
        assert url.endswith("/actions/runs/42"), url
        response = {"run_attempt": world["attempt"]}
    expression = subprocess.run(
        ["jq", "-r", args[args.index("--jq") + 1]], input=json.dumps(response),
        capture_output=True, text=True)
    sys.stdout.write(expression.stdout)
    sys.exit(expression.returncode)
"""


def retry(jobs, annotations=None, attempt=1, env=None):
    """Run the retry decision on one scripted run; returns its output and the reruns requested."""
    with tempfile.TemporaryDirectory() as directory:
        tool = Path(directory) / "gh"
        tool.write_text(GH)
        tool.chmod(0o755)
        world = Path(directory) / "world"
        posts = Path(directory) / "posts"
        posts.touch()
        world.write_text(json.dumps(
            {"attempt": attempt, "jobs": jobs, "annotations": annotations or {}}))
        env = {
            **os.environ,
            "PATH": f"{directory}{os.pathsep}{os.environ['PATH']}",
            "GITHUB_REPOSITORY": "owner/repository",
            "RUN_ID": "42",
            "RETRY_WORLD": str(world),
            "RETRY_POSTS": str(posts),
            **(env or {}),
        }
        result = subprocess.run(
            ["bash", str(SCRIPTS / "retry-runner-failures.sh")],
            env=env, capture_output=True, text=True, timeout=30,
        )
        return result, posts.read_text().splitlines()


def job(number, conclusion, *notes):
    return {"id": number, "conclusion": conclusion}, {str(number): [{"message": n} for n in notes]}


class TestRetryRunnerFailures(unittest.TestCase):
    def test_a_job_that_got_no_runner_is_rerun(self):
        j, notes = job(1, "cancelled", NOT_ACQUIRED)
        result, posts = retry([j], notes)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(posts, ["repos/owner/repository/actions/runs/42/rerun-failed-jobs"])

    def test_a_job_that_lost_its_runner_is_rerun(self):
        j, notes = job(1, "failure", LOST)
        _, posts = retry([j], notes)
        self.assertEqual(len(posts), 1)

    def test_every_job_without_a_runner_is_rerun_in_one_request(self):
        first, first_notes = job(1, "cancelled", NOT_ACQUIRED)
        second, second_notes = job(2, "failure", LOST)
        _, posts = retry([first, second], {**first_notes, **second_notes})
        self.assertEqual(len(posts), 1)

    def test_a_job_that_failed_in_its_steps_is_left_alone(self):
        j, notes = job(1, "failure", STEP_FAILED)
        result, posts = retry([j], notes)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(posts, [])
        self.assertIn("0 job(s) lacked a runner and 1 failed otherwise", result.stdout)

    def test_a_run_cancelled_to_supersede_it_is_left_alone(self):
        j, notes = job(1, "cancelled", SUPERSEDED, NOT_ACQUIRED)
        _, posts = retry([j], notes)
        self.assertEqual(posts, [])

    def test_a_job_without_annotations_is_not_taken_for_one_without_a_runner(self):
        j, _ = job(1, "cancelled")
        _, posts = retry([j])
        self.assertEqual(posts, [])

    def test_a_run_that_also_failed_in_code_is_left_to_its_author(self):
        broken, broken_notes = job(1, "failure", STEP_FAILED)
        unstarted, unstarted_notes = job(2, "cancelled", NOT_ACQUIRED)
        _, posts = retry([broken, unstarted], {**broken_notes, **unstarted_notes})
        self.assertEqual(posts, [])

    def test_the_last_attempt_is_not_rerun(self):
        j, notes = job(1, "cancelled", NOT_ACQUIRED)
        result, posts = retry([j], notes, attempt=3)
        self.assertEqual(posts, [])
        self.assertIn("Attempt 3 of 3", result.stdout)

    def test_an_earlier_attempt_is_rerun(self):
        j, notes = job(1, "cancelled", NOT_ACQUIRED)
        _, posts = retry([j], notes, attempt=2)
        self.assertEqual(len(posts), 1)

    def test_the_attempt_limit_can_be_raised(self):
        j, notes = job(1, "cancelled", NOT_ACQUIRED)
        _, posts = retry([j], notes, attempt=3, env={"RETRY_RUN_ATTEMPTS": "4"})
        self.assertEqual(len(posts), 1)


if __name__ == "__main__":
    unittest.main()
