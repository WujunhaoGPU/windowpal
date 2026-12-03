#!/usr/bin/env python3
"""Build only this preview's original VPet assets from the selected fixed commit."""
import argparse
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import quote
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[3]
OUTPUT = Path(__file__).resolve().parent
REPO = ROOT / "upstream/VPet"
COMMIT = "fe7276d66122e8da986fa799244bf1989edab41a"
REMOTE = "https://github.com/LorisYounger/VPet.git"
PREFIX = "VPet-Simulator.Windows/mod/0000_core/pet/vup/WORK/RopeSkipping/Nomal"
sys.path.insert(0, str(ROOT / "tools/assets"))
from import_vpet import tree_entries, ordered_frames, frame_number_and_duration, png_size, git_blob_sha
from PIL import Image


def git(*args, **kwargs):
    return subprocess.check_output(["git", "-C", str(REPO), *args], **kwargs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="Fetch only the selected PNG blobs if missing")
    args = parser.parse_args()
    assert git("rev-parse", "HEAD").decode().strip() == COMMIT, "Preserve the selected source version"
    assert git("remote", "get-url", "origin").decode().strip() == REMOTE
    assert not git("status", "--porcelain"), "Preserve upstream working changes"
    tree = tree_entries(REPO, COMMIT)
    phases = {"start": PREFIX + "/A", "loop": PREFIX + "/B/1", "end": PREFIX + "/C"}
    paths = {phase: ordered_frames([p for p in tree if str(Path(p).parent) == directory and p.endswith(".png")])
             for phase, directory in phases.items()}
    for directory in phases.values():
        ancestor = Path(directory)
        while str(ancestor).startswith("VPet-Simulator.Windows/mod/0000_core/pet/vup"):
            assert str(ancestor / "info.lps") not in tree, "Review upstream overrides before import"
            ancestor = ancestor.parent
    blobs = sorted({tree[p] for group in paths.values() for p in group})
    env = dict(os.environ, GIT_NO_LAZY_FETCH="1")
    representatives = {tree[p]: p for group in paths.values() for p in group}
    def read_blob(item):
        oid, path = item
        result = subprocess.run(["git", "-C", str(REPO), "cat-file", "blob", oid],
                                env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if result.returncode == 0:
            data = result.stdout
        elif args.fetch:
            url = f"https://raw.githubusercontent.com/LorisYounger/VPet/{COMMIT}/{quote(path)}"
            with urlopen(url, timeout=30) as response:
                data = response.read()
        else:
            raise ValueError(f"Source blob unavailable locally; rerun with --fetch: {path}")
        assert git_blob_sha(data) == oid, f"Pinned Git blob mismatch: {path}"
        return oid, data
    with ThreadPoolExecutor(max_workers=4) as executor:
        blob_data = dict(executor.map(read_blob, representatives.items()))
    original = ROOT / "phone/Resources/VPet"
    phone_manifest = json.loads((original / "manifest.json").read_text())
    phone_index = json.loads((original / "source-index.json").read_text())
    happy = next(c for c in phone_manifest["clips"] if c["id"] == "happy")
    clips, records = [happy], []
    for frame in happy["frames"]:
        destination = OUTPUT / frame["texture"]
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(original / frame["texture"], destination)
        assert hashlib.sha256(destination.read_bytes()).hexdigest() == frame["sha256"]
        records.append(next(row for row in phone_index["files"] if row["texture"] == frame["texture"]))
    for phase, group in paths.items():
        frames = []
        for path in group:
            number, duration = frame_number_and_duration(path)
            data = blob_data[tree[path]]
            assert git_blob_sha(data) == tree[path]
            with Image.open(io.BytesIO(data)) as image:
                image.load()
                assert image.size == (1000, 1000)
            texture = f"textures/rope-skipping/{phase}/{number:04d}.png"
            destination = OUTPUT / texture
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_bytes(data)
            digest = hashlib.sha256(data).hexdigest()
            frames.append({"texture": texture, "durationMs": duration, "sourceSize": png_size(data),
                           "trimOffset": [0, 0], "sourceFrame": number, "sha256": digest})
            records.append({"texture": texture, "sourcePath": path, "sourceBlob": tree[path],
                            "sha256": digest, "bytes": len(data)})
        clips.append({"id": "rope-skipping", "phase": phase, "loop": phase == "loop",
                      "semantic": "rope-skipping", "availability": "original", "sourceGraph": "ropeskipping",
                      "sourceMood": "Nomal", "sourceDirectory": phases[phase], "frames": frames})
    for directory in ["licenses", "source"]:
        shutil.copytree(original / directory, OUTPUT / directory, dirs_exist_ok=True)
    manifest = {"schemaVersion": 1, "generatedBy": "previews/window-performance/assets/build_assets.py",
                "character": phone_manifest["character"], "displayName": phone_manifest["displayName"],
                "source": phone_manifest["source"], "clips": clips,
                "coordinateSystem": phone_manifest["coordinateSystem"],
                "limitations": ["Original PNG bytes and filename durations retained", "Physical cue timing requires separate validation"]}
    index = {"sourceCommit": COMMIT, "actionCount": 2, "clipCount": len(clips),
             "uniquePNGCount": len(records), "pngBytes": sum(r["bytes"] for r in records), "files": records}
    acquisition = {"verifiedAtUTC": datetime.now(timezone.utc).isoformat(), "remote": REMOTE,
                   "selectedCommit": COMMIT, "head": git("rev-parse", "HEAD").decode().strip(),
                   "checkoutChanged": False, "fullRepositoryDownloaded": False,
                   "selectedRopeBlobIDs": blobs, "explicitFetchRequested": args.fetch,
                   "acquisitionMethod": "Selected fixed-commit raw URLs when blob is absent; every byte checked against local Git tree SHA1",
                   "happySource": "phone/Resources/VPet (hash-identical pinned originals)"}
    for filename, value in [("manifest.json", manifest), ("source-index.json", index), ("acquisition.json", acquisition)]:
        (OUTPUT / filename).write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({k: v for k, v in index.items() if k != "files"}, ensure_ascii=False))


if __name__ == "__main__":
    main()
