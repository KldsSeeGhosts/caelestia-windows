#!/usr/bin/env python3
"""Windows scheme bridge for the isolated Caelestia prototype profile.

This runs the upstream caelestia CLI's own scheme generation code (the
``caelestia.utils.scheme`` / ``caelestia.utils.material`` / ``Pillow`` modules
that ``caelestia scheme set`` and ``caelestia wallpaper -p`` use) and writes
``<profile>/state/caelestia/scheme.json``, the file ``services/Colours.qml``
watches.

It deliberately does not import or run the upstream theme writer: that module is
Linux-only (fcntl locks, Hyprland sockets, dconf, /dev/pts and ``killall``), and
on Windows the QML shell itself is the only theme consumer. The CLI package is
installed unchanged into a profile-local virtual environment; only the scheme
data and colour algorithms are used here.

All output is a single JSON object on stdout. Library chatter is redirected to
stderr so the QML caller can parse stdout unconditionally.
"""

from __future__ import annotations

import argparse
import contextlib
import hashlib
import json
import math
import os
import shutil
import sys
import traceback
import types
from pathlib import Path

# The installed generation is immutable while a shell is using it. Do not let
# Python add __pycache__ files to the published runtime.
sys.dont_write_bytecode = True

# The launcher sets PYTHONUTF8=1, but keep the bridge encoding-independent when
# it is started directly under the Windows cp1252 default too. stdout is ASCII
# JSON; stderr carries tracebacks, which can include non-ASCII paths.
for _stream in (sys.stdin, sys.stdout, sys.stderr):
    _reconfigure = getattr(_stream, "reconfigure", None)
    if _reconfigure is not None:
        _reconfigure(encoding="utf-8", errors="backslashreplace")

# The package __init__ imports the Linux-only theme writer, which imports fcntl.
# Register a tiny in-process stand-in before any caelestia import so this bridge
# works even when the venv shim has not been installed yet.
if sys.platform == "win32" and "fcntl" not in sys.modules:
    try:
        import fcntl  # noqa: F401
    except ImportError:
        _fcntl = types.ModuleType("fcntl")
        _fcntl.LOCK_SH = 1
        _fcntl.LOCK_EX = 2
        _fcntl.LOCK_NB = 4
        _fcntl.LOCK_UN = 8

        def _flock(fd: int, operation: int) -> None:  # noqa: ARG001
            # Advisory-only: the bridge never runs two scheme writers at once.
            return None

        _fcntl.flock = _flock
        sys.modules["fcntl"] = _fcntl

# Refuse to fall back to the user's real Linux-style paths. The launcher sets
# CAELESTIA_PROFILE_ROOT for the whole shell process.
_profile = os.environ.get("CAELESTIA_PROFILE_ROOT")
if not _profile:
    print(json.dumps({"ok": False, "error": "CAELESTIA_PROFILE_ROOT is not set; refusing to write outside the prototype profile"}))
    raise SystemExit(2)
_profile_root = Path(_profile).resolve()
os.environ["XDG_STATE_HOME"] = str(_profile_root / "state")
os.environ["XDG_CACHE_HOME"] = str(_profile_root / "cache")
os.environ["XDG_CONFIG_HOME"] = str(_profile_root / "config")
os.environ["XDG_DATA_HOME"] = str(_profile_root / "data")

# A warm worker's stdout is a request/response channel. Anything the libraries
# print while importing must not be mistaken for a response line.
with contextlib.redirect_stdout(sys.stderr):
    from PIL import Image  # noqa: E402

    from caelestia.utils.paths import (  # noqa: E402
        atomic_dump,
        scheme_path,
        wallpaper_path_path,
        wallpaper_thumbnail_path,
        wallpapers_cache_dir,
    )
    from caelestia.utils.paths import compute_hash, scheme_cache_dir  # noqa: E402
    from caelestia.utils.scheme import (  # noqa: E402
        Scheme,
        get_scheme,
        get_scheme_flavours,
        get_scheme_modes,
        get_scheme_names,
        scheme_variants,
    )
    import caelestia.utils.material.score as _score_module  # noqa: E402
    from caelestia.utils.colourfulness import get_variant as _colourfulness_variant  # noqa: E402
    from materialyoucolor.dynamiccolor.dynamic_scheme import DynamicScheme  # noqa: E402
    from materialyoucolor.dynamiccolor.material_dynamic_colors import MaterialDynamicColors  # noqa: E402
    from materialyoucolor.dynamiccolor.variant import Variant  # noqa: E402
    from materialyoucolor.hct import Hct  # noqa: E402
    from materialyoucolor.palettes.tonal_palette import TonalPalette  # noqa: E402
    from materialyoucolor.quantize import QuantizeCelebi  # noqa: E402


