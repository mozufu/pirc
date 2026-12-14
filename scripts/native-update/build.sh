#!/usr/bin/env bash
# Builds this tree twice, as two product versions, and stages what a native
# update needs (plans/updates.md, step 6): release archives, the release index and
# release files as GitHub would serve them.
#
#   scripts/native-update/build.sh <output directory> [<from> [<to>]]
#
# The product version is the one `[workspace.package] version` in Cargo.toml
# sets (CARGO_PKG_VERSION, which `--version` and /api/capabilities report), so
# each build rewrites that line (cargo rewrites the matching Cargo.lock entries
# itself) and both files are put back afterwards. The archives:
#
#   <from>  the first build            <to>      the second build
#   <to>+1  <to>'s executables, but a Gateway that corrupts its database and
#           exits: an update that must be rolled back
#   <to>+2  <to>'s executables again (for a second try that is killed)
#
# The archives are laid out like a release's (bin/, RELEASE.txt) without the Web
# bundle, which no part of the update reads. The build is not the fat-LTO
# release profile: the update does not depend on it, and CI builds twice.
# <output>/github is the tree to serve on loopback as PIRC_UPDATES_GITHUB_BASE.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
out=${1:?output directory}
from=${2:-1.0.0}
to=${3:-1.0.1}
broken=${to%.*}.$((${to##*.} + 1))
again=${to%.*}.$((${to##*.} + 2))
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) platform=linux-x86_64 ;;
  Linux-aarch64) platform=linux-arm64 ;;
  Darwin-arm64) platform=macos-arm64 ;;
  *)
    echo "no archive for $(uname -s) $(uname -m)" >&2
    exit 1
    ;;
esac
mkdir -p "$out"
out=$(cd "$out" && pwd)
mkdir -p "$out/stage" "$out/archives"
cd "$repo"
restore() { git checkout -- Cargo.toml Cargo.lock; }
trap restore EXIT

build() { # version
  local version=$1
  perl -0pi -e 's/^version = "[^"]*"/version = "'"$version"'"/m' Cargo.toml
  # The same selection as the release archives (one cargo invocation), and the
  # archive install kind. Without fat LTO: the update does not depend on it.
  PIRC_INSTALL_KIND=archive cargo build --release --offline \
    --config 'profile.release.lto=false' --config 'profile.release.codegen-units=16' \
    -p pirc-gateway -p pirc-node -p pirc-updater
  local stage="$out/stage/pirc-v$version-$platform"
  rm -rf "$stage"
  mkdir -p "$stage/bin"
  for role in gateway node updater; do
    test "$(target/release/pirc-$role --version)" = "$version"
    cp "target/release/pirc-$role" "$stage/bin/"
  done
  printf 'pirc %s (local test build)\n' "$version" > "$stage/RELEASE.txt"
}

archive() { # version
  # ustar and no AppleDouble files: only directories and regular files.
  (cd "$out/stage" && COPYFILE_DISABLE=1 tar --format ustar -czf \
    "$out/archives/pirc-v$1-$platform.tar.gz" "pirc-v$1-$platform")
}

cargo fetch --locked
build "$from"
archive "$from"
build "$to"
archive "$to"

# <broken>: the new Gateway damages its database, then fails.
stage="$out/stage/pirc-v$broken-$platform"
rm -rf "$stage"
cp -R "$out/stage/pirc-v$to-$platform" "$stage"
printf 'pirc %s (local test build, its Gateway does not start)\n' "$broken" > "$stage/RELEASE.txt"
cat > "$stage/bin/pirc-gateway" << 'SH'
#!/bin/sh
# The Gateway of a release that cannot migrate: it damages its state, then fails.
[ -z "${PIRC_TEST_MARKER:-}" ] || : > "$PIRC_TEST_MARKER"
find "$PIRC_STATE_DIR" -type f \( -name '*.db' -o -name '*.sqlite' -o -name '*.sqlite3' \) \
  -exec sh -c ': > "$1"' sh {} \;
echo "pirc-gateway: the database cannot be migrated" >&2
exit 1
SH
chmod 755 "$stage/bin/pirc-gateway"
archive "$broken"

# <again>: <to>'s executables under another version.
stage="$out/stage/pirc-v$again-$platform"
rm -rf "$stage"
cp -R "$out/stage/pirc-v$to-$platform" "$stage"
printf 'pirc %s (local test build)\n' "$again" > "$stage/RELEASE.txt"
archive "$again"

python3 -I "$here/github.py" "$out/github" "$platform" "$out/archives" "$from" "$to" "$broken" "$again"
printf '%s\n' "$platform" > "$out/platform"
echo "built $from and $to for $platform in $out"
