#!/usr/bin/env python3
"""Render every app icon asset from the two design SVGs.

The sources are docs/design/brand/app-icon-dark.svg and app-icon-light.svg. Dark is the
default icon everywhere; light is the alternate that Android and macOS switch to while the
app runs. This script writes:

  Android   res/mipmap-*dpi/ic_pirc.png (dark) and ic_pirc_light.png: the legacy icons,
            res/drawable/ic_launcher_foreground.xml (dark), ic_launcher_light_foreground.xml
            and ic_launcher_monochrome.xml: the glyph as a VectorDrawable, scaled into the
            66 dp safe circle of the 108 dp adaptive canvas;
  Web       favicon.png, icons/Icon-{192,512}.png and the maskable pair, all dark, the
            maskable glyph inside the 80 % safe circle on a full-bleed background;
  macOS     the AppIcon set (dark) and the AppIconLight image set the Dock switch uses,
            the rounded square at 824/1024 of the canvas as the macOS template has it;
  App       assets/app_icon/{dark,light}.png: the previews of Settings -> General.

GLYPH_SCALE shrinks the glyph (the stroke path and the dot) in every output so more of the
background shows. Outputs that draw the SVG as it is scale the glyph about the centre of
the viewBox and leave the background alone; outputs that fit the glyph into a safe circle
multiply that circle's radius by GLYPH_SCALE. The design SVGs stay as they are.

It needs only Python 3 and `rsvg-convert` (librsvg; `brew install librsvg`). Run it from
anywhere and commit the result:

    python3 -I apps/app/tool/generate_icons.py

Use --check to verify the recorded inputs and every rendered asset without
depending on the runner's version of librsvg or PNG compression.
"""
from __future__ import annotations

import argparse
import hashlib
import math
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

APP = Path(__file__).resolve().parent.parent
REPO = APP.parent.parent
BRAND = REPO / "docs" / "design" / "brand"

VARIANTS = ("dark", "light")

# The glyph (stroke path and dot) is drawn at this fraction of the design size in every app
# icon output. 1.0 is the design SVG as drawn; 0.9 is 10 % smaller. The background rect, its
# colour and its corner radius never change.
GLYPH_SCALE = 0.9

# Android: the adaptive canvas is 108 dp; launchers mask to at most a 72 dp circle and keep
# the 66 dp circle in the middle clear of any mask or parallax.
ADAPTIVE_CANVAS = 108
ADAPTIVE_SAFE_DIAMETER = 66
# Web maskable icons: the safe zone is a circle of 80 % of the icon.
MASKABLE_SAFE_DIAMETER = 0.8
# macOS draws the icon body at 824 of 1024 and leaves the rest transparent.
MACOS_BODY = 824 / 1024

ANDROID_DENSITIES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
MACOS_SIZES = (16, 32, 64, 128, 256, 512, 1024)


class Icon:
    """One design SVG, read back into its parts."""

    def __init__(self, name: str) -> None:
        self.name = name
        self.text = (BRAND / f"app-icon-{name}.svg").read_text()
        self.viewbox = float(re.search(r'viewBox="0 0 (\d+) \d+"', self.text).group(1))
        rect = re.search(r"<rect[^>]*>", self.text).group(0)
        self.background = re.search(r'fill="(#[0-9A-Fa-f]{6})"', rect).group(1)
        path = re.search(r"<path[^>]*>", self.text).group(0)
        self.path_data = re.search(r' d="([^"]+)"', path).group(1)
        self.stroke = re.search(r'stroke="(#[0-9A-Fa-f]{6})"', path).group(1)
        self.stroke_width = float(re.search(r'stroke-width="([\d.]+)"', path).group(1))
        circle = re.search(r"<circle[^>]*>", self.text).group(0)
        self.dot = tuple(float(re.search(rf'{a}="([\d.]+)"', circle).group(1)) for a in ("cx", "cy", "r"))
        self.dot_fill = re.search(r'fill="(#[0-9A-Fa-f]{6})"', circle).group(1)
        self.rect = re.search(r"<rect[^>]*/>", self.text).group(0)
        self.glyph = "".join(re.findall(r"<(?:path|circle)[^>]*/>", self.text))

    @property
    def body(self) -> str:
        """The icon as drawn: the background, and the glyph scaled about the viewBox centre."""
        c = self.viewbox / 2
        glyph = f'<g transform="translate({c:g} {c:g}) scale({GLYPH_SCALE:g}) translate({-c:g} {-c:g})">{self.glyph}</g>'
        return self.rect + glyph

    def svg(self, body: str, size: float | None = None) -> str:
        size = size or self.viewbox
        return (
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.viewbox:g} {self.viewbox:g}"'
            f' width="{size:g}" height="{size:g}" fill="none">{body}</svg>'
        )