_upstream_score = _score_module.score


def _score(image: str):
    """Quantise an image path without assuming the path is ANSI-only.

    materialyoucolor's C++ decoder passes the path to stb_image, whose Windows
    build uses narrow file APIs, so a CJK profile or wallpaper path returns no
    pixels and scoring divides by zero. Decode those paths with Pillow and feed
    the same pixels to the same Celebi quantizer. Remove this fallback once the
    dependency opens paths with wide-character APIs.
    """
    if image.isascii():
        return _upstream_score(image)
    with Image.open(image) as img, img.convert("RGB") as rgb:
        get_pixels = getattr(rgb, "get_flattened_data", None) or rgb.getdata
        pixels = list(get_pixels())
    return _score_module.Score.score(QuantizeCelebi(pixels, 128))


_score_module.score = _score


def _hash(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(8192):
            digest.update(chunk)
    return digest.hexdigest()


def _thumbnail(image: Path) -> Path:
    """Match the upstream thumbnail: 128x128 fit, nearest resample, JPEG."""
    cache = wallpapers_cache_dir / _hash(image)
    thumb = cache / "thumbnail.jpg"
    if not thumb.exists():
        with Image.open(image) as img:
            img.seek(0)  # WE previews can be animated GIF/WebP. Sample frame 0.
            img.load()
            try:
                # NEAREST selects whole pixels. Convert only those pixels,
                # keeping Pillow's original aspect rounding. Disable draft
                # decoding: a reduced JPEG decode would change the palette.
                img.thumbnail((128, 128), Image.Resampling.NEAREST, reducing_gap=None)
            except (ValueError, NotImplementedError):
                img = img.convert("RGB")
                img.thumbnail((128, 128), Image.Resampling.NEAREST)
            rgb = img if img.mode == "RGB" else img.convert("RGB")
            thumb.parent.mkdir(parents=True, exist_ok=True)
            rgb.save(thumb, "JPEG")
    return thumb


def _seed_wallpaper(thumb: Path) -> None:
    """Write the regular-file state the dynamic scheme generator reads.

    Upstream uses symlinks for ``current`` and ``thumbnail.jpg``. Windows only
    allows symlinks with extra privileges, so the bridge writes ordinary files:
    the generator only needs ``thumbnail.jpg`` to compute the palette.
    """
    wallpaper_thumbnail_path.parent.mkdir(parents=True, exist_ok=True)
    if wallpaper_thumbnail_path.is_symlink():
        wallpaper_thumbnail_path.unlink()
    shutil.copyfile(thumb, wallpaper_thumbnail_path)


def _validated(name: str, flavour: str | None, mode: str | None, variant: str | None, fallback_variant: str) -> tuple[str, str, str, str]:
    if name not in get_scheme_names():
        raise ValueError(f"unknown scheme: {name}")
    flavours = get_scheme_flavours(name)
    flavour = flavour if flavour in flavours else flavours[0]
    modes = get_scheme_modes(name, flavour)
    mode = mode if mode in modes else modes[0]
    variant = variant if variant in scheme_variants else fallback_variant
    if variant not in scheme_variants:
        variant = "tonalspot"
    return name, flavour, mode, variant


def _surface_tint(colours: dict[str, str], variant: str) -> dict[str, str]:
    # Keep the optional Windows tint separate from the upstream palette.
    if variant in {"neutral", "monochrome"}:
        return {}
    accent = Hct.from_int(int(colours["primary"], 16))
    chroma = min(accent.chroma, 16)
    result = {}
    for role in (
        "background", "surface", "surfaceDim", "surfaceBright",
        "surfaceContainerLowest", "surfaceContainerLow", "surfaceContainer",
        "surfaceContainerHigh", "surfaceContainerHighest", "surfaceVariant",
    ):
        current = Hct.from_int(int(colours[role], 16))
        if current.chroma < chroma:
            tinted = Hct.from_hct(accent.hue, chroma, current.tone)
            result[role] = f"{tinted.to_int() & 0xffffff:06x}"
    return result


# Bump when the way Faithful picks its sources changes, so cached sources are
# not reused. Role mapping runs on every generation and needs no bump.
_FAITHFUL_VERSION = 1


def _hue_distance(a: float, b: float) -> float:
    distance = abs(a - b) % 360
    return min(distance, 360 - distance)


def _faithful_sources(thumb: Path) -> dict | None:
    """Pick the Faithful palette sources from a wallpaper thumbnail.

    Material's TonalSpot keeps one seed at a fixed low chroma, rotates the
    tertiary hue away from it and tints the surfaces with that seed. Faithful
    keeps what the picture shows instead: up to three accents taken from the
    picture itself, at a chroma close to theirs, and surfaces tinted by the hue
    that covers most of the picture. Returns None for a near-grey picture,
    whose Material palette is already faithful to it.
    """
    with Image.open(thumb) as img, img.convert("RGB") as rgb:
        if _colourfulness_variant(rgb) == "neutral":
            return None
        get_pixels = getattr(rgb, "get_flattened_data", None) or rgb.getdata
        pixels = list(get_pixels())
    quantized = QuantizeCelebi(pixels, 128)
    total = sum(quantized.values()) or 1
    candidates = [(Hct.from_int(argb), count / total) for argb, count in quantized.items()]

    # The same ranking Material uses for its seed, on the same pixels, so
    # primary keeps its hue in both styles.
    seed = _score_module.Score.score(quantized)
    accents = [seed]
    ranked = sorted(
        candidates,
        key=lambda item: item[1] * 70 + (item[0].chroma - 48) * (0.3 if item[0].chroma > 48 else 0.1),
        reverse=True,
    )
    for colour, share in ranked:
        if len(accents) == 3:
            break
        if (colour.chroma >= 14 and colour.tone > 15 and share > 0.004
                and all(_hue_distance(colour.hue, accent.hue) >= 40 for accent in accents)):
            accents.append(colour)

    # Surfaces follow the hue family that covers the most of the picture,
    # in 20 degree buckets, averaged on the colour wheel.
    coverage: dict[int, float] = {}
    for colour, share in candidates:
        if colour.chroma >= 4:
            bucket = int(colour.hue) // 20
            coverage[bucket] = coverage.get(bucket, 0) + share
    dominant_hue, dominant_chroma = seed.hue, 0.0
    if coverage:
        bucket = max(coverage, key=coverage.get)
        family = [(c, s) for c, s in candidates if c.chroma >= 4 and int(c.hue) // 20 == bucket]
        weight = sum(s for _, s in family)
        if weight > 0:
            x = sum(math.cos(math.radians(c.hue)) * s for c, s in family)
            y = sum(math.sin(math.radians(c.hue)) * s for c, s in family)
            dominant_hue = math.degrees(math.atan2(y, x)) % 360
            dominant_chroma = sum(c.chroma * s for c, s in family) / weight
    return {
        "accents": [[a.hue, a.chroma] for a in accents],
        "dominant": [dominant_hue, dominant_chroma],
    }


def _valid_faithful_sources(sources: object) -> bool:
    def valid_pair(pair: object) -> bool:
        if not isinstance(pair, list) or len(pair) != 2:
            return False
        hue, chroma = pair
        return (type(hue) in (int, float) and 0 <= hue <= 360
                and type(chroma) in (int, float) and 0 <= chroma < math.inf)

    if sources is None:
        return True  # A cached near-grey image has no Faithful sources.
    if not isinstance(sources, dict):
        return False
    accents = sources.get("accents")
    return (isinstance(accents, list) and 1 <= len(accents) <= 3
            and all(valid_pair(pair) for pair in accents) and valid_pair(sources.get("dominant")))


def _faithful_colours(sources: dict, mode: str) -> dict[str, str]:
    accents = sources["accents"]
    primary_hue, primary_chroma = accents[0]
    dominant_hue, dominant_chroma = sources["dominant"]
    # Tertiary is the contrasting accent, so it takes the picture's second
    # colour. Material rotates tertiary 60 degrees from the seed, which shows a
    # colour the picture does not have; with one accent Faithful falls back to
    # the background's hue family if it differs, and otherwise stays close to
    # primary. Secondary is a muted companion: the third colour when there is
    # one, else primary's own hue, as in Material.
    if len(accents) > 1:
        tertiary = accents[1]
    elif _hue_distance(dominant_hue, primary_hue) >= 40 and dominant_chroma >= 8:
        tertiary = [dominant_hue, dominant_chroma]
    else:
        tertiary = [(primary_hue + 20) % 360, 28]
    secondary = accents[2] if len(accents) > 2 else [primary_hue, 24]
    neutral_chroma = min(max(dominant_chroma * 0.3, 6), 18)
    scheme = DynamicScheme(
        source_color_hct=Hct.from_hct(primary_hue, primary_chroma, 50),
        variant=Variant.CONTENT,
        contrast_level=0.0,
        is_dark=mode != "light",
        primary_palette=TonalPalette.from_hue_and_chroma(primary_hue, min(max(primary_chroma, 40), 72)),
        secondary_palette=TonalPalette.from_hue_and_chroma(secondary[0], min(max(secondary[1] * 0.7, 20), 40)),
        tertiary_palette=TonalPalette.from_hue_and_chroma(tertiary[0], min(max(tertiary[1], 28), 56)),
        neutral_palette=TonalPalette.from_hue_and_chroma(dominant_hue, neutral_chroma),
        neutral_variant_palette=TonalPalette.from_hue_and_chroma(dominant_hue, neutral_chroma + 4),
    )
    colours = {}
    for colour in MaterialDynamicColors().all_colors:
        colours[colour.name] = colour.get_hct(scheme)
    for name in ("primary", "secondary", "tertiary", "neutral"):
        if f"{name}PaletteKeyColor" in colours:
            colours[f"{name}_paletteKeyColor"] = colours[f"{name}PaletteKeyColor"]
    if "neutralVariantPaletteKeyColor" in colours:
        colours["neutral_variant_paletteKeyColor"] = colours["neutralVariantPaletteKeyColor"]
    return {name: f"{hct.to_int() & 0xffffff:06x}" for name, hct in colours.items()}


def _faithful(thumb: Path | None, scheme: Scheme) -> dict[str, str]:
    """The Faithful style's colour roles for a dynamic scheme.

    Kept beside the upstream palette, like the surface tint, so the shell can
    switch style without another generation. Empty when the user chose a
    grey variant, for a near-grey picture, and for the hard flavour, whose
    darker surfaces are its own look; the shell then shows Material colours.
    """
    if thumb is None or scheme.variant in {"neutral", "monochrome"} or scheme.flavour == "hard":
        return {}
    cache = scheme_cache_dir / compute_hash(thumb) / f"windows-faithful-v{_FAITHFUL_VERSION}.json"
    try:
        sources = json.loads(cache.read_text(encoding="utf-8"))
        if not _valid_faithful_sources(sources):
            raise ValueError("invalid Faithful cache")
    except (OSError, ValueError):
        sources = _faithful_sources(thumb)
        try:
            atomic_dump(cache, sources)
        except OSError:
            # A concurrent reader can deny replacement on Windows. The
            # generated palette is still usable without updating the cache.
            pass
    return {} if sources is None else _faithful_colours(sources, scheme.mode)


def _palette_data(scheme: Scheme, thumb: Path | None = None) -> dict:
    data = {
        "name": scheme.name,
        "flavour": scheme.flavour,
        "mode": scheme.mode,
        "variant": scheme.variant,
        "colours": scheme.colours,
    }
    if scheme.name == "dynamic":
        data["windowsSurfaceTint"] = _surface_tint(scheme.colours, scheme.variant)
        # Committed palettes come from the seeded thumbnail; a preview names its own.
        if thumb is None and wallpaper_thumbnail_path.is_file():
            thumb = wallpaper_thumbnail_path
        data["windowsFaithful"] = _faithful(thumb, scheme)
    return data


def _save_scheme(name: str, flavour: str | None, mode: str | None, variant: str | None,
                 thumb: Path | None = None) -> Scheme:
    # Mutate the process-global Scheme rather than constructing a second one:
    # upstream get_colours_for_image() resolves its scheme through get_scheme(),
    # so a throwaway object would generate colours for the stale global fields.
    scheme = get_scheme()
    name, flavour, mode, variant = _validated(name, flavour, mode, variant, scheme.variant)
    scheme._name = name
    scheme._flavour = flavour
    scheme._mode = mode
    scheme._variant = variant
    scheme._update_colours()
    scheme_path.parent.mkdir(parents=True, exist_ok=True)
    atomic_dump(scheme_path, _palette_data(scheme, thumb))
    return scheme


def _describe(scheme: Scheme) -> dict:
    return {
        "ok": True,
        **_palette_data(scheme),
        "source": str(_current_wallpaper() or "") if scheme.name == "dynamic" else "",
        "path": str(scheme_path),
    }


def _read_persisted_path(path: Path) -> str | None:
    """Read a wallpaper path saved by this helper or by an older cp1252 one.

    New files are UTF-8. A profile written before that change stored accented
    paths in the Windows ANSI code page, and those bytes are not valid UTF-8.
    A successful legacy read is rewritten as UTF-8 so the next launch does not
    depend on the old encoding. Losing the file here would drop a real selection.
    """
    try:
        data = path.read_bytes()
    except OSError:
        return None
    if data.startswith(b"\xef\xbb\xbf"):
        data = data[3:]
    try:
        value = data.decode("utf-8")
        legacy = False
    except UnicodeDecodeError:
        value = data.decode("cp1252")
        legacy = True
    value = value.strip()
    if legacy and value:
        try:
            path.write_text(value, encoding="utf-8")
        except OSError:
            pass
    return value or None


def _current_wallpaper() -> Path | None:
    value = _read_persisted_path(wallpaper_path_path)
    if not value:
        return None
    path = Path(value)
    return path if path.is_file() else None


def _wallpaper_options(thumb: Path, current: Scheme, mode: str | None, variant: str | None, smart: bool) -> tuple[str, str]:
    # The shell's Light, Dark and Auto setting passes a mode; smart scheme then
    # still picks the variant. Without one, smart scheme picks both, as upstream.
    if smart and not variant:
        from caelestia.utils.wallpaper import get_smart_opts
        # The same cached first frame feeds both smart mode and quantization.
        options = get_smart_opts(thumb, thumb.parent)
        mode = mode or options.get("mode")
        variant = options.get("variant")
    return mode or current.mode, variant or current.variant


def _wallpaper_file(image: Path) -> Path:
    image = image.resolve()
    if not image.is_file():
        raise ValueError(f"wallpaper not found: {image}")
    return image


def apply_wallpaper(image: Path, flavour: str | None, mode: str | None, variant: str | None, smart: bool) -> Scheme:
    image = _wallpaper_file(image)
    thumb = _thumbnail(image)
    _seed_wallpaper(thumb)
    current = get_scheme()
    mode, variant = _wallpaper_options(thumb, current, mode, variant, smart)
    scheme = _save_scheme("dynamic", flavour or current.flavour, mode, variant, thumb)
    # Do not mark an image as the saved palette's source until it generated
    # successfully. Both state files live beside the seeded thumbnail.
    wallpaper_path_path.write_text(str(image), encoding="utf-8")
    return scheme


def _read_scheme_state() -> dict | None:
    try:
        data = json.loads(scheme_path.read_bytes())
        return data if isinstance(data, dict) else None
    except (OSError, ValueError):
        return None


def preview_wallpaper(image: Path, smart: bool, mode: str | None = None) -> dict:
    from caelestia.utils.material import get_colours_for_image

    image = _wallpaper_file(image)
    thumb = _thumbnail(image)
    # get_scheme() can create a default scheme. Preview only reads committed
    # state and uses per-image caches; it never seeds the active thumbnail.
    current = Scheme(_read_scheme_state())
    mode, variant = _wallpaper_options(thumb, current, mode, None, smart)
    name, flavour, mode, variant = _validated("dynamic", current.flavour, mode, variant, current.variant)
    scheme = Scheme({"name": name, "flavour": flavour, "mode": mode, "variant": variant, "colours": {}})
    scheme._colours = get_colours_for_image(thumb, scheme)
    return {"ok": True, **_palette_data(scheme, thumb)}


def set_properties(
    name: str | None,
    flavour: str | None,
    mode: str | None,
    variant: str | None,
    image: Path | None = None,
) -> Scheme:
    current = get_scheme()
    target = name or current.name
    # The QML caller passes the current Windows wallpaper so light/dark and
    # variant changes work before the picker has ever run.
    if image is None or not image.is_file():
        image = _current_wallpaper()

    if target == "dynamic":
        if image is None:
            raise ValueError("no wallpaper is set; choose a wallpaper before the dynamic scheme")
        return apply_wallpaper(image, flavour, mode, variant, smart=False)

    if mode is not None and mode not in get_scheme_modes(target, flavour or current.flavour):
        # A light/dark switch of a static scheme without that mode is best
        # served by the wallpaper palette the prototype uses.
        if image is not None:
            return apply_wallpaper(image, flavour, mode, variant, smart=False)
        raise ValueError(f'scheme "{target}" has no {mode} mode')

    if variant is not None and name is None:
        # A variant only changes generated colours. Keep the chosen scheme name
        # when possible by switching to the wallpaper-derived dynamic palette.
        if image is not None:
            return apply_wallpaper(image, flavour, None, variant, smart=False)
        raise ValueError("a scheme variant needs a wallpaper palette; choose a wallpaper first")

    return _save_scheme(target, flavour, mode, variant)


def list_schemes() -> dict:
    current = get_scheme()
    state = _read_scheme_state() or {}
    if current.name == "dynamic" and ("windowsSurfaceTint" not in state or "windowsFaithful" not in state):
        # Earlier Windows builds saved the tint into the base roles, and
        # palettes saved before the Faithful style lack its roles. Regenerate
        # them without changing the saved variant or mode.
        source = _current_wallpaper()
        if source is not None:
            try:
                current = apply_wallpaper(source, current.flavour, current.mode, current.variant, smart=False)
            except (OSError, ValueError):
                pass  # Keep the saved palette when its original image cannot be decoded.
    schemes: dict[str, dict[str, dict[str, str]]] = {}
    for name in get_scheme_names():
        schemes[name] = {}
        for flavour in get_scheme_flavours(name):
            modes = get_scheme_modes(name, flavour)
            mode = current.mode if current.mode in modes else modes[0]
            try:
                scheme = Scheme({
                    "name": name,
                    "flavour": flavour,
                    "mode": mode,
                    "variant": current.variant,
                    "colours": current.colours,
                })
                scheme._update_colours()
            except (OSError, ValueError):
                continue
            schemes[name][flavour] = scheme.colours
    return {
        "ok": True,
        "schemes": schemes,
        "current": {
            "name": current.name,
            "flavour": current.flavour,
            "mode": current.mode,
            "variant": current.variant,
        },
    }


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="win_scheme")
    commands = parser.add_subparsers(dest="command", required=True)

    commands.add_parser("list")

    apply_parser = commands.add_parser("apply-wallpaper")
    apply_parser.add_argument("--image", required=True)
    apply_parser.add_argument("--flavour")
    apply_parser.add_argument("--mode", choices=["light", "dark"])
    apply_parser.add_argument("--variant", choices=scheme_variants)
    apply_parser.add_argument("--smart", choices=["0", "1"], default="1")

    preview_parser = commands.add_parser("preview-wallpaper")
    preview_parser.add_argument("--image", required=True)
    preview_parser.add_argument("--smart", choices=["0", "1"], default="1")
    preview_parser.add_argument("--mode", choices=["light", "dark"])

    set_parser = commands.add_parser("set")
    set_parser.add_argument("--name")
    set_parser.add_argument("--flavour")
    set_parser.add_argument("--mode", choices=["light", "dark"])
    set_parser.add_argument("--variant", choices=scheme_variants)
    set_parser.add_argument("--image")

    mode_parser = commands.add_parser("set-mode")
    mode_parser.add_argument("--mode", required=True, choices=["light", "dark"])
    mode_parser.add_argument("--image")

    variant_parser = commands.add_parser("set-variant")
    variant_parser.add_argument("--variant", required=True, choices=scheme_variants)
    variant_parser.add_argument("--image")

    commands.add_parser("current")

    return parser


def _dispatch(args: argparse.Namespace) -> dict:
    if args.command == "list":
        return list_schemes()
    if args.command == "apply-wallpaper":
        return _describe(apply_wallpaper(
            Path(args.image), args.flavour, args.mode, args.variant, args.smart == "1",
        ))
    if args.command == "preview-wallpaper":
        return preview_wallpaper(Path(args.image), args.smart == "1", args.mode)
    if args.command == "set":
        return _describe(set_properties(
            args.name, args.flavour, args.mode, args.variant,
            Path(args.image) if args.image else None,
        ))
    if args.command == "set-mode":
        return _describe(set_properties(
            None, None, args.mode, None, Path(args.image) if args.image else None,
        ))
    if args.command == "set-variant":
        return _describe(set_properties(
            None, None, None, args.variant, Path(args.image) if args.image else None,
        ))
    current = get_scheme()
    return {
        "ok": True,
        "name": current.name,
        "flavour": current.flavour,
        "mode": current.mode,
        "variant": current.variant,
        "path": str(scheme_path),
    }


def _emit(result: dict) -> None:
    """Write exactly one response line. Library chatter goes to stderr."""
    sys.stdout.write(json.dumps(result, ensure_ascii=True) + "\n")
    sys.stdout.flush()


def _run(argv: list[str]) -> dict:
    args = _parser().parse_args(argv)
    with contextlib.redirect_stdout(sys.stderr):
        return _dispatch(args)


def serve() -> int:
    """Keep the imports and the upstream per-image cache warm between changes.

    The shell starts this once and writes one JSON request per line. Spawning
    an interpreter and importing Pillow/caelestia for every wallpaper switch is
    the dominant generation cost on Windows; the command implementations are
    the same as the one-shot CLI, so colours are unchanged.
    """
    for raw in sys.stdin.buffer:
        line = raw.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
            argv = request.get("args") if isinstance(request, dict) else None
            if (not isinstance(argv, list) or not argv
                    or not all(isinstance(arg, str) for arg in argv)
                    or argv[0] == "serve"):
                raise ValueError("invalid scheme request")
            result = _run(argv)
        except SystemExit:
            # argparse reports usage on stderr and exits; keep serving.
            result = {"ok": False, "error": "invalid scheme request"}
        except Exception as exc:  # a failed request must not stop the worker
            traceback.print_exc(file=sys.stderr)
            result = {"ok": False, "error": str(exc)}
        _emit(result)
    return 0


def main(argv: list[str]) -> int:
    if argv == ["serve"]:
        return serve()
    try:
        result = _run(argv)
        code = 0
    except Exception as exc:  # report a parseable failure, never a bare traceback on stdout
        traceback.print_exc(file=sys.stderr)
        result = {"ok": False, "error": str(exc)}
        code = 1
    _emit(result)
    return code


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
