"""Regressions for the warm scheme worker and its downscaled inputs.

The provisioned scheme runtime is the only interpreter that can import the
caelestia CLI, Pillow and materialyoucolor, so Test-SchemeRuntime.ps1 runs this
file with it. Everything runs in a temporary profile: the live profile is never
read or written.
"""

from __future__ import annotations

import atexit
import sys

# The provisioned runtime is immutable and the tests import the helper from
# the repository; never add __pycache__ next to either.
sys.dont_write_bytecode = True

import importlib
import importlib.util
import io
import json
import os
from pathlib import Path
import random
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

HELPER = Path(__file__).with_name("win_scheme.py")

# win_scheme derives every state/cache path from the profile root at import.
_PROFILE = tempfile.TemporaryDirectory(prefix="caelestia-scheme-test-")
atexit.register(_PROFILE.cleanup)
os.environ["CAELESTIA_PROFILE_ROOT"] = _PROFILE.name

_spec = importlib.util.spec_from_file_location("win_scheme", HELPER)
ws = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ws)

from PIL import Image, ImageDraw  # noqa: E402

score_module = importlib.import_module("caelestia.utils.material.score")


def _image(directory: Path, name: str, size: tuple[int, int] = (2400, 1600)) -> Path:
    """A deterministic, colourful image big enough to make the downscale matter."""
    path = directory / name
    random.seed(7)
    img = Image.new("RGB", size, (24, 32, 48))
    draw = ImageDraw.Draw(img)
    for _ in range(24):
        x = random.randrange(0, size[0])
        y = random.randrange(0, size[1])
        radius = random.randrange(size[0] // 20, size[0] // 5)
        colour = (random.randrange(256), random.randrange(256), random.randrange(256))
        draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=colour)
    img.save(path, "JPEG", quality=90)
    return path


def _decode(line: str) -> dict:
    return json.loads(line)


