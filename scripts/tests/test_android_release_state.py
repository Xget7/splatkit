import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "android-release-state.sh"
GRADLE = Path("packages/splatkit-android/build.gradle.kts")
NO_COMMIT = "0" * 40
GIT_IDENTITY = {
    "GIT_AUTHOR_NAME": "test", "GIT_AUTHOR_EMAIL": "test@example.com",
    "GIT_COMMITTER_NAME": "test", "GIT_COMMITTER_EMAIL": "test@example.com",
}


@unittest.skipUnless(SCRIPT.is_file(), "release.yml and its script stay in the monorepo")
class AndroidReleaseStateTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.repo = Path(self.directory.name) / "repo"
        self.repo.mkdir()
        self.git("init", "--quiet")

    def tearDown(self):
        self.directory.cleanup()

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.repo, check=True, capture_output=True,
                              text=True, env={**os.environ, **GIT_IDENTITY}).stdout.strip()

    def commit(self, version, message):
        path = self.repo / GRADLE
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(
            f'mavenPublishing {{\n  coordinates("io.github.xget7", "splatkit-android", "{version}")\n}}\n'
            f"// {message}\n")
        self.git("add", ".")
        self.git("commit", "--quiet", "-m", message)
        return self.git("rev-parse", "HEAD")

    def run_script(self, event, before="", cwd=None):
        return subprocess.run(["bash", str(SCRIPT), event, before], cwd=cwd or self.repo,
                              capture_output=True, text=True)

    def state(self, event, before="", cwd=None):
        result = self.run_script(event, before, cwd)
        self.assertEqual(result.returncode, 0, result.stderr)
        return dict(line.split("=", 1) for line in result.stdout.splitlines())

    def test_a_push_of_several_commits_compares_with_the_commit_before_the_push(self):
        before = self.commit("0.1.0-beta.3", "previous release")
        self.commit("0.1.0-beta.4", "bump Android")
        self.commit("0.1.0-beta.4", "bump React Native")
        self.assertEqual(self.state("push", before), {"version": "0.1.0-beta.4", "new": "true"})

    def test_a_shallow_checkout_fetches_the_commit_before_the_push(self):
        before = self.commit("0.1.0-beta.4", "release")
        self.commit("0.1.0-beta.4", "docs")
        self.commit("0.1.0-beta.4", "more docs")
        checkout = Path(self.directory.name) / "checkout"
        subprocess.run(["git", "clone", "--quiet", "--depth", "2", f"file://{self.repo}",
                        str(checkout)], check=True, capture_output=True)
        self.assertEqual(self.state("push", before, cwd=checkout)["new"], "false")

    def test_a_push_that_keeps_the_version_releases_nothing(self):
        self.commit("0.1.0-beta.4", "release")
        before = self.commit("0.1.0-beta.4", "docs")
        self.commit("0.1.0-beta.4", "more docs")
        self.assertEqual(self.state("push", before), {"version": "0.1.0-beta.4", "new": "false"})

    def test_without_a_previous_commit_the_parent_decides(self):
        self.commit("0.1.0-beta.3", "previous release")
        self.commit("0.1.0-beta.4", "bump")
        self.assertEqual(self.state("push", NO_COMMIT)["new"], "true")
        self.assertEqual(self.state("push")["new"], "true")

    def test_an_unreadable_previous_version_fails_instead_of_releasing(self):
        (self.repo / "README").write_text("before the library\n")
        self.git("add", ".")
        self.git("commit", "--quiet", "-m", "no Android library yet")
        before = self.git("rev-parse", "HEAD")
        self.commit("0.1.0-beta.4", "add the library")
        result = self.run_script("push", before)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("new=", result.stdout)
        self.assertIn("cannot read the splatkit-android version", result.stderr)

    def test_a_manual_run_always_releases(self):
        self.commit("0.1.0-beta.4", "release")
        before = self.commit("0.1.0-beta.4", "docs")
        self.assertEqual(self.state("workflow_dispatch", before)["new"], "true")


if __name__ == "__main__":
    unittest.main()
