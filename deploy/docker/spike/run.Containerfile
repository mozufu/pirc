# The image the Docker spike runs the node's sandbox tests in (plans/updates.md
# step 5a). Debian trixie: Chromium for amd64 and arm64, and a glibc that runs
# binaries built on Ubuntu 24.04 (build.Containerfile). The tests and the node
# run as an unprivileged user, as the node does on any host.
FROM docker.io/library/debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       bash bubblewrap ca-certificates chromium curl git git-lfs libcap2-bin \
       netcat-openbsd openssh-client procps util-linux \
    && rm -rf /var/lib/apt/lists/*
RUN useradd --uid 10001 --create-home --shell /bin/bash pirc
COPY in-container.sh /usr/local/bin/pirc-spike
USER 10001:10001
WORKDIR /home/pirc
ENTRYPOINT ["/usr/local/bin/pirc-spike"]
