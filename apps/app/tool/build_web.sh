#!/usr/bin/env bash
# Build the production Web bundle of the app into apps/app/build/web.
#
# One place for the flags, used by CI (.github/workflows/client.yml), the release
# script (scripts/package-release.ts) and the Nix package (nix/web.nix). Extra
# arguments go to `flutter build web` (CI and Nix pass --no-pub).
#
#   --no-web-resources-cdn  CanvasKit is served from the bundle (build/web/canvaskit),
#                           not from www.gstatic.com.
#   --pwa-strategy=none     No service worker of Flutter's own (it caches by file
#                           name and would hold old builds). The flag is deprecated
#                           (flutter/flutter#156910) but still works in the pinned
#                           Flutter; the app's own worker (web/sw.js, filled in by
#                           tool/generate_web_sw.py below) is registered by
#                           web/flutter_bootstrap.js, so dropping the flag once
#                           Flutter removes it changes nothing at run time.
#
# Fonts: the engine's fallback fonts are mirrored in web/fonts; the check below
# fails if a Flutter upgrade made the engine name slices that are not mirrored.
set -euo pipefail

app="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$app"

flutter build web --release --no-web-resources-cdn --pwa-strategy=none "$@"

python3 -I tool/mirror_web_fonts.py --check

# Every asset pubspec.yaml declares is in the bundle. The build itself only
# warns, so a packaging that leaves one out of its sources would pass.
python3 -I - <<'PY'
import pathlib, re, sys

declared = re.search(
    r"^  assets:\n((?:    .*\n|\n)+)", pathlib.Path("pubspec.yaml").read_text(), re.M
)
for name in re.findall(r"^    - (\S+)$", declared[1] if declared else "", re.M):
    path = pathlib.Path("build/web/assets", name)
    if not (any(path.iterdir()) if name.endswith("/") and path.is_dir() else path.is_file()):
        sys.exit(f"build/web lacks the declared asset {name}")
PY

# Generated files the bundle does not use: an empty service worker stub and the
# build marker.
rm -f build/web/flutter_service_worker.js build/web/.last_build_id

# The app's service worker: the build's static files and an id made from them.
python3 -I tool/generate_web_sw.py

# CanvasKit must come from the bundle. (flutter.js still names www.gstatic.com as
# the fallback for a build without `useLocalCanvasKit`; it is never used here.)
grep -q 'useLocalCanvasKit":true' build/web/flutter_bootstrap.js || {
  echo "build/web/flutter_bootstrap.js does not use the bundled CanvasKit" >&2
  exit 1
}
