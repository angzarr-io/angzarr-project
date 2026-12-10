#!/usr/bin/env python3
"""The `base` push-check gives `proto-breaking` for one pushed ref
(docs/design/wire-versioning.md, section 5).

Every pushed commit is held to its merge base with the remote's draft
(``<remote>/<DRAFT_BRANCH>``), and to the WIRE_BASELINE it names. The one
exception is the push that creates the draft: the remote has no draft yet
(git reports the remote's sha as zeros for a ref it lacks), so that commit is
its own base, and proto-breaking holds it to its WIRE_BASELINE alone. Moving
the baseline is what cutting a draft does, so no move check applies. Such a
commit must name a baseline; without one it would be held to nothing.

Usage: push_breaking_base.py --remote R --draft-branch D --remote-ref REF
       --remote-sha SHA --local-sha SHA --baseline TEXT
Prints the base on stdout and exits 0, or exits 1 with the reason on stderr.
"""

from __future__ import annotations

import argparse
import sys


def breaking_base(
    remote: str, draft_branch: str, remote_ref: str, remote_sha: str, local_sha: str, baseline: str
) -> str:
    """The base for proto-breaking; ValueError when the push cannot be held."""
    creates_draft = remote_ref == f"refs/heads/{draft_branch}" and remote_sha.strip("0") == ""
    if not creates_draft:
        return f"{remote}/{draft_branch}"
    if not baseline.strip():
        raise ValueError(
            f"{remote_ref} creates the draft, and {local_sha} names no proto/WIRE_BASELINE to hold it to"
        )
    return local_sha


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    for name in ("remote", "draft-branch", "remote-ref", "remote-sha", "local-sha", "baseline"):
        parser.add_argument(f"--{name}", required=True)
    args = parser.parse_args(argv)
    try:
        base = breaking_base(
            args.remote, args.draft_branch, args.remote_ref, args.remote_sha, args.local_sha, args.baseline
        )
    except ValueError as err:
        print(f"push_breaking_base: {err}", file=sys.stderr)
        return 1
    print(base)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
