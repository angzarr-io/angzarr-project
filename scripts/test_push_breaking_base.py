"""Tests for push_breaking_base.py (run: python3 -m unittest scripts/test_push_breaking_base.py).

push-check holds every pushed commit to `proto-breaking` against its merge
base with the remote's draft (DRAFT_BRANCH). The push that creates the draft
cannot be: the draft is not on the remote yet. That one push, and only it, is
held to the WIRE_BASELINE its own commit names. Each test runs the script as
push-check does.
"""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "push_breaking_base.py"

DRAFT = "spec/20261209-draft"
ZERO = "0" * 40
LOCAL = "a" * 40
REMOTE_TIP = "b" * 40
BASELINE = "c" * 40


def run(remote_ref: str, remote_sha: str, baseline: str = BASELINE) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [
            sys.executable,
            "-I",
            str(SCRIPT),
            "--remote", "origin",
            "--draft-branch", DRAFT,
            "--remote-ref", remote_ref,
            "--remote-sha", remote_sha,
            "--local-sha", LOCAL,
            "--baseline", baseline,
        ],
        capture_output=True,
        text=True,
        check=False,
    )


class PushBreakingBase(unittest.TestCase):
    def test_creating_the_draft_is_held_to_its_own_baseline_only(self) -> None:
        # The draft-cut push: the remote has no draft to compare with, so the
        # commit is its own merge base and proto-breaking holds it to the
        # baseline it names (and to no baseline move: the cut is that move).
        result = run(f"refs/heads/{DRAFT}", ZERO)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), LOCAL)

    def test_creating_the_draft_without_a_baseline_is_refused(self) -> None:
        # Without a WIRE_BASELINE the commit would be held to nothing at all.
        result = run(f"refs/heads/{DRAFT}", ZERO, baseline="")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertIn("WIRE_BASELINE", result.stderr)

    def test_a_push_to_the_existing_draft_compares_with_the_remote_draft(self) -> None:
        # The draft exists on the remote: today's rule, its merge base.
        result = run(f"refs/heads/{DRAFT}", REMOTE_TIP)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), f"origin/{DRAFT}")

    def test_a_new_branch_elsewhere_compares_with_the_remote_draft(self) -> None:
        # Creating any other branch is no draft cut: if the draft is missing
        # here, proto-breaking fails as it always has.
        result = run("refs/heads/feat/x", ZERO)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), f"origin/{DRAFT}")

    def test_creating_an_older_draft_compares_with_the_current_draft(self) -> None:
        # Only the justfile's DRAFT_BRANCH is cut this way.
        result = run("refs/heads/spec/20261101-draft", ZERO)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), f"origin/{DRAFT}")

    def test_a_tag_named_like_the_draft_compares_with_the_remote_draft(self) -> None:
        # The draft is a branch; a tag of the same name creates no draft.
        result = run(f"refs/tags/{DRAFT}", ZERO)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), f"origin/{DRAFT}")


if __name__ == "__main__":
    unittest.main()