class ThumbnailTests(unittest.TestCase):
    def setUp(self) -> None:
        self.directory = Path(tempfile.mkdtemp(prefix="caelestia-scheme-image-")).resolve()
        self.addCleanup(shutil.rmtree, self.directory, True)

    def _legacy_jpeg(self, path: Path) -> bytes:
        """The pre-optimisation pipeline: full-size RGB convert, then resize."""
        buffer = io.BytesIO()
        with Image.open(path) as img:
            img.seek(0)
            rgb = img.convert("RGB")
            rgb.thumbnail((128, 128), Image.Resampling.NEAREST)
            rgb.save(buffer, "JPEG")
        return buffer.getvalue()

    def test_thumbnail_matches_upstream_size_and_is_cached(self):
        image = _image(self.directory, "large-2400.jpg")
        thumb = ws._thumbnail(image)
        self.assertTrue(thumb.is_file())
        with Image.open(thumb) as decoded:
            self.assertLessEqual(max(decoded.size), 128)
        # Cached upstream shape: hash-named directory with thumbnail.jpg.
        self.assertEqual(thumb, ws.wallpapers_cache_dir / ws._hash(image) / "thumbnail.jpg")
        before = thumb.stat().st_mtime_ns
        self.assertEqual(ws._thumbnail(image), thumb)
        self.assertEqual(thumb.stat().st_mtime_ns, before)

    def test_thumbnail_jpeg_bytes_match_legacy_for_common_formats(self):
        random.seed(11)
        base = Image.new("RGB", (900, 640), (200, 60, 40))
        draw = ImageDraw.Draw(base)
        for _ in range(40):
            x = random.randrange(0, 900)
            y = random.randrange(0, 640)
            colour = (random.randrange(256), random.randrange(256), random.randrange(256))
            draw.rectangle((x, y, x + random.randrange(30, 180), y + random.randrange(30, 120)), fill=colour)

        cases: dict[str, Path] = {}
        rgb_jpeg = self.directory / "rgb.jpg"
        base.save(rgb_jpeg, "JPEG", quality=95)
        cases["rgb.jpg"] = rgb_jpeg

        # 128 * 637 / 900 rounds up; truncating the short side changes the JPEG.
        portrait = self.directory / "portrait.jpg"
        base.crop((0, 0, 900, 637)).transpose(Image.Transpose.ROTATE_90).save(portrait)
        cases["portrait.jpg"] = portrait

        cmyk_jpeg = self.directory / "cmyk.jpg"
        base.convert("CMYK").save(cmyk_jpeg, "JPEG", quality=95)
        cases["cmyk.jpg"] = cmyk_jpeg

        rgb_png = self.directory / "rgb.png"
        base.save(rgb_png, "PNG")
        cases["rgb.png"] = rgb_png

        palette_png = self.directory / "palette.png"
        base.convert("P", palette=Image.Palette.ADAPTIVE).save(palette_png, "PNG")
        cases["palette.png"] = palette_png

        alpha_png = self.directory / "alpha.png"
        rgba = base.convert("RGBA")
        alpha = rgba.getchannel("A").point(lambda _: 160)
        rgba.putalpha(alpha)
        rgba.save(alpha_png, "PNG")
        cases["alpha.png"] = alpha_png

        bmp = self.directory / "rgb.bmp"
        base.save(bmp, "BMP")
        cases["rgb.bmp"] = bmp

        grey = self.directory / "grey.tiff"
        base.convert("L").save(grey, "TIFF")
        cases["grey.tiff"] = grey

        animated = self.directory / "animated.gif"
        frame_two = base.point(lambda p: 255 - p)
        base.convert("P", palette=Image.Palette.ADAPTIVE).save(
            animated, "GIF", save_all=True,
            append_images=[frame_two.convert("P", palette=Image.Palette.ADAPTIVE)],
            duration=80, loop=0,
        )
        cases["animated.gif"] = animated

        small = self.directory / "small.png"
        base.crop((0, 0, 96, 64)).save(small, "PNG")
        cases["small.png"] = small

        webp = self.directory / "rgb.webp"
        try:
            base.save(webp, "WEBP", quality=92)
        except OSError:
            pass
        else:
            cases["rgb.webp"] = webp

        for name, path in cases.items():
            with self.subTest(name=name):
                thumb = ws._thumbnail(path)
                self.assertEqual(
                    thumb.read_bytes(), self._legacy_jpeg(path),
                    f"{name}: thumbnail bytes differ from the convert-first pipeline",
                )

    def test_thumbnail_never_converts_a_full_size_copy(self):
        palette_png = self.directory / "palette-large.png"
        _img = Image.new("RGB", (1600, 1200), (10, 90, 30))
        _img.convert("P", palette=Image.Palette.ADAPTIVE).save(palette_png, "PNG")

        converted_sizes: list[tuple[int, int]] = []
        real_convert = Image.Image.convert

        def spy(self: Image.Image, *args, **kwargs):
            converted_sizes.append(self.size)
            return real_convert(self, *args, **kwargs)

        with patch.object(Image.Image, "convert", spy):
            ws._thumbnail(palette_png)

        self.assertTrue(converted_sizes, "a palette image should still be converted to RGB")
        for size in converted_sizes:
            self.assertLessEqual(max(size), 128, "convert ran on a full-size copy")

    def test_thumbnail_falls_back_to_convert_first_when_resize_rejects_a_mode(self):
        palette_png = self.directory / "palette-fallback.png"
        Image.new("RGB", (1400, 900), (70, 20, 110)).convert(
            "P", palette=Image.Palette.ADAPTIVE,
        ).save(palette_png, "PNG")

        real_thumbnail = Image.Image.thumbnail

        def reject_palette(self: Image.Image, *args, **kwargs):
            if self.mode == "P" and max(self.size) > 128:
                raise NotImplementedError("in-place resize refused for this mode")
            return real_thumbnail(self, *args, **kwargs)

        with patch.object(Image.Image, "thumbnail", reject_palette):
            thumb = ws._thumbnail(palette_png)
        self.assertEqual(thumb.read_bytes(), self._legacy_jpeg(palette_png))

    def test_apply_wallpaper_hashes_the_source_once_per_request(self):
        image = _image(self.directory, "hashed-once.jpg", (1200, 900))
        calls = 0
        real_hash = ws._hash

        def count(path: Path) -> str:
            nonlocal calls
            calls += 1
            return real_hash(path)

        with patch.object(ws, "_hash", count):
            result = ws.apply_wallpaper(image, None, None, None, True)

        self.assertTrue(result.colours["primary"])
        self.assertEqual(calls, 1, "the source file should be hashed once per request")

    def test_quantisation_reads_the_downscaled_thumbnail(self):
        image = _image(self.directory, "large-2000.jpg", (2000, 1400))
        seen: list[Path] = []
        real_score = score_module.score

        def record(path: str):
            seen.append(Path(path))
            return real_score(path)

        with patch.object(score_module, "score", record):
            result = ws.apply_wallpaper(image, None, None, None, True)

        self.assertTrue(result.colours["primary"])
        self.assertEqual(len(seen), 1)
        # The quantizer must never see the source image: the wallpaper
        # thumbnail is the seeded 128px JPEG that upstream caelestia scores.
        self.assertEqual(seen[0], ws.wallpaper_thumbnail_path)
        self.assertNotEqual(seen[0], image)
        with Image.open(seen[0]) as decoded:
            self.assertLessEqual(max(decoded.size), 128)

    def test_per_image_cache_skips_quantisation_on_revisit(self):
        image = _image(self.directory, "revisit.jpg", (1600, 1200))
        calls = 0
        real_score = score_module.score

        def count(path: str):
            nonlocal calls
            calls += 1
            return real_score(path)

        with patch.object(score_module, "score", count):
            first = dict(ws.apply_wallpaper(image, None, None, None, True).colours)
            second = dict(ws.apply_wallpaper(image, None, None, None, True).colours)

        self.assertEqual(calls, 1)
        self.assertEqual(first, second)

    def test_dynamic_palette_keeps_upstream_colours_and_separate_tint(self):
        from caelestia.utils.material import get_colours_for_image

        image = _image(self.directory, "surface-tint.jpg")
        for mode in ("dark", "light"):
            with self.subTest(mode=mode):
                scheme = ws.apply_wallpaper(image, None, mode, "tonalspot", False)
                upstream = get_colours_for_image(scheme=scheme)
                saved = json.loads(ws.scheme_path.read_bytes())
                self.assertEqual(saved["colours"], upstream)
                self.assertEqual(scheme.colours, upstream)
                overrides = saved["windowsSurfaceTint"]
                self.assertNotIn("primary", overrides)
                self.assertNotIn("onSurface", overrides)
                for role in ("surface", "surfaceContainer"):
                    before = ws.Hct.from_int(int(upstream[role], 16))
                    after = ws.Hct.from_int(int(overrides[role], 16))
                    self.assertGreater(after.chroma, before.chroma + 3)
                    self.assertAlmostEqual(after.tone, before.tone, delta=0.5)

        for variant in ("monochrome", "neutral"):
            with self.subTest(variant=variant):
                scheme = ws.apply_wallpaper(image, None, "dark", variant, False)
                self.assertEqual(scheme.colours, get_colours_for_image(scheme=scheme))
                self.assertEqual(json.loads(ws.scheme_path.read_bytes())["windowsSurfaceTint"], {})


