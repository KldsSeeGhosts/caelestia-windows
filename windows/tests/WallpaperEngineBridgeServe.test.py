import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).resolve().parents[1] / "services/wallpaperengine/bridge.py"
spec = importlib.util.spec_from_file_location("wallpaperengine_bridge", MODULE_PATH)
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


def write_png(path: Path, width: int, height: int) -> None:
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + (13).to_bytes(4, "big") + b"IHDR"
        + width.to_bytes(4, "big") + height.to_bytes(4, "big")
        + b"\x08\x02\x00\x00\x00"
    )


def write_project(root: Path, data: dict) -> dict:
    (root / "project.json").write_text(json.dumps(data), encoding="utf-8")
    return bridge.project(root / "project.json")


class WallpaperEngineBridgeServeTests(unittest.TestCase):
    def test_snapshot_request_dispatches_status_mode(self):
        original = bridge.snapshot
        calls = []
        try:
            bridge.snapshot = lambda status_only=False: calls.append(status_only) or {"ok": True, "statusOnly": status_only}
            result = bridge.handle_bridge_request({"command": "snapshot", "statusOnly": True})
        finally:
            bridge.snapshot = original
        self.assertEqual(calls, [True])
        self.assertEqual(result, {"ok": True, "statusOnly": True})

    def test_unsupported_request_fails_closed(self):
        result = bridge.handle_bridge_request({"command": "exec"})
        self.assertFalse(result["ok"])
        self.assertIn("unsupported", result["error"])

    def test_handler_exceptions_are_json_errors_not_worker_exits(self):
        original = bridge.snapshot
        try:
            bridge.snapshot = lambda status_only=False: (_ for _ in ()).throw(ValueError("fixture failure"))
            result = bridge.handle_bridge_request({"command": "snapshot"})
        finally:
            bridge.snapshot = original
        self.assertFalse(result["ok"])
        self.assertEqual(result["error"], "fixture failure")

    def test_image_project_still_is_its_full_file(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            write_png(root / "full.png", 1920, 1080)
            write_png(root / "preview.png", 338, 338)
            record = write_project(root, {
                "type": "image", "file": "full.png", "preview": "preview.png", "title": "Image",
            })
        self.assertTrue(record["still"].endswith("/full.png"))

    def test_scene_project_with_only_small_preview_has_no_still(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            write_png(root / "preview.png", 338, 338)
            (root / "scene.json").write_text("{}", encoding="utf-8")
            record = write_project(root, {
                "type": "scene", "file": "scene.json", "preview": "preview.png", "title": "Scene",
            })
        self.assertEqual(record["still"], "")

    def test_project_json_image_reference_is_used_when_unambiguous(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "assets").mkdir()
            write_png(root / "assets/background.png", 2560, 1440)
            write_png(root / "preview.png", 338, 338)
            record = write_project(root, {
                "type": "web", "file": "index.html", "preview": "preview.png",
                "general": {"properties": {"background": {"value": "assets/background.png"}}},
            })
        self.assertTrue(record["still"].endswith("/assets/background.png"))

    def test_multiple_large_project_images_are_ambiguous(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            write_png(root / "first.png", 1920, 1080)
            write_png(root / "second.png", 1920, 1080)
            write_png(root / "preview.png", 338, 338)
            record = write_project(root, {
                "type": "scene", "file": "scene.json", "preview": "preview.png",
            })
        self.assertEqual(record["still"], "")

    def test_large_preview_is_accepted_as_a_still(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            write_png(root / "preview.png", 1920, 1080)
            record = write_project(root, {
                "type": "video", "file": "wallpaper.mp4", "preview": "preview.png",
            })
        self.assertTrue(record["still"].endswith("/preview.png"))

    def test_cli_handles_multiple_lines_and_exits_on_eof(self):
        result = subprocess.run(
            [sys.executable, "-B", str(MODULE_PATH), "--serve"],
            input='[]\n{"command":"exec"}\n', text=True, capture_output=True,
            check=True, timeout=10,
        )
        responses = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(len(responses), 2)
        self.assertIn("invalid", responses[0]["error"])
        self.assertIn("unsupported", responses[1]["error"])
        self.assertEqual(result.stderr, "")


if __name__ == "__main__":
    unittest.main()
