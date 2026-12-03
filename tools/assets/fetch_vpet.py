#!/usr/bin/env python3
"""Fetch the authoritative default branch and only checkout reviewed VPet assets."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
import uuid

from import_vpet import PLANNED_COMMIT

REMOTE = "https://github.com/LorisYounger/VPet.git"


def run(*args, capture=True, input=None):
    result = subprocess.run(args, text=True, check=True, input=input,
                            stdout=subprocess.PIPE if capture else None)
    return result.stdout.strip() if capture else None


def main():
    root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-repo", type=Path, default=root / "upstream/VPet")
    parser.add_argument("--selection", type=Path, default=Path(__file__).with_name("selection.json"))
    parser.add_argument("--record", type=Path, default=Path(__file__).with_name("upstream-source.json"))
    args = parser.parse_args()
    remote_head = run("git", "ls-remote", "--symref", REMOTE, "HEAD")
    lines = remote_head.splitlines()
    default_ref = next(line.split()[1] for line in lines if line.startswith("ref:"))
    advertised_sha = next(line.split()[0] for line in lines if not line.startswith("ref:"))
    if not default_ref.startswith("refs/heads/"):
        raise SystemExit("Remote HEAD must identify a branch")
    repo = str(args.source_repo.resolve())
    if not args.source_repo.exists():
        run("git", "init", repo)
        run("git", "-C", repo, "remote", "add", "origin", REMOTE)
    if run("git", "-C", repo, "remote", "get-url", "origin") != REMOTE:
        raise SystemExit("Refusing to change an unrelated upstream checkout")
    if run("git", "-C", repo, "status", "--porcelain"):
        raise SystemExit("Upstream checkout has local changes; preserve them before refreshing")
    run("git", "-C", repo, "config", "remote.origin.promisor", "true")
    run("git", "-C", repo, "config", "remote.origin.partialclonefilter", "blob:none")
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    fixed_ref = f"refs/codex/vpet-assets-{stamp}-{uuid.uuid4().hex[:8]}"
    run("git", "-C", repo, "fetch", "--filter=blob:none", "--depth=1", "origin",
        f"{default_ref}:{fixed_ref}", capture=False)
    commit = run("git", "-C", repo, "rev-parse", f"{fixed_ref}^{{commit}}")
    selection = json.loads(args.selection.read_text())
    paths = [f'/{selection["sourceRoot"]}/{directory}/'
             for action in selection["actions"] for directory in action.get("phases", {}).values()]
    paths += ["/README.md", "/LICENSE", "/VPet-Simulator.Windows/mod/0000_core/pet/vup.lps",
              "/VPet-Simulator.Core/Graph/GraphInfo.cs", "/VPet-Simulator.Core/Graph/PNGAnimation.cs"]
    run("git", "-C", repo, "sparse-checkout", "init", "--no-cone")
    run("git", "-C", repo, "sparse-checkout", "set", "--no-cone", "--stdin",
        input="\n".join(paths) + "\n")
    run("git", "-C", repo, "checkout", "--detach", fixed_ref, capture=False)
    record = {"verifiedAtUTC": datetime.now(timezone.utc).isoformat(), "remote": REMOTE,
              "defaultRef": default_ref, "advertisedSHA": advertised_sha,
              "localFixedRef": fixed_ref, "fetchedSHA": commit,
              "headChangedDuringFetch": advertised_sha != commit,
              "plannedSHA": PLANNED_COMMIT, "matchesPlan": commit == PLANNED_COMMIT,
              "acquisition": "depth=1 blob:none partial fetch and selected sparse checkout",
              "objectsAvailableLocally": "commit, trees and selected sparse-checkout blobs",
              "fullRepositoryDownloaded": False, "sparsePaths": paths}
    args.record.parent.mkdir(parents=True, exist_ok=True)
    args.record.write_text(json.dumps(record, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({key: value for key, value in record.items() if key != "sparsePaths"}, indent=2))
    print(f"Import this acquired snapshot with: --ref {commit}")


if __name__ == "__main__":
    main()