def glyph_circle(icon: Icon) -> tuple[float, float, float]:
    """The smallest circle (centre x, y and radius) holding the glyph, stroke included."""
    points: list[tuple[float, float]] = []
    tokens = re.findall(r"[MHCQ]|-?\d+(?:\.\d+)?", icon.path_data)
    i, cursor, start = 0, (0.0, 0.0), (0.0, 0.0)

    def number() -> float:
        nonlocal i
        i += 1
        return float(tokens[i - 1])

    def line(a, b):
        return [(a[0] + (b[0] - a[0]) * t / 50, a[1] + (b[1] - a[1]) * t / 50) for t in range(51)]

    def bezier(controls):
        n = len(controls) - 1
        out = []
        for k in range(101):
            t = k / 100
            x = y = 0.0
            for j, (px, py) in enumerate(controls):
                w = math.comb(n, j) * (1 - t) ** (n - j) * t**j
                x += w * px
                y += w * py
            out.append((x, y))
        return out

    command = ""
    while i < len(tokens):
        if tokens[i] in "MHCQ":
            command = tokens[i]
            i += 1
        if command == "M":
            cursor = (number(), number())
            points.append(cursor)
        elif command == "H":
            nxt = (number(), cursor[1])
            points += line(cursor, nxt)
            cursor = nxt
        elif command == "C":
            controls = [cursor] + [(number(), number()) for _ in range(3)]
            points += bezier(controls)
            cursor = controls[-1]
        elif command == "Q":
            controls = [cursor] + [(number(), number()) for _ in range(2)]
            points += bezier(controls)
            cursor = controls[-1]
    cx, cy, r = icon.dot
    discs = [(p, icon.stroke_width / 2) for p in points] + [((cx, cy), r)]
    centre = list(discs[0][0])
    for step in range(1, 20001):
        far = max(discs, key=lambda d: math.dist(centre, d[0]) + d[1])
        centre[0] += (far[0][0] - centre[0]) / (step + 1)
        centre[1] += (far[0][1] - centre[1]) / (step + 1)
    radius = max(math.dist(centre, p) + w for p, w in discs)
    return round(centre[0], 3), round(centre[1], 3), round(radius, 3)


def fitted_glyph(icon: Icon, radius_in_canvas: float, canvas: float) -> tuple[float, float, float]:
    """Scale and translation that put the glyph's circle in the middle of a canvas."""
    cx, cy, r = glyph_circle(icon)
    scale = radius_in_canvas / r
    return scale, canvas / 2 - cx * scale, canvas / 2 - cy * scale


def rsvg(svg: str, size: int, out: Path) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["rsvg-convert", "-f", "png", "-w", str(size), "-h", str(size), "-o", str(out)],
        input=svg.encode(),
        check=True,
    )


def maskable_svg(icon: Icon) -> str:
    radius = MASKABLE_SAFE_DIAMETER / 2 * icon.viewbox * GLYPH_SCALE
    scale, tx, ty = fitted_glyph(icon, radius, icon.viewbox)
    body = (
        f'<rect width="{icon.viewbox:g}" height="{icon.viewbox:g}" fill="{icon.background}"/>'
        f'<g transform="translate({tx:.4f} {ty:.4f}) scale({scale:.5f})">{icon.glyph}</g>'
    )
    return icon.svg(body)


def macos_svg(icon: Icon) -> str:
    c = icon.viewbox / 2
    body = f'<g transform="translate({c:g} {c:g}) scale({MACOS_BODY:.6f}) translate({-c:g} {-c:g})">{icon.body}</g>'
    return icon.svg(body)


