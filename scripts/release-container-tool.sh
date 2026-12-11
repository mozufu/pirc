#!/usr/bin/env bash
# Runs `cargo` or `rustc` from the pinned Rust image on Debian 12 for the Linux
# release archives (.github/workflows/linux-archives.yml, scripts/package-release.ts,
# docs/development/releasing.md).
#
# Why a container: the binaries link the C library of the machine they are built on.
# Built on Debian 12 (bookworm, glibc 2.36) they run on Debian 12 and newer and on
# Ubuntu 24.04 and newer; built on the runner (Ubuntu 24.04, glibc 2.39) they would
# not run on Debian 12. package-release.ts checks the highest GLIBC symbol version of
# each binary against that ceiling.
#
# Everything else of the packaging (git, bun, python3, tar) stays on the host, which
# also runs the built binaries, outside this container. The script is symlinked once
# as `cargo` and once as `rustc`; the name it is called by picks the tool:
#
#   tools=$(mktemp -d)
#   ln -s "$PWD/scripts/release-container-tool.sh" "$tools/cargo"
#   ln -s "$PWD/scripts/release-container-tool.sh" "$tools/rustc"
#   PIRC_RELEASE_CARGO=$tools/cargo PIRC_RELEASE_RUSTC=$tools/rustc \
#     PIRC_RELEASE_WEB_ARCHIVE=<pirc-web-v<version>.tar.gz> bun scripts/package-release.ts
#
# The repository is mounted at its own path, so the absolute paths package-release.ts
# passes mean the same inside. The container runs as the calling user with no
# capabilities; its CARGO_HOME (the crate cache) is dist/cargo-home in the repository.
set -euo pipefail

# The official Rust image on Debian 12, pinned by digest like deploy/docker/Containerfile
# pins its trixie one (the digest is the multi-architecture index: amd64 and arm64).
# The tag is 1.98.1 like rust-toolchain.toml and the release workflow. To change either
# the Rust release or the Debian 12 point release, replace this one line with the new
# tag and its digest (`docker buildx imagetools inspect <tag>`).
image=docker.io/library/rust:1.98.1-slim-bookworm@sha256:ff521445a372125ed4f76e1453a1f8098f2d05332d1601d30db1c1f62757e730

tool=$(basename "$0")
case "$tool" in
  cargo | rustc) ;;
  *)
    echo "Call this script through a symlink named cargo or rustc, not $tool" >&2
    exit 2
    ;;
esac

repo=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
cargo_home="$repo/dist/cargo-home"
mkdir -p "$cargo_home"

args=(
  --rm --init
  --user "$(id -u):$(id -g)"
  --cap-drop ALL --security-opt no-new-privileges
  -v "$repo:$repo" -w "$PWD"
  # As in deploy/docker/Containerfile: the image's toolchain, without rust-toolchain.toml's
  # extra components, which would be downloaded.
  -e "HOME=$cargo_home" -e "CARGO_HOME=$cargo_home"
  -e RUSTUP_TOOLCHAIN=1.98.1 -e CARGO_INCREMENTAL=0 -e CARGO_TERM_COLOR=never
)
# The install kind is fixed when the binary is built (crates/pirc-protocol/src/host.rs).
if [ -n "${PIRC_INSTALL_KIND:-}" ]; then args+=(-e PIRC_INSTALL_KIND); fi

exec docker run "${args[@]}" "$image" "$tool" "$@"
