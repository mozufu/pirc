#!/usr/bin/env python3
"""Keep the Web build's fallback fonts self-hosted in apps/app/web/fonts.

Flutter's CanvasKit engine draws text with Roboto and, for glyphs Roboto lacks
(Chinese, emoji, symbols), downloads Noto font slices from
https://fonts.gstatic.com/s/. The shipped Web bundle must not contact another
host (its Content-Security-Policy forbids it), so the slices the app needs live
under apps/app/web/fonts and web/flutter_bootstrap.js points the engine's
`fontFallbackBaseUrl` at them.

The slice names are part of the engine, so they change with the Flutter version.
After upgrading Flutter, build the app once and run

    tool/mirror_web_fonts.py --update    # download what the engine names, drop the rest
    tool/mirror_web_fonts.py --check     # what the Web build script runs

`--check` fails when the engine names a slice that is not mirrored, when a
mirrored file is no longer named, when a file differs from SHA256SUMS, or when
a mirrored family is missing from LICENSE.txt.

The complete families below cover Roboto and the app's Traditional Chinese UI.
For the other CJK families CanvasKit probes when Roboto lacks a glyph, only the
slices the app's UI actually requests are mirrored (see SELECTED_SLICES);
other scripts (Arabic, Devanagari, ...) are not mirrored and draw as
missing-glyph boxes instead of loading from a third party.
"""
from __future__ import annotations

import argparse
import hashlib
import re
import sys
import urllib.request
from pathlib import Path

APP = Path(__file__).resolve().parent.parent
FONTS = APP / "web" / "fonts"
SUMS = FONTS / "SHA256SUMS"
ORIGIN = "https://fonts.gstatic.com/s/"
# Roboto (Latin and Greek), Noto Sans TC (the app's Chinese locale), Noto Sans
# (the engine's general fallback), emoji, symbols and math: every slice the
# engine names is mirrored for these.
FAMILIES = [
    "roboto",
    "notosans",
    "notosanstc",
    "notocoloremoji",
    "notosanssymbols",
    "notosanssymbols2",
    "notosansmath",
]

# CanvasKit also probes other CJK families when Roboto and the loaded families
# lack a glyph. Mirror only the slices those probes have actually requested:
# the drawer's pi mark, the Traditional Chinese language row before the TC slices register,
# and Traditional Chinese Settings pages. Keeping this list explicit avoids
# shipping whole Korean, Hong Kong and Simplified Chinese fonts. If a new
# screen reports a missing /fonts/<family>/... .N.woff2 request, add its
# suffix here and run --update; otherwise leave the rest unmirrored.
SELECTED_SLICES = {
    "notosanshk": [
        ".112.woff2",
        ".115.woff2",
        ".116.woff2",
        ".117.woff2",
        ".118.woff2",
        ".119.woff2",
    ],
    "notosanskr": [".99.woff2", ".108.woff2"],
    "notosanssc": [
        ".59.woff2",
        ".77.woff2",
        ".79.woff2",
        ".112.woff2",
        ".114.woff2",
        ".116.woff2",
        ".118.woff2",
        ".119.woff2",
    ],
}


def named_by_engine(main_js: Path) -> set[str]:
    text = main_js.read_text(encoding="utf-8")
    families = [*FAMILIES, *SELECTED_SLICES]
    pattern = re.compile(
        r"\b(?:%s)/v\d+/[A-Za-z0-9_.-]+\.woff2" % "|".join(families)
    )
    found = set(pattern.findall(text))
    if not found:
        raise SystemExit(f"{main_js} names no fallback fonts; was it built with this script?")
    wanted = {name for name in found if name.split("/", 1)[0] in FAMILIES}
    for family, suffixes in SELECTED_SLICES.items():
        family_names = [name for name in found if name.startswith(family + "/")]
        for suffix in suffixes:
            matches = [name for name in family_names if name.endswith(suffix)]
            if len(matches) != 1:
                raise SystemExit(
                    f"{main_js} names no unique {family} slice ending in {suffix}"
                )
            wanted.add(matches[0])
    return wanted


def mirrored() -> set[str]:
    return {
        str(path.relative_to(FONTS))
        for path in FONTS.rglob("*.woff2")
        if path.is_file()
    }


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_sums() -> dict[str, str]:
    sums: dict[str, str] = {}
    if SUMS.exists():
        for line in SUMS.read_text(encoding="utf-8").splitlines():
            digest, name = line.split("  ", 1)
            sums[name] = digest
    return sums


def check(main_js: Path) -> int:
    wanted = named_by_engine(main_js)
    have = mirrored()
    sums = read_sums()
    problems = [f"not mirrored: {name}" for name in sorted(wanted - have)]
    problems += [f"no longer named by the engine: {name}" for name in sorted(have - wanted)]
    for name in sorted(have & wanted):
        if sums.get(name) != sha256(FONTS / name):
            problems.append(f"differs from SHA256SUMS: {name}")
    problems += [f"in SHA256SUMS but missing: {name}" for name in sorted(set(sums) - have)]
    license_path = FONTS / "LICENSE.txt"
    if not license_path.is_file():
        problems.append("missing LICENSE.txt")
    else:
        license_text = license_path.read_text(encoding="utf-8")
        for family in sorted({name.split("/", 1)[0] for name in wanted}):
            if f"{family}/" not in license_text:
                problems.append(f"not credited in LICENSE.txt: {family}/")
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        print("Run tool/mirror_web_fonts.py --update, then review the diff.", file=sys.stderr)
        return 1
    print(f"{len(wanted)} fallback font slices mirrored")
    return 0


def update(main_js: Path) -> int:
    wanted = named_by_engine(main_js)
    for name in sorted(mirrored() - wanted):
        (FONTS / name).unlink()
    for name in sorted(wanted):
        target = FONTS / name
        if target.exists():
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(ORIGIN + name, timeout=60) as response:
            data = response.read()
        if not data.startswith(b"wOF2"):
            raise SystemExit(f"{name} is not a WOFF2 file")
        target.write_bytes(data)
    SUMS.write_text(
        "".join(f"{sha256(FONTS / name)}  {name}\n" for name in sorted(wanted)),
        encoding="utf-8",
    )
    for directory in sorted(FONTS.rglob("*"), reverse=True):
        if directory.is_dir() and not any(directory.iterdir()):
            directory.rmdir()
    return check(main_js)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--update", action="store_true", help="download and prune")
    parser.add_argument("--check", action="store_true", help="verify (the default)")
    parser.add_argument(
        "--main-js",
        type=Path,
        default=APP / "build" / "web" / "main.dart.js",
        help="the compiled app that names the fonts",
    )
    args = parser.parse_args()
    return update(args.main_js) if args.update else check(args.main_js)


if __name__ == "__main__":
    sys.exit(main())
