#!/usr/bin/env python3
"""Check the APK's ported code notices and packaged document scripts.

The JavaScript (and WebAssembly) under android/app/src/main/assets/scripts runs
message documents. Every file there must be in the APK with the same bytes, and
the APK must hold no other file under assets/scripts. Needs only Python 3.
"""
from __future__ import annotations

import argparse
import zipfile
from pathlib import Path

ASSETS = Path(__file__).resolve().parent.parent / "android/app/src/main/assets/scripts"
PREFIX = "assets/scripts/"
NOTICE = "assets/flutter_assets/assets/PORTED-NOTICES.txt"


def problems(apk: Path) -> list[str]:
    expected = {PREFIX + file.relative_to(ASSETS).as_posix(): file
                for file in ASSETS.rglob("*") if file.is_file()}
    expected[NOTICE] = Path(__file__).resolve().parent.parent / "assets/PORTED-NOTICES.txt"
    with zipfile.ZipFile(apk) as archive:
        found = {name for name in archive.namelist()
                 if name == NOTICE or (name.startswith(PREFIX) and not name.endswith("/"))}
        changed = [name for name in expected.keys() & found
                   if archive.read(name) != expected[name].read_bytes()]
    return ([f"missing: {name}" for name in sorted(expected.keys() - found)]
            + [f"changed: {name}" for name in sorted(changed)]
            + [f"extra: {name}" for name in sorted(found - expected.keys())])


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", required=True, type=Path)
    apk = parser.parse_args().apk
    wrong = problems(apk)
    if wrong:
        raise SystemExit("APK script assets differ from the source:\n" + "\n".join(wrong))
    count = sum(1 for file in ASSETS.rglob("*") if file.is_file())
    print(f"Verified {count} script assets in {apk.name}")


if __name__ == "__main__":
    main()
