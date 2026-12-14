#!/usr/bin/env bash
# The owner's consent, as the Gateway sends it to the updater once the owner's
# grant is spent (plans/updates.md step 6a), for compose-test.sh's update
# scenarios (crates/pirc-conformance/tests/compose_update.rs):
#
#   compose-test-consent.sh <plan ID> <plan digest>
#
# Asks as the Gateway's user on the updater's socket, which only the Gateway
# and the updater mount, and prints the updater's answer. Needs
# PIRC_STACK_PROJECT (the Compose project) and PIRC_STACK_NODE_IMAGE (any image
# with Debian's perl-base).
set -euo pipefail
request=$(printf '{"protocol":1,"request":{"op":"consent","plan":"%s","digest":"%s","choice":"now","overrun":{"kind":"cancel"}}}' "$1" "$2")
exec docker run --rm -u 10001:10001 -v "${PIRC_STACK_PROJECT}_updater-socket:/run/pirc-updater:ro" \
  --entrypoint perl "$PIRC_STACK_NODE_IMAGE" -MIO::Socket::UNIX -e '
    my $s = IO::Socket::UNIX->new(Peer => "/run/pirc-updater/updater.sock") or die "$!\n";
    print $s "$ARGV[0]\n"; print scalar <$s>;' "$request"