class FaithfulStyleTests(unittest.TestCase):
    """The Windows Faithful style sits beside the upstream palette, like the tint."""

    def setUp(self) -> None:
        self.directory = Path(tempfile.mkdtemp(prefix="caelestia-scheme-faithful-")).resolve()
        self.addCleanup(shutil.rmtree, self.directory, True)

    @staticmethod
    def _contrast(a: str, b: str) -> float:
        def luminance(value: str) -> float:
            channels = [int(value[i:i + 2], 16) / 255 for i in (0, 2, 4)]
            linear = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        high, low = sorted((luminance(a), luminance(b)), reverse=True)
        return (high + 0.05) / (low + 0.05)

    def _two_colour_image(self) -> Path:
        # Mostly a deep teal, with a smaller orange band: TonalSpot softens
        # both, Faithful keeps the orange as an accent and teal surfaces.
        path = self.directory / "two-colour.png"
        img = Image.new("RGB", (1920, 1080), (12, 74, 82))
        draw = ImageDraw.Draw(img)
        draw.rectangle((0, 760, 1920, 1080), fill=(232, 120, 40))
        draw.ellipse((1300, 120, 1700, 520), fill=(250, 214, 90))
        img.save(path, "PNG")
        return path

    def test_faithful_roles_are_saved_beside_the_upstream_palette(self):
        from caelestia.utils.material import get_colours_for_image

        image = self._two_colour_image()
        for mode in ("dark", "light"):
            with self.subTest(mode=mode):
                scheme = ws.apply_wallpaper(image, None, mode, "tonalspot", False)
                saved = json.loads(ws.scheme_path.read_bytes())
                self.assertEqual(saved["colours"], get_colours_for_image(scheme=scheme))
                faithful = saved["windowsFaithful"]
                for role in ("primary", "onPrimary", "secondary", "tertiary", "surface",
                             "surfaceContainer", "onSurface", "outline", "primary_paletteKeyColor"):
                    self.assertIn(role, faithful)
                material = ws.Hct.from_int(int(saved["colours"]["primary"], 16))
                primary = ws.Hct.from_int(int(faithful["primary"], 16))
                self.assertLess(ws._hue_distance(primary.hue, material.hue), 15)
                self.assertGreater(primary.chroma, material.chroma)
                surface = ws.Hct.from_int(int(faithful["surfaceContainer"], 16))
                self.assertGreater(surface.chroma, ws.Hct.from_int(int(saved["colours"]["surfaceContainer"], 16)).chroma)
                # The orange band and the teal behind it are both accents.
                primary_hue, tertiary_hue = (ws.Hct.from_int(int(faithful[r], 16)).hue for r in ("primary", "tertiary"))
                self.assertGreaterEqual(ws._hue_distance(primary_hue, tertiary_hue), 40)
                for fg, bg in (("onPrimary", "primary"), ("onSurface", "surface"),
                               ("onPrimaryContainer", "primaryContainer"), ("onSurfaceVariant", "surfaceContainer")):
                    self.assertGreaterEqual(self._contrast(faithful[fg], faithful[bg]), 4.5, (fg, bg))

    def test_a_one_colour_picture_gets_no_invented_accent(self):
        # A pink picture on a near-white background: Material rotates its
        # tertiary to orange; Faithful keeps every accent in the pink family.
        path = self.directory / "one-colour.png"
        img = Image.new("RGB", (1920, 1080), (246, 236, 240))
        ImageDraw.Draw(img).ellipse((500, 200, 1400, 900), fill=(232, 96, 150))
        img.save(path, "PNG")
        scheme = ws.apply_wallpaper(path, None, "dark", "tonalspot", False)
        faithful = json.loads(ws.scheme_path.read_bytes())["windowsFaithful"]
        self.assertTrue(faithful)
        hues = [ws.Hct.from_int(int(faithful[r], 16)).hue for r in ("primary", "secondary", "tertiary")]
        for hue in hues[1:]:
            self.assertLessEqual(ws._hue_distance(hues[0], hue), 25, hues)
        material_tertiary = ws.Hct.from_int(int(scheme.colours["tertiary"], 16)).hue
        self.assertGreater(ws._hue_distance(hues[0], material_tertiary), 25, "Material rotates tertiary away")

    def test_faithful_is_empty_for_grey_variants_grey_pictures_and_hard(self):
        image = self._two_colour_image()
        for variant in ("monochrome", "neutral"):
            with self.subTest(variant=variant):
                ws.apply_wallpaper(image, None, "dark", variant, False)
                self.assertEqual(json.loads(ws.scheme_path.read_bytes())["windowsFaithful"], {})
        with self.subTest(flavour="hard"):
            ws.apply_wallpaper(image, "hard", "dark", "tonalspot", False)
            self.assertEqual(json.loads(ws.scheme_path.read_bytes())["windowsFaithful"], {})
        grey = self.directory / "grey.png"
        img = Image.new("RGB", (800, 600), (60, 60, 62))
        ImageDraw.Draw(img).rectangle((0, 300, 800, 600), fill=(150, 150, 152))
        img.save(grey, "PNG")
        ws.apply_wallpaper(grey, "default", "dark", "tonalspot", False)
        self.assertEqual(json.loads(ws.scheme_path.read_bytes())["windowsFaithful"], {})
        with patch.object(ws, "_faithful_sources", side_effect=AssertionError("recomputed grey image")):
            ws.apply_wallpaper(grey, "default", "light", "tonalspot", False)
        self.assertEqual(json.loads(ws.scheme_path.read_bytes())["windowsFaithful"], {})

    def test_faithful_sources_are_cached_per_image(self):
        image = self._two_colour_image()
        ws.apply_wallpaper(image, "default", "dark", "tonalspot", False)
        first = json.loads(ws.scheme_path.read_bytes())["windowsFaithful"]
        with patch.object(ws, "_faithful_sources", side_effect=AssertionError("recomputed")):
            ws.apply_wallpaper(image, "default", "dark", "tonalspot", False)
        self.assertEqual(json.loads(ws.scheme_path.read_bytes())["windowsFaithful"], first)

    def _faithful_cache_fixture(self):
        image = self._two_colour_image()
        scheme = ws.apply_wallpaper(image, "default", "dark", "tonalspot", False)
        thumb = ws._thumbnail(image)
        cache = ws.scheme_cache_dir / ws.compute_hash(thumb) / f"windows-faithful-v{ws._FAITHFUL_VERSION}.json"
        return scheme, thumb, cache

    def test_corrupted_faithful_cache_regenerates(self):
        scheme, thumb, cache = self._faithful_cache_fixture()
        good = json.loads(cache.read_bytes())
        expected = ws._faithful(thumb, scheme)
        bad_entries = [
            b"{", b"\xff", b"[]", b"false", b"{}",
            b'{"accents": [], "dominant": [0, 0]}',
            b'{"accents": [[20]], "dominant": [0, 0]}',
            b'{"accents": [[true, 20]], "dominant": [0, 0]}',
            b'{"accents": [[10, 20]], "dominant": [0, "bad"]}',
            b'{"accents": [[10, 20]], "dominant": [NaN, Infinity]}',
            b'{"accents": [[10, -5]], "dominant": [0, 0]}',
        ]
        for invalid in bad_entries:
            with self.subTest(invalid=invalid):
                cache.write_bytes(invalid)
                self.assertEqual(ws._faithful(thumb, scheme), expected)
                self.assertEqual(json.loads(cache.read_bytes()), good)

    def test_faithful_cache_publishes_by_atomic_replacement(self):
        scheme, thumb, cache = self._faithful_cache_fixture()
        good = json.loads(cache.read_bytes())
        expected = ws._faithful(thumb, scheme)
        cache.write_bytes(b"{}")
        existing_files = set(cache.parent.iterdir())
        replace = os.replace

        def inspect_replacement(source, target):
            temporary = Path(source)
            self.assertEqual(Path(target), cache)
            self.assertEqual(temporary.parent, cache.parent)
            self.assertNotEqual(temporary, cache)
            self.assertEqual(json.loads(temporary.read_bytes()), good)
            self.assertEqual(cache.read_bytes(), b"{}", "the destination was written before replacement")
            if replace_attempt.call_count == 1:
                raise PermissionError("simulate a concurrent Windows reader")
            replace(source, target)

        with patch.object(os, "replace", side_effect=inspect_replacement) as replace_attempt:
            self.assertEqual(ws._faithful(thumb, scheme), expected)
            self.assertEqual(cache.read_bytes(), b"{}")
            self.assertEqual(set(cache.parent.iterdir()), existing_files, "temporary file left after failure")
            self.assertEqual(ws._faithful(thumb, scheme), expected)
            self.assertEqual(replace_attempt.call_count, 2)
        self.assertEqual(json.loads(cache.read_bytes()), good)
        self.assertEqual(set(cache.parent.iterdir()), existing_files)

    def test_faithful_ignores_a_zero_weight_dominant_hue(self):
        thumb = ws._thumbnail(self._two_colour_image())
        seed = ws.Hct.from_int(0xff20a0b0)
        with (patch.object(ws, "QuantizeCelebi", return_value={0xffff0000: 0}),
              patch.object(ws._score_module.Score, "score", return_value=seed)):
            sources = ws._faithful_sources(thumb)
        self.assertEqual(sources["dominant"], [seed.hue, 0])

    def test_a_given_mode_still_lets_smart_scheme_pick_the_variant(self):
        image = self._two_colour_image()
        thumb = ws._thumbnail(image)
        from caelestia.utils.wallpaper import get_smart_opts
        smart = get_smart_opts(thumb, thumb.parent)
        other = "light" if smart["mode"] == "dark" else "dark"
        scheme = ws.apply_wallpaper(image, None, other, None, True)
        self.assertEqual((scheme.mode, scheme.variant), (other, smart["variant"]))
        scheme = ws.apply_wallpaper(image, None, None, None, True)
        self.assertEqual((scheme.mode, scheme.variant), (smart["mode"], smart["variant"]))


