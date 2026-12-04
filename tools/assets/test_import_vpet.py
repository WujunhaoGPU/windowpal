#!/usr/bin/env python3
"""Conversion boundary tests and contract checks against the bundled real pack."""
import copy
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from import_vpet import (PLANNED_COMMIT, checked_source, frame_number_and_duration,
                         git_blob_sha, ordered_frames, selected_frames, png_size, safe_path,
                         touch_regions, validate_pack)

ROOT = Path(__file__).resolve().parents[2]
PACK = ROOT / "phone/Resources/VPet"


class ConversionBoundaries(unittest.TestCase):
    def test_numeric_order_does_not_sort_by_duration_or_lexical_name(self):
        paths = [f"pose_{n}_{ms}.png" for n, ms in [(2, 250), (0, 375), (1, 125)]]
        ordered = ordered_frames(paths)
        self.assertEqual([frame_number_and_duration(p) for p in ordered],
                         [(0, 375), (1, 125), (2, 250)])

    def test_duplicate_missing_or_nonzero_first_frame_is_rejected(self):
        for paths in [["a_0_125.png", "b_0_250.png"],
                      ["a_0_125.png", "a_2_125.png"], ["a_1_125.png"], []]:
            with self.subTest(paths=paths), self.assertRaises(ValueError):
                ordered_frames(paths)

    def test_reviewed_landing_and_stand_up_groups_do_not_interleave(self):
        paths = ["FLA_0_125.png", "FLB_0_125.png", "FLA_1_500.png", "FLB_1_125.png"]
        self.assertEqual(selected_frames(paths, ["FLA", "FLB"]), [paths[0], paths[2], paths[1], paths[3]])
        with self.assertRaises(ValueError): selected_frames(paths, ["FLA"])
        with self.assertRaises(ValueError): selected_frames(paths, ["FLA", "FLA", "FLB"])

    def test_malformed_or_zero_duration_is_rejected(self):
        for path in ["frame.png", "frame_000_0.png", "frame_001_-100.png"]:
            with self.subTest(path=path), self.assertRaises(ValueError):
                frame_number_and_duration(path)

    def test_traversal_is_rejected(self):
        for path in ["../x.png", "/tmp/x.png", "a/../../x.png", "a\\x.png", ""]:
            with self.subTest(path=path), self.assertRaises(ValueError):
                safe_path(path)

    def test_modified_source_is_rejected_before_copying(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "source.png").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "differs from pinned"):
                checked_source(root, "source.png", {"source.png": git_blob_sha(b"original")})

    def test_touch_regions_are_parsed_from_source(self):
        config = b"touchhead:|px#1:|py#2:|sw#3:|sh#4:|\ntouchbody:|px#5:|py#6:|sw#7:|sh#8:|"
        self.assertEqual(touch_regions(config), {"head": [1, 2, 3, 4], "body": [5, 6, 7, 8]})
        with self.assertRaises(ValueError):
            touch_regions(b"")


@unittest.skipUnless((PACK / "manifest.json").exists(), "Import the real pack first")
class RealPackContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.manifest = json.loads((PACK / "manifest.json").read_text())
        cls.index = json.loads((PACK / "source-index.json").read_text())

    def test_bundle_integrity_and_pinned_commit(self):
        self.assertEqual(self.manifest["source"]["commit"], PLANNED_COMMIT)
        self.assertEqual(validate_pack(PACK), {"clips": 79, "uniquePNGs": 546})

    def test_all_requested_actions_and_original_phase_boundaries(self):
        groups = {}
        for clip in self.manifest["clips"]:
            groups.setdefault(clip["id"], []).append(clip["phase"])
        self.assertEqual(set(groups), {"idle", "walk-left", "walk-right", "pat", "think", "sleep",
                                       "happy", "listen", "climb-left", "climb-right", "rope-skipping",
             "climb-top-left", "climb-top-right", "fall-left", "fall-right", "walk-fast-left", "walk-fast-right",
             "hide-left-main", "hide-left-rise", "hide-right-main", "hide-right-rise", "squat", "clean",
             "water", "bubbles", "touch-body", "raised", "raised-moving", "music"})
        for action, phases in groups.items():
            self.assertEqual(phases, ["single"] if action in {"idle", "happy", "listen", "raised-moving"}
                             else ["start", "loop", "end"])

    def test_each_png_matches_its_recorded_git_blob_and_duration(self):
        frames = {f["texture"]: f for c in self.manifest["clips"] for f in c["frames"]}
        for item in self.index["files"]:
            data = (PACK / item["texture"]).read_bytes()
            with self.subTest(texture=item["texture"]):
                self.assertEqual(git_blob_sha(data), item["sourceBlob"])
                self.assertEqual(hashlib.sha256(data).hexdigest(), item["sha256"])
                self.assertEqual(len(data), item["bytes"])
                number, duration = frame_number_and_duration(item["sourcePath"])
                self.assertEqual(frames[item["texture"]]["durationMs"], duration)
                self.assertEqual(frames[item["texture"]]["sourceFrame"], number)
                self.assertEqual(png_size(data), [1000, 1000])

    def test_variable_frame_durations_are_preserved(self):
        idle = next(c for c in self.manifest["clips"] if c["id"] == "idle")
        self.assertEqual([f["durationMs"] for f in idle["frames"]], [250, 125, 125, 375, 125, 250, 125, 125])
        self.assertEqual(sum(f["durationMs"] for f in idle["frames"]), 1500)

    def test_listening_fallback_is_explicit_and_does_not_duplicate_assets(self):
        idle = next(c for c in self.manifest["clips"] if c["id"] == "idle")
        listen = next(c for c in self.manifest["clips"] if c["id"] == "listen")
        self.assertEqual(listen["availability"], "fallback")
        self.assertEqual(listen["aliasOf"], "idle")
        self.assertEqual(listen["frames"], idle["frames"])
        self.assertFalse((PACK / "textures/listen").exists())

    def test_validator_detects_content_corruption(self):
        manifest = copy.deepcopy(self.manifest)
        manifest["clips"] = [manifest["clips"][0]]
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            for frame in manifest["clips"][0]["frames"]:
                target = output / frame["texture"]
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes((PACK / frame["texture"]).read_bytes())
            (output / "manifest.json").write_text(json.dumps(manifest))
            self.assertEqual(validate_pack(output), {"clips": 1, "uniquePNGs": 8})
            first = output / manifest["clips"][0]["frames"][0]["texture"]
            first.write_bytes(first.read_bytes() + b"corrupted")
            with self.assertRaisesRegex(ValueError, "checksum mismatch"):
                validate_pack(output)


if __name__ == "__main__":
    unittest.main()
