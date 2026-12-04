#!/usr/bin/env python3
"""Import a curated VPet pack from a pinned, sparse Git worktree.

This tool does not clone, checkout or silently update upstream. See README.md for
the explicit partial-fetch workflow. Source PNG bytes and frame timing survive
the conversion unchanged. Only resource names and the manifest are generated.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import struct
import subprocess
import sys

PLANNED_COMMIT = "fe7276d66122e8da986fa799244bf1989edab41a"
REPOSITORY = "https://github.com/LorisYounger/VPet"
PHASES = ("start", "loop", "end", "single")
GENERATOR = "tools/assets/import_vpet.py"
FRAME_PATTERN = re.compile(r"_(\d+)_(\d+)\.png$", re.IGNORECASE)


def git(repo: Path, *args: str) -> bytes:
    return subprocess.check_output(["git", "-C", str(repo), *args])


def safe_path(value: str) -> PurePosixPath:
    path = PurePosixPath(value)
    if not value or path.is_absolute() or ".." in path.parts or "\\" in value:
        raise ValueError(f"Unsafe resource path: {value!r}")
    return path


def frame_number_and_duration(path: str) -> tuple[int, int]:
    match = FRAME_PATTERN.search(PurePosixPath(path).name)
    if not match:
        raise ValueError(f"Expected _frame_duration.png suffix: {path}")
    number, duration = map(int, match.groups())
    if duration <= 0:
        raise ValueError(f"Frame duration must be positive: {path}")
    return number, duration


def png_size(data: bytes) -> list[int]:
    if len(data) < 33 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("Expected a PNG with IHDR")
    width, height = struct.unpack(">II", data[16:24])
    if width == 0 or height == 0:
        raise ValueError("PNG dimensions must be positive")
    return [width, height]


def git_blob_sha(data: bytes) -> str:
    return hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()


def ordered_frames(paths: list[str]) -> list[str]:
    ordered = sorted(paths, key=lambda p: frame_number_and_duration(p)[0])
    numbers = [frame_number_and_duration(p)[0] for p in ordered]
    if not numbers or numbers != list(range(len(numbers))):
        raise ValueError(f"Frames must be a contiguous, unique sequence from zero: {numbers}")
    return ordered


def selected_frames(paths: list[str], groups: list[str] | None = None) -> list[str]:
    """Explicitly reviewed sub-sequences, e.g. FLA landing then FLB standing up.

    Keep strict numeric validation inside each group; never silently interleave
    two sequences whose frame numbers both start at zero.
    """
    if groups is None:
        return ordered_frames(paths)
    result = []
    for group in groups:
        result.extend(ordered_frames([p for p in paths if PurePosixPath(p).name.startswith(group + "_")]))
    if len(result) != len(paths) or len(set(result)) != len(paths) or set(result) != set(paths):
        raise ValueError("Reviewed frame groups must cover every source frame exactly once")
    return result


def tree_entries(repo: Path, commit: str) -> dict[str, str]:
    result = {}
    for row in git(repo, "ls-tree", "-rz", commit).split(b"\0"):
        if not row:
            continue
        metadata, path = row.split(b"\t", 1)
        mode, kind, oid = metadata.split()
        if kind == b"blob" and mode in (b"100644", b"100755"):
            result[path.decode("utf-8")] = oid.decode("ascii")
    return result


def checked_source(repo: Path, path: str, tree: dict[str, str]) -> bytes:
    safe_path(path)
    if path not in tree:
        raise ValueError(f"File absent from pinned tree: {path}")
    disk_path = repo / path
    if disk_path.is_symlink():
        raise ValueError(f"Source must not be a symlink: {path}")
    try:
        data = disk_path.read_bytes()
    except FileNotFoundError as error:
        raise ValueError(f"Sparse checkout is missing selected file: {path}") from error
    if git_blob_sha(data) != tree[path]:
        raise ValueError(f"Source differs from pinned Git blob: {path}")
    return data


def touch_regions(config: bytes) -> dict[str, list[int]]:
    result = {}
    for line in config.decode("utf-8-sig").splitlines():
        name = line.split(":|", 1)[0]
        if name not in ("touchhead", "touchbody"):
            continue
        values = dict(re.findall(r"([a-z]+)#([0-9]+):\|", line))
        result[{"touchhead": "head", "touchbody": "body"}[name]] = [
            int(values[field]) for field in ("px", "py", "sw", "sh")]
    if set(result) != {"head", "body"}:
        raise ValueError("Expected head and body touch regions in vup.lps")
    return result


def import_pack(repo: Path, ref: str, selection: dict, output: Path) -> dict:
    commit = git(repo, "rev-parse", "--verify", f"{ref}^{{commit}}").decode().strip()
    tree = tree_entries(repo, commit)
    source_root = str(safe_path(selection["sourceRoot"]))
    clips, resources, records = [], {}, []
    action_ids = set()
    for action in selection["actions"]:
        action_id = action["id"]
        if not re.fullmatch(r"[a-z][a-z0-9-]*", action_id) or action_id in action_ids:
            raise ValueError(f"Invalid or duplicate action ID: {action_id}")
        action_ids.add(action_id)
        if "aliasOf" in action:
            matching = [clip for clip in clips if clip["id"] == action["aliasOf"]]
            if not matching:
                raise ValueError(f"Alias must reference a previous action: {action_id}")
            for original in matching:
                alias = copy.deepcopy(original)
                alias.update(id=action_id, semantic=action["semantic"],
                             availability="fallback", aliasOf=action["aliasOf"], note=action["note"])
                clips.append(alias)
            continue
        for phase, directory in action["phases"].items():
            if phase not in PHASES:
                raise ValueError(f"Unsupported phase {phase}")
            relative = f"{source_root}/{safe_path(directory)}"
            # Curated paths have no info.lps overrides. Refuse a future override
            # until selection metadata is reviewed, rather than guessing it.
            ancestor = PurePosixPath(relative)
            while str(ancestor).startswith(source_root):
                if str(ancestor / "info.lps") in tree:
                    raise ValueError(f"Unreviewed metadata override: {ancestor}/info.lps")
                ancestor = ancestor.parent
            paths = [path for path in tree if str(PurePosixPath(path).parent) == relative
                     and path.lower().endswith(".png")]
            groups = action.get("frameGroups", {}).get(phase)
            paths = selected_frames(paths, groups)
            frames = []
            sizes = set()
            for ordinal, path in enumerate(paths):
                number, duration = frame_number_and_duration(path)
                data = checked_source(repo, path, tree)
                size = png_size(data)
                sizes.add(tuple(size))
                texture = f"textures/{action_id}/{phase}/{ordinal:04d}.png"
                resources[texture] = data
                digest = hashlib.sha256(data).hexdigest()
                frames.append({"texture": texture, "durationMs": duration,
                               "sourceSize": size, "trimOffset": [0, 0],
                               "sourceFrame": number, "sha256": digest})
                records.append({"texture": texture, "sourcePath": path,
                                "sourceBlob": tree[path], "sha256": digest,
                                "bytes": len(data)})
            if len(sizes) != 1:
                raise ValueError(f"Changing canvas size needs explicit alignment: {action_id}/{phase}")
            clips.append({"id": action_id, "phase": phase,
                          "loop": phase == "loop" or bool(action.get("repeatSingle", False)),
                          "semantic": action["semantic"], "availability": "original",
                          "sourceGraph": action["graph"], "sourceMood": action["mood"],
                          "sourceDirectory": relative, "frames": frames})

    for source, destination in {
        "README.md": "licenses/VPet-UPSTREAM-README.md",
        "LICENSE": "licenses/VPet-CODE-LICENSE.txt",
        "VPet-Simulator.Windows/mod/0000_core/pet/vup.lps": "source/vup.lps",
    }.items():
        resources[destination] = checked_source(repo, source, tree)

    manifest = {"schemaVersion": 1, "generatedBy": GENERATOR,
                "character": selection["character"], "displayName": selection["displayName"],
                "source": {"repository": REPOSITORY, "commit": commit,
                           "plannedCommit": PLANNED_COMMIT,
                           "matchesPlan": commit == PLANNED_COMMIT,
                           "codeLicense": "Apache-2.0", "assetLicense": "VPet original animation terms",
                           "licensePath": "licenses/VPet-UPSTREAM-README.md"},
                "clips": clips,
                "coordinateSystem": {"source": "top-left", "logicalSize": [500, 500]},
                "hitRegions": touch_regions(resources["source/vup.lps"]),
                "fallbacks": {"default": "idle", "listen": "idle"},
                "limitations": ["listen reuses idle; no dedicated listening or gaze asset",
                                "no lip sync or independent eye layers",
                                "contact anchors and physical effort poses remain uncalibrated"]}
    # The logical hit regions come from the pinned vup.lps (included verbatim).
    # No contact anchors are invented from a PNG bounding box.
    summary = {"sourceCommit": commit, "actionCount": len(action_ids),
               "clipCount": len(clips), "uniquePNGCount": len(records),
               "pngBytes": sum(row["bytes"] for row in records),
               "files": records}
    output.mkdir(parents=True, exist_ok=True)
    existing = output / "manifest.json"
    if existing.exists() and json.loads(existing.read_text()).get("generatedBy") != GENERATOR:
        raise ValueError("Refusing to overwrite a manifest created by another tool")
    resources["source-index.json"] = (json.dumps(summary, ensure_ascii=False, indent=2) + "\n").encode()
    resources["manifest.json"] = (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode()
    for path, data in resources.items():
        destination = output / path
        destination.parent.mkdir(parents=True, exist_ok=True)
        temporary = destination.with_name(destination.name + ".tmp")
        temporary.write_bytes(data)
        temporary.replace(destination)
    validate_pack(output)
    return {key: value for key, value in summary.items() if key != "files"}


def validate_pack(output: Path) -> dict:
    manifest = json.loads((output / "manifest.json").read_text())
    if manifest.get("schemaVersion") != 1 or not manifest.get("clips"):
        raise ValueError("Missing schemaVersion=1 or clips")
    seen, textures = set(), set()
    for clip in manifest["clips"]:
        key = (clip["id"], clip["phase"])
        if key in seen or clip["phase"] not in PHASES:
            raise ValueError(f"Duplicate or invalid clip: {key}")
        seen.add(key)
        if type(clip["loop"]) is not bool or not clip["frames"]:
            raise ValueError(f"Invalid clip metadata: {key}")
        for frame in clip["frames"]:
            if type(frame["durationMs"]) is not int or frame["durationMs"] <= 0:
                raise ValueError(f"Invalid duration in {key}")
            texture = str(safe_path(frame["texture"]))
            data = (output / texture).read_bytes()
            if png_size(data) != frame["sourceSize"] or frame["trimOffset"] != [0, 0]:
                raise ValueError(f"Wrong canvas/offset: {texture}")
            if hashlib.sha256(data).hexdigest() != frame["sha256"]:
                raise ValueError(f"PNG checksum mismatch: {texture}")
            textures.add(texture)
    expected = {str(path.relative_to(output)) for path in (output / "textures").rglob("*.png")}
    if textures != expected:
        raise ValueError(f"Unreferenced PNGs: {sorted(expected - textures)}")
    return {"clips": len(seen), "uniquePNGs": len(textures)}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    root = Path(__file__).resolve().parents[2]
    parser.add_argument("--source-repo", type=Path, default=root / "upstream/VPet")
    parser.add_argument("--ref", default=PLANNED_COMMIT)
    parser.add_argument("--selection", type=Path, default=Path(__file__).with_name("selection.json"))
    parser.add_argument("--output", type=Path, default=root / "phone/Resources/VPet")
    parser.add_argument("--check", action="store_true", help="Validate existing output without accessing upstream")
    parser.add_argument("--sparse-paths", action="store_true", help="Print reviewed sparse checkout paths")
    args = parser.parse_args()
    selection = json.loads(args.selection.read_text())
    if args.sparse_paths:
        paths = [f'/{selection["sourceRoot"]}/{directory}/'
                 for action in selection["actions"] for directory in action.get("phases", {}).values()]
        print("\n".join(paths + ["/README.md", "/LICENSE", "/VPet-Simulator.Windows/mod/0000_core/pet/vup.lps",
                                  "/VPet-Simulator.Core/Graph/GraphInfo.cs", "/VPet-Simulator.Core/Graph/PNGAnimation.cs"]))
        return
    result = validate_pack(args.output) if args.check else import_pack(args.source_repo, args.ref, selection, args.output)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        print(f"VPet import failed: {error}", file=sys.stderr)
        sys.exit(1)