class UnicodePathTests(unittest.TestCase):
    """Non-ASCII paths must survive argv, the persisted path file and output."""

    def setUp(self) -> None:
        self.directory = Path(tempfile.mkdtemp(prefix="caelestia-scheme-unicode-")).resolve()
        self.addCleanup(shutil.rmtree, self.directory, True)

    def _round_trip(self, profile_name: str, folder_name: str, image_name: str) -> None:
        folder = self.directory / folder_name
        folder.mkdir()
        image = _image(folder, image_name, (1440, 1000))
        profile = self.directory / profile_name
        env = {
            **os.environ,
            "CAELESTIA_PROFILE_ROOT": str(profile),
            # Reproduce the Windows cp1252 default this fix is for, even when
            # the test runner itself inherited UTF-8 mode.
            "PYTHONUTF8": "0",
            "PYTHONIOENCODING": "cp1252",
        }

        first = subprocess.run(
            [sys.executable, str(HELPER), "apply-wallpaper", "--image", str(image), "--smart", "0"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            env=env,
            cwd=self.directory,
            check=False,
        )
        self.assertEqual(first.returncode, 0, first.stderr[-4000:])
        applied = json.loads(first.stdout)
        self.assertTrue(applied["ok"], first.stdout)
        self.assertTrue(applied["colours"]["primary"])
        source = profile / "state" / "caelestia" / "wallpaper" / "path.txt"
        self.assertEqual(source.read_text(encoding="utf-8"), str(image.resolve()))

        # A mode change need not pass the image again: the persisted path must
        # read back to the same file, not fall back to "no wallpaper is set".
        second = subprocess.run(
            [sys.executable, str(HELPER), "set-mode", "--mode", "dark"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            env=env,
            cwd=self.directory,
            check=False,
        )
        self.assertEqual(second.returncode, 0, second.stderr[-4000:])
        result = json.loads(second.stdout)
        self.assertTrue(result["ok"], second.stdout)
        self.assertEqual(result["path"], str(profile / "state" / "caelestia" / "scheme.json"))

    def test_cjk_wallpaper_path(self) -> None:
        self._round_trip("プロファイル", "壁紙テスト", "背景画像.jpg")

    def test_accented_latin_wallpaper_path(self) -> None:
        self._round_trip("Profil café", "Café façade", "Crème brûlée.jpg")

    def test_legacy_cp1252_path_file_survives_mode_change(self) -> None:
        # An older helper applied this wallpaper under cp1252, so path.txt holds
        # the accented source path in that code page. The thumbnail and scheme
        # from a current apply stand in for that parent run; only the path file
        # is rewound to the bytes the old writer produced.
        folder = self.directory / "wallpapers"
        folder.mkdir()
        image = _image(folder, "Café.jpg", (1440, 1000))
        profile = self.directory / "profile"
        env = {
            **os.environ,
            "CAELESTIA_PROFILE_ROOT": str(profile),
            "PYTHONUTF8": "0",
            "PYTHONIOENCODING": "cp1252",
        }
        applied = subprocess.run(
            [sys.executable, str(HELPER), "apply-wallpaper", "--image", str(image), "--smart", "0"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            env=env,
            cwd=self.directory,
            check=False,
        )
        self.assertEqual(applied.returncode, 0, applied.stderr[-4000:])
        source = profile / "state" / "caelestia" / "wallpaper" / "path.txt"
        resolved = str(image.resolve())
        source.write_bytes(resolved.encode("cp1252"))
        changed = subprocess.run(
            [sys.executable, str(HELPER), "set-mode", "--mode", "light"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            env=env,
            cwd=self.directory,
            check=False,
        )
        self.assertEqual(changed.returncode, 0, changed.stderr[-4000:])
        result = json.loads(changed.stdout)
        self.assertTrue(result["ok"], changed.stdout)
        self.assertEqual(source.read_text(encoding="utf-8"), resolved)


def _stop(worker: subprocess.Popen) -> None:
    if worker.poll() is None:
        worker.kill()
    worker.wait(timeout=30)
    for stream in (worker.stdin, worker.stdout):
        if stream and not stream.closed:
            stream.close()


class WarmWorkerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.directory = Path(tempfile.mkdtemp(prefix="caelestia-scheme-worker-")).resolve()
        self.addCleanup(shutil.rmtree, self.directory, True)
        self.profile = self.directory / "profile"

    def _start(self, **environment: str) -> subprocess.Popen:
        worker = subprocess.Popen(
            [sys.executable, str(HELPER), "serve"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            encoding="utf-8",
            env={**os.environ, "CAELESTIA_PROFILE_ROOT": str(self.profile), **environment},
        )
        self.addCleanup(_stop, worker)
        return worker

    def _request(self, worker: subprocess.Popen, args: list[str]) -> dict:
        worker.stdin.write(json.dumps({"args": args}) + "\n")
        worker.stdin.flush()
        line = worker.stdout.readline()
        self.assertTrue(line, "the warm worker stopped answering")
        return _decode(line)

    def _close(self, worker: subprocess.Popen) -> None:
        worker.stdin.close()
        self.assertEqual(worker.wait(timeout=30), 0)

    def test_preview_is_read_only_and_matches_the_committed_palette(self):
        first = _image(self.directory, "committed.jpg", (720, 480))
        second = _image(self.directory, "highlighted.jpg", (480, 720))
        worker = self._start()
        state = self.profile / "state" / "caelestia"
        cold = self._request(worker, ["preview-wallpaper", "--image", str(first)])
        self.assertTrue(cold["ok"], cold)
        self.assertFalse(state.exists(), "preview created state before the first commit")
        applied = self._request(worker, ["apply-wallpaper", "--image", str(first)])
        self.assertTrue(applied["ok"], applied)
        self.assertEqual(cold["colours"], applied["colours"])
        persisted = [
            state / "scheme.json",
            state / "wallpaper" / "path.txt",
            state / "wallpaper" / "thumbnail.jpg",
        ]
        before = [(file.stat().st_mtime_ns, file.read_bytes()) for file in persisted]
        preview = self._request(worker, ["preview-wallpaper", "--image", str(second), "--smart", "0"])
        self.assertTrue(preview["ok"], preview)
        self.assertEqual((preview["mode"], preview["variant"]), (applied["mode"], applied["variant"]))
        self.assertEqual([(file.stat().st_mtime_ns, file.read_bytes()) for file in persisted], before)
        chosen = self._request(worker, ["apply-wallpaper", "--image", str(second), "--smart", "0"])
        self.assertTrue(chosen["ok"], chosen)
        self.assertEqual(chosen["colours"], preview["colours"])
        self.assertEqual(chosen["windowsSurfaceTint"], preview["windowsSurfaceTint"])
        self._close(worker)

    def test_list_upgrades_a_legacy_tinted_palette_without_changing_its_variant(self):
        image = _image(self.directory, "legacy.jpg", (720, 480))
        worker = self._start()
        applied = self._request(worker, [
            "apply-wallpaper", "--image", str(image), "--mode", "light", "--variant", "expressive",
        ])
        self.assertTrue(applied["ok"], applied)
        self.assertTrue(applied["windowsSurfaceTint"])
        self._close(worker)
        path = self.profile / "state" / "caelestia" / "scheme.json"
        legacy = json.loads(path.read_bytes())
        legacy["colours"].update(legacy.pop("windowsSurfaceTint"))
        path.write_text(json.dumps(legacy), encoding="utf-8")

        worker = self._start()
        self.assertTrue(self._request(worker, ["list"])["ok"])
        migrated = json.loads(path.read_bytes())
        for key in ("mode", "variant", "flavour", "colours", "windowsSurfaceTint"):
            self.assertEqual(migrated[key], applied[key])
        self._close(worker)

    def test_preview_takes_the_shell_mode_and_matches_the_faithful_roles(self):
        image = _image(self.directory, "mode.jpg", (720, 480))
        worker = self._start()
        preview = self._request(worker, ["preview-wallpaper", "--image", str(image), "--mode", "light"])
        self.assertTrue(preview["ok"], preview)
        self.assertEqual(preview["mode"], "light")
        self.assertTrue(preview["windowsFaithful"])
        applied = self._request(worker, ["apply-wallpaper", "--image", str(image), "--mode", "light"])
        self.assertEqual((applied["mode"], applied["variant"]), (preview["mode"], preview["variant"]))
        self.assertEqual(applied["windowsFaithful"], preview["windowsFaithful"])
        self.assertEqual(json.loads((self.profile / "state" / "caelestia" / "scheme.json").read_bytes())["windowsFaithful"],
                         applied["windowsFaithful"])
        self._close(worker)

    def test_list_adds_faithful_roles_to_an_older_palette(self):
        image = _image(self.directory, "older.jpg", (720, 480))
        worker = self._start()
        applied = self._request(worker, [
            "apply-wallpaper", "--image", str(image), "--mode", "dark", "--variant", "content",
        ])
        self._close(worker)
        path = self.profile / "state" / "caelestia" / "scheme.json"
        older = json.loads(path.read_bytes())
        older.pop("windowsFaithful")
        path.write_text(json.dumps(older), encoding="utf-8")

        worker = self._start()
        self.assertTrue(self._request(worker, ["list"])["ok"])
        upgraded = json.loads(path.read_bytes())
        for key in ("mode", "variant", "flavour", "colours", "windowsSurfaceTint", "windowsFaithful"):
            self.assertEqual(upgraded[key], applied[key])
        self._close(worker)

    def test_worker_survives_a_failed_request(self):
        worker = self._start()
        self.assertTrue(self._request(worker, ["list"])["ok"])
        missing = self._request(worker, ["apply-wallpaper", "--image", str(self.directory / "missing.jpg")])
        self.assertFalse(missing["ok"])
        self.assertTrue(missing["error"])
        image = _image(self.directory, "after-error.jpg", (1440, 1000))
        recovered = self._request(worker, ["apply-wallpaper", "--image", str(image), "--smart", "1"])
        self.assertTrue(recovered["ok"])
        self._close(worker)

    def test_worker_accepts_non_ascii_paths(self):
        worker = self._start(PYTHONUTF8="0", PYTHONIOENCODING="cp1252")
        for folder_name, image_name in (
            ("壁紙テスト", "背景画像.jpg"),
            ("Café façade", "Crème brûlée.jpg"),
        ):
            folder = self.directory / folder_name
            folder.mkdir()
            image = _image(folder, image_name, (1440, 1000))
            result = self._request(worker, ["apply-wallpaper", "--image", str(image), "--smart", "0"])
            self.assertTrue(result["ok"], result)
            self.assertTrue(result["colours"]["primary"])
            source = self.profile / "state" / "caelestia" / "wallpaper" / "path.txt"
            self.assertEqual(source.read_text(encoding="utf-8"), str(image.resolve()))
        self._close(worker)

    def test_worker_matches_one_shot_colours_and_keeps_the_cache(self):
        image = _image(self.directory, "equivalent.jpg", (1440, 1000))
        one_shot = subprocess.run(
            [sys.executable, str(HELPER), "apply-wallpaper", "--image", str(image), "--smart", "1"],
            capture_output=True,
            text=True,
            env={**os.environ, "CAELESTIA_PROFILE_ROOT": str(self.directory / "one-shot")},
            check=False,
        )
        self.assertEqual(one_shot.returncode, 0, one_shot.stderr[-4000:])
        expected = json.loads(one_shot.stdout)

        worker = self._start()
        first = self._request(worker, ["apply-wallpaper", "--image", str(image), "--smart", "1"])
        self.assertTrue(first["ok"])
        self.assertEqual(first["colours"], expected["colours"])
        self.assertEqual(
            (first["name"], first["flavour"], first["mode"], first["variant"]),
            (expected["name"], expected["flavour"], expected["mode"], expected["variant"]),
        )

        # The upstream per-image cache lives under the worker's profile and is
        # reused by the next request, so no generation file is rewritten.
        thumbnail = self.profile / "state" / "caelestia" / "wallpaper" / "thumbnail.jpg"
        self.assertTrue(thumbnail.is_file())
        cached = (
            self.profile / "cache" / "caelestia" / "schemes" / ws._hash(thumbnail)
            / first["variant"] / first["flavour"] / first["mode"]
        ).with_suffix(".json")
        self.assertTrue(cached.is_file())
        before = cached.stat().st_mtime_ns
        second = self._request(worker, ["apply-wallpaper", "--image", str(image), "--smart", "1"])
        self.assertTrue(second["ok"])
        self.assertEqual(second["colours"], first["colours"])
        self.assertEqual(cached.stat().st_mtime_ns, before)
        self._close(worker)


if __name__ == "__main__":
    unittest.main()
