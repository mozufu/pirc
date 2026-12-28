#!/usr/bin/env python3
"""Write the Web bundle's service worker (web/sw.js) for one build.

Flutter's Web output has no content-hashed file names, so the worker cannot be
told what a build contains by hand. After `flutter build web` this script lists
the static files of the build, derives a build id from their bytes, and writes
build/web/sw.js from the template apps/app/web/sw.js with both filled in:

    tool/generate_web_sw.py                 # build/web, what tool/build_web.sh runs
    tool/generate_web_sw.py --web DIR       # another bundle directory

The manifest has two lists:

  engine    CanvasKit's two builds, for Chromium and for the other browsers;
            the worker stores the one its browser uses when it installs.
  precache  the other files it stores then: the page, the bootstrap, the app,
            its assets and icons, and Roboto,
            without which no text is drawn. A bundle without the core files is
            refused.
  lazy      files stored the first time they are asked for: the fallback font
            slices (143 of them, a few at a time).

Everything else in the bundle (the other CanvasKit and Skwasm builds, their
debug symbols, the notices) is not listed, so the worker never touches it. The
build id changes with any listed file or a change of the worker itself, so a
new build gives the browser a new worker.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import sys
from pathlib import Path

APP = Path(__file__).resolve().parent.parent
TEMPLATE = APP / "web" / "sw.js"

PAGE = "index.html"
# Entry files every build has. The worker is not among them: it cannot cache
# itself.
CORE = [
    PAGE,
    "flutter_bootstrap.js",
    "flutter.js",
    "main.dart.js",
    "manifest.json",
    "version.json",
    "favicon.png",
]
# CanvasKit: `canvaskit/chromium` serves Chrome and its relatives, `canvaskit`
# every other browser. The Skwasm and Wimp builds and every `.symbols` file are
# not used by this build.
ENGINE = {
    "chromium": [
        "canvaskit/chromium/canvaskit.js",
        "canvaskit/chromium/canvaskit.wasm",
    ],
    "other": [
        "canvaskit/canvaskit.js",
        "canvaskit/canvaskit.wasm",
    ],
}
PLACEHOLDER_ID = "'__PIRC_BUILD__'"
PLACEHOLDER_MANIFEST = "/* PIRC_MANIFEST */ null"
# Files under fonts/ that are not fonts.
NOT_FONTS = {"LICENSE.txt", "SHA256SUMS"}


def files_under(root: Path, folder: str) -> list[str]:
    base = root / folder
    if not base.is_dir():
        return []
    return sorted(
        path.relative_to(root).as_posix()
        for path in base.rglob("*")
        if path.is_file()
    )


def manifest(web: Path, template: str) -> dict[str, object]:
    engine = [name for names in ENGINE.values() for name in names]
    precache = CORE + files_under(web, "assets") + files_under(web, "icons")
    # The engine's own font: a first visit reads it before there is a worker.
    precache += files_under(web, "fonts/roboto")
    lazy = [
        name
        for name in files_under(web, "fonts")
        if Path(name).name not in NOT_FONTS and name not in precache
    ]
    missing = [name for name in CORE + engine if not (web / name).is_file()]
    if missing:
        raise SystemExit(f"the bundle lacks files the worker needs: {', '.join(missing)}")
    names = sorted(set(precache + engine + lazy))
    digest = hashlib.sha256(template.encode())
    for name in names:
        digest.update(name.encode() + b"\0")
        digest.update(hashlib.sha256((web / name).read_bytes()).digest())
    hashes = {
        name: base64.b64encode(hashlib.sha256((web / name).read_bytes()).digest()).decode()
        for name in sorted(set(precache + engine))
    }
    return {
        "hashes": hashes,
        "build": digest.hexdigest()[:16],
        "precache": sorted(set(precache), key=lambda name: (name != PAGE, name)),
        "lazy": lazy,
        "engine": ENGINE,
    }


def render(template: str, build: str, listing: dict[str, object]) -> str:
    for placeholder in (PLACEHOLDER_ID, PLACEHOLDER_MANIFEST):
        if template.count(placeholder) != 1:
            raise SystemExit(f"the template must contain {placeholder} exactly once")
    text = template.replace(PLACEHOLDER_ID, json.dumps(build))
    payload = {key: listing[key] for key in ("precache", "lazy", "engine", "hashes")}
    return text.replace(
        PLACEHOLDER_MANIFEST, json.dumps(payload, separators=(",", ":"))
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--web", type=Path, default=APP / "build" / "web")
    parser.add_argument("--template", type=Path, default=TEMPLATE)
    args = parser.parse_args()
    web = args.web.resolve()
    if not (web / PAGE).is_file():
        print(f"{web} is not a Web bundle (no {PAGE})", file=sys.stderr)
        return 1
    template = args.template.read_text()
    listing = manifest(web, template)
    out = web / "sw.js"
    out.write_text(
        render(template, str(listing["build"]), listing),
        encoding="utf-8",
    )
    print(
        f"service worker {listing['build']}: "
        f"{len(listing['precache'])} files precached and one CanvasKit, "
        f"{len(listing['lazy'])} on demand"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
