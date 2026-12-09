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
mirrored file is no longer named, or when a file differs from SHA256SUMS.
Other scripts (Arabic, Devanagari, ...) and other CJK variants are not mirrored:
text in them draws as missing-glyph boxes instead of loading from a third party.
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
# Roboto (Latin), Noto Sans TC (the app's Chinese locale), emoji, symbols and math.
FAMILIES = [
    "roboto",
    "notosanstc",
    "notocoloremoji",
    "notosanssymbols",
    "notosanssymbols2",
    "notosansmath",
]


def named_by_engine(main_js: Path) -> set[str]:
    text = main_js.read_text(encoding="utf-8")
    pattern = re.compile(r"\b(?:%s)/v\d+/[A-Za-z0-9_.-]+\.woff2" % "|".join(FAMILIES))
    names = set(pattern.findall(text))
    if not names:
        raise SystemExit(f"{main_js} names no fallback fonts; was it built with this script?")
    return names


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
