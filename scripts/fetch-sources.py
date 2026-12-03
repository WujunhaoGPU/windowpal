#!/usr/bin/env python3
"""Restore the source checkouts recorded for this robot without changing existing worktrees."""

import csv
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def git(directory, *args):
    return subprocess.check_output(
        ["git", "-C", str(directory), *args], text=True
    ).strip()


def verify(directory, entry):
    if Path(git(directory, "rev-parse", "--show-toplevel")).resolve() != directory.resolve():
        raise ValueError(f"{directory} is not an independent checkout")
    remote = git(directory, "remote", "get-url", "origin").removesuffix(".git")
    if remote != entry["url"].removesuffix(".git") or git(directory, "rev-parse", "HEAD") != entry["sha"]:
        raise ValueError(f"{directory} differs from the pinned source")
    if git(directory, "status", "--porcelain"):
        raise ValueError(f"{directory} contains local changes")


def main():
    with (ROOT / "references.tsv").open() as manifest:
        entries = list(csv.DictReader(manifest, delimiter="\t"))
    for entry in entries:
        directory = ROOT / entry["path"]
        if not directory.exists():
            directory.parent.mkdir(exist_ok=True)
            with tempfile.TemporaryDirectory(dir=directory.parent) as staging:
                repo = Path(staging) / "checkout"
                repo.mkdir()
                git(repo, "init", "--quiet")
                git(repo, "remote", "add", "origin", entry["url"])
                git(repo, "fetch", "--quiet", "--depth=1", "origin", entry["sha"])
                git(repo, "checkout", "--quiet", "--detach", entry["sha"])
                verify(repo, entry)
                os.rename(repo, directory)
        verify(directory, entry)
        print(f'{entry["name"]} {entry["sha"]}')


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as err:
        sys.exit(str(err))