def vector_xml(icon: Icon, mono: bool) -> str:
    scale, tx, ty = fitted_glyph(icon, ADAPTIVE_SAFE_DIAMETER / 2 * GLYPH_SCALE, ADAPTIVE_CANVAS)
    stroke = "#FF000000" if mono else "#FF" + icon.stroke[1:].upper()
    dot_fill = "#FF000000" if mono else "#FF" + icon.dot_fill[1:].upper()
    cx, cy, r = icon.dot
    disc = f"M{cx - r:g},{cy:g}a{r:g},{r:g} 0 1,0 {2 * r:g},0a{r:g},{r:g} 0 1,0 {-2 * r:g},0z"
    return f"""<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by apps/app/tool/generate_icons.py from docs/design/brand/app-icon-{icon.name}.svg. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="{ADAPTIVE_CANVAS}dp"
    android:height="{ADAPTIVE_CANVAS}dp"
    android:viewportWidth="{ADAPTIVE_CANVAS}"
    android:viewportHeight="{ADAPTIVE_CANVAS}">
    <group
        android:scaleX="{scale:.5f}"
        android:scaleY="{scale:.5f}"
        android:translateX="{tx:.4f}"
        android:translateY="{ty:.4f}">
        <path
            android:pathData="{icon.path_data}"
            android:strokeColor="{stroke}"
            android:strokeWidth="{icon.stroke_width:g}"
            android:strokeLineCap="round"
            android:strokeLineJoin="round" />
        <path
            android:pathData="{disc}"
            android:fillColor="{dot_fill}" />
    </group>
</vector>
"""


def generate(root: Path) -> None:
    icons = {name: Icon(name) for name in VARIANTS}
    dark, light = icons["dark"], icons["light"]
    res = root / "android/app/src/main/res"
    for density, size in ANDROID_DENSITIES.items():
        rsvg(dark.svg(dark.body), size, res / f"mipmap-{density}/ic_pirc.png")
        rsvg(light.svg(light.body), size, res / f"mipmap-{density}/ic_pirc_light.png")
    drawable = res / "drawable"
    drawable.mkdir(parents=True, exist_ok=True)
    (drawable / "ic_launcher_foreground.xml").write_text(vector_xml(dark, mono=False))
    (drawable / "ic_launcher_light_foreground.xml").write_text(vector_xml(light, mono=False))
    (drawable / "ic_launcher_monochrome.xml").write_text(vector_xml(dark, mono=True))

    web = root / "web"
    rsvg(dark.svg(dark.body), 32, web / "favicon.png")
    for size in (192, 512):
        rsvg(dark.svg(dark.body), size, web / f"icons/Icon-{size}.png")
        rsvg(maskable_svg(dark), size, web / f"icons/Icon-maskable-{size}.png")

    catalog = root / "macos/Runner/Assets.xcassets"
    for size in MACOS_SIZES:
        rsvg(macos_svg(dark), size, catalog / f"AppIcon.appiconset/app_icon_{size}.png")
    for size in (512, 1024):
        rsvg(macos_svg(light), size, catalog / f"AppIconLight.imageset/app_icon_light_{size}.png")

    for name, icon in icons.items():
        rsvg(icon.svg(icon.body), 96, root / f"assets/app_icon/{name}.png")


def sums(files: list[Path]) -> str:
    return "".join(
        f"{hashlib.sha256(file.read_bytes()).hexdigest()}  {file.relative_to(REPO)}\n"
        for file in sorted(files)
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    parser.add_argument("--check", action="store_true")
    manifest = APP / "tool/icons.sha256"
    inputs = [Path(__file__).resolve(), *(BRAND / f"app-icon-{name}.svg" for name in VARIANTS)]
    if parser.parse_args().check:
        recorded = manifest.read_text()
        files = [REPO / row.split("  ", 1)[1] for row in recorded.splitlines()]
        for file in files:
            if file not in inputs and (
                not file.resolve().is_relative_to(APP) or file.suffix not in {".png", ".xml"}
            ):
                sys.exit(f"Unexpected icon path: {file}")
        if not set(inputs) < set(files) or recorded != sums(files):
            sys.exit("Icon inputs or outputs changed. Run python3 -I apps/app/tool/generate_icons.py")
        return
    if shutil.which("rsvg-convert") is None:
        sys.exit("rsvg-convert is required (brew install librsvg)")
    with tempfile.TemporaryDirectory() as directory:
        stage = Path(directory)
        generate(stage)
        files = []
        for file in stage.rglob("*"):
            if file.is_file():
                destination = APP / file.relative_to(stage)
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(file, destination)
                files.append(destination)
        manifest.write_text(sums(inputs + files))


if __name__ == "__main__":
    main()
