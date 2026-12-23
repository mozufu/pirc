# Docker spike (M10 step 5a)

Measures what the node's Linux agent sandbox needs inside a container, and
whether a container without it refuses to start agents. The report is in
[plans/docker-spike.md](../../../plans/docker-spike.md). Nothing here is part of
an install.

- `build.Containerfile`: Ubuntu 24.04 with Rust, to build `pirc-node` and its
  test binaries into the volume `pirc-spike-target`.
- `run.Containerfile` and `in-container.sh`: Debian trixie with bubblewrap and
  Chromium; runs the sandbox tests (counting skips, which pass silently), the
  chat node's start-up probe and Chromium's renderer-sandbox probe as uid 10001.
- `spike.sh <docker|podman> [level...]` (bash 4.4 or later): the same checks
  under each level of container settings, and the level `proc`, what an
  unmasked `/proc` lets the node's user and container root read or write;
  `../seccomp.py` writes the seccomp levels from Docker's pinned default profile;
  the AppArmor candidate it measured is now the install's profile,
  `../apparmor-pirc-bwrap`.
- `compose-check.sh`: the updater's path, the Compose CLI in a container with
  the Docker socket recreating one service from an image-digest file.

On a Linux host with Docker:

```sh
docker build -t localhost/pirc-spike-build:latest -f deploy/docker/spike/build.Containerfile deploy/docker/spike
docker run --rm -v "$PWD":/src:ro -v pirc-spike-target:/target -e CARGO_TARGET_DIR=/target -w /src \
  localhost/pirc-spike-build:latest bash -c 'cargo build --locked -p pirc-node &&
    cargo test --locked --no-run -p pirc-node --tests --message-format=json |
    grep "\"executable\":\"/" > /target/test-binaries.jsonl'
PIRC_SPIKE_LOGS=1 deploy/docker/spike/spike.sh docker   # logs: each test's output in results/
deploy/docker/spike/compose-check.sh
```

The workflow `.github/workflows/docker-spike.yml` runs it all on GitHub's
x86_64 and arm64 Ubuntu runners, by hand.
