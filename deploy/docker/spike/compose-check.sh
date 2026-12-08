#!/usr/bin/env bash
# The updater path of plans/updates.md step 5a (P46): the Compose CLI inside a
# container that holds the Docker socket recreates one service from a changed
# image-digest file, and leaves the other service's container alone.
#
#   deploy/docker/spike/compose-check.sh [docker socket]
#
# The socket defaults to DOCKER_HOST's (rootless: $XDG_RUNTIME_DIR/docker.sock)
# or /var/run/docker.sock.
set -euo pipefail
socket=${1:-}
if [ -z "$socket" ]; then
  case ${DOCKER_HOST:-} in
    unix://*) socket=${DOCKER_HOST#unix://} ;;
    *) socket=/var/run/docker.sock ;;
  esac
fi
cli=docker.io/library/docker:29-cli@sha256:f65e9c50deb9606383e317aabf6ea5336a5e81721ff038de7ec988b998a6336c
project=pirc-spike-compose
dir=$(mktemp -d "${TMPDIR:-/tmp}/pirc-compose.XXXXXX")
# shellcheck disable=SC2329 # run by the trap
cleanup() {
  docker compose -p "$project" --project-directory "$dir" down -t 1 >/dev/null 2>&1 || true
  rm -rf "$dir"
}
trap cleanup EXIT

digest() {
  docker pull -q "$1" >/dev/null
  docker image inspect --format '{{index .RepoDigests 0}}' "$1"
}
old=$(digest docker.io/library/busybox:1.36)
new=$(digest docker.io/library/busybox:1.37)
docker pull -q "$cli" >/dev/null

cat >"$dir/compose.yaml" <<'YAML'
services:
  gateway:
    image: ${PIRC_GATEWAY_IMAGE}
    command: ["sleep", "3600"]
  chat:
    image: ${PIRC_NODE_IMAGE}
    command: ["sleep", "3600"]
YAML
printf 'PIRC_GATEWAY_IMAGE=%s\nPIRC_NODE_IMAGE=%s\n' "$old" "$old" >"$dir/pirc-images.env"
docker compose -p "$project" --project-directory "$dir" --env-file "$dir/pirc-images.env" up -d --quiet-pull
chat_before=$(docker compose -p "$project" --project-directory "$dir" ps -q chat)

# What the updater does: the new digest in the file, then one service.
cp "$dir/pirc-images.env" "$dir/pirc-images.env.previous"
printf 'PIRC_GATEWAY_IMAGE=%s\nPIRC_NODE_IMAGE=%s\n' "$new" "$old" >"$dir/pirc-images.env"
docker run --rm -v "$socket:/var/run/docker.sock" -v "$dir:$dir" -w "$dir" "$cli" \
  docker compose -p "$project" --env-file pirc-images.env up -d --no-deps gateway

gateway_image=$(docker inspect --format '{{.Config.Image}}' \
  "$(docker compose -p "$project" --project-directory "$dir" ps -q gateway)")
chat_after=$(docker compose -p "$project" --project-directory "$dir" ps -q chat)
status=0
if [ "$gateway_image" = "$new" ]; then echo "RESULT compose_recreate_one gateway now $new"; else
  echo "RESULT compose_recreate_one FAIL gateway runs $gateway_image"; status=1; fi
if [ "$chat_before" = "$chat_after" ]; then echo "RESULT compose_others_kept chat container unchanged"; else
  echo "RESULT compose_others_kept FAIL chat was recreated"; status=1; fi

# Rollback: the previous file, the same command.
cp "$dir/pirc-images.env.previous" "$dir/pirc-images.env"
docker run --rm -v "$socket:/var/run/docker.sock" -v "$dir:$dir" -w "$dir" "$cli" \
  docker compose -p "$project" --env-file pirc-images.env up -d --no-deps gateway
gateway_image=$(docker inspect --format '{{.Config.Image}}' \
  "$(docker compose -p "$project" --project-directory "$dir" ps -q gateway)")
if [ "$gateway_image" = "$old" ]; then echo "RESULT compose_rollback gateway back on $old"; else
  echo "RESULT compose_rollback FAIL gateway runs $gateway_image"; status=1; fi
exit $status
