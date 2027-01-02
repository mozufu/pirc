#!/usr/bin/env bash
# Smoke test of the release images (plans/updates.md, step 5b), on a Linux
# host with Docker and Node.js:
#
#   deploy/docker/smoke.sh <gateway image> <node image> <web image>
#
# Checks, with the image's own user, entrypoint and state directory:
# - both report the workspace's version;
# - the gateway starts on a fresh named volume with a read-only root file
#   system, its secrets given as files, and answers /api/health;
# - the chat node's agent sandbox is ready under the settings of P55 (the
#   narrow seccomp profile of the step 5a spike, an unmasked /proc, no
#   capabilities, no-new-privileges, a read-only root file system), and
#   refused with Docker's defaults, while the node keeps running;
# - the web image runs as 10001 with a read-only root file system and no
#   capabilities, and serves the bundle with the headers, caching and fallback
#   of nix/module.nix (smoke-web.mjs).
#
# Where the host has AppArmor, the narrow run uses the profile named by
# PIRC_SMOKE_APPARMOR (default pirc-bwrap: load
# deploy/docker/apparmor-pirc-bwrap with apparmor_parser first).
set -euo pipefail
gateway=${1:?gateway image}
node=${2:?node image}
web=${3:?web image}
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
version=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$root/Cargo.toml" | head -n 1)
profile_url=https://raw.githubusercontent.com/moby/profiles/refs/tags/seccomp/v0.3.0/seccomp/default.json
narrow=(chroot clone mount pivot_root umount2 unshare)
run_id=pirc-smoke-$$
work=$(mktemp -d)
failures=0

cleanup() {
  docker rm -f "$run_id-gateway" "$run_id-narrow" "$run_id-default" "$run_id-web" \
    > /dev/null 2>&1 || true
  docker volume rm "$run_id-gateway" "$run_id-narrow" "$run_id-default" > /dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
pass() { echo "ok   $1"; }
fail() {
  echo "FAIL $1"
  failures=$((failures + 1))
}

# -- versions and user ------------------------------------------------------------
for image in "$gateway" "$node"; do
  got=$(docker run --rm "$image" --version)
  [ "$got" = "$version" ] && pass "$image --version is $version" || fail "$image --version is $got, not $version"
  user=$(docker run --rm --entrypoint id "$image" -u)
  [ "$user" = 10001 ] && pass "$image runs as 10001" || fail "$image runs as $user"
done

# -- gateway --------------------------------------------------------------------
# Secrets as files, readable by the image's user only (Compose secrets are
# bind mounts too).
mkdir "$work/secrets"
printf '{"chat":"%s"}\n' "$(head -c 36 /dev/urandom | base64 | tr -d '/+=')" > "$work/secrets/node_tokens"
head -c 36 /dev/urandom | base64 | tr -d '/+=' > "$work/secrets/proxy_secret"
chmod 0644 "$work/secrets"/*
hygiene=(--read-only --cap-drop ALL --security-opt no-new-privileges --tmpfs /tmp:rw,exec,mode=1777)
docker run -d --name "$run_id-gateway" "${hygiene[@]}" \
  -v "$run_id-gateway:/var/lib/pirc/gateway" -v "$work/secrets:/run/secrets:ro" \
  -e PIRC_NODE_TOKENS_FILE=/run/secrets/node_tokens \
  -e PIRC_PROXY_SECRET_FILE=/run/secrets/proxy_secret \
  -e PIRC_TRUSTED_PROXIES=127.0.0.1 -e PIRC_ALLOWED_USERS=smoke \
  -e PIRC_ALLOWED_ORIGINS=https://pirc.example -e PIRC_ALLOWED_HOSTS=pirc.example \
  -e PIRC_TIMEZONE=UTC "$gateway" > /dev/null
# /api/health answers only the trusted proxy: ask as the proxy does, from the
# gateway's own loopback, with the shared secret, an allowed host and a user.
healthy=no
for _ in $(seq 1 30); do
  if docker run --rm --network "container:$run_id-gateway" --entrypoint curl "$node" -fsS \
    -H 'Host: pirc.example' -H "x-pirc-proxy-secret: $(cat "$work/secrets/proxy_secret")" \
    -H 'x-pirc-user: smoke' http://127.0.0.1:8787/api/health > "$work/health" 2> /dev/null; then
    healthy=yes
    break
  fi
  sleep 1
done
if [ "$healthy" = yes ]; then
  pass "gateway answers /api/health: $(head -c 200 "$work/health")"
else
  fail "gateway does not answer /api/health"
  docker logs "$run_id-gateway" 2>&1 | tail -n 20
fi

# A PDF that someone sends to a pot: the program that reads it is there.
text=$(printf '%s\n' '%PDF-1.4' \
  '1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj' \
  '2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj' \
  '3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 200]/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj' \
  '4 0 obj<</Length 41>>stream' 'BT /F 18 Tf 20 100 Td (PDF text) Tj ET   ' 'endstream endobj' \
  '5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>endobj' \
  'trailer<</Root 1 0 R>>' '%%EOF' \
  | docker run --rm -i --entrypoint sh "$node" -c 'cat > /tmp/a.pdf && pdftotext /tmp/a.pdf -' 2> /dev/null || true)
case $text in
  *'PDF text'*) pass "the node image reads the text of a PDF" ;;
  *) fail "the node image does not read the text of a PDF: $text" ;;
esac

# -- chat node ------------------------------------------------------------------
curl -fsSL --retry 4 --retry-connrefused --retry-max-time 90 "$profile_url" -o "$work/default.json"
python3 -I "$here/seccomp.py" "$work/default.json" "$work/narrow.json" "${narrow[@]}"
apparmor=()
case $(docker info --format '{{.SecurityOptions}}') in
  *apparmor*) apparmor=(--security-opt "apparmor=${PIRC_SMOKE_APPARMOR:-pirc-bwrap}") ;;
esac
# Against no Gateway (port 9 on its own loopback), as the spike's probe: the
# sandbox verdict comes before the link.
chat() { # name, then engine settings
  local name=$1 log
  shift
  docker run -d --name "$run_id-$name" "${hygiene[@]}" "$@" \
    -v "$run_id-$name:/var/lib/pirc/chat" \
    -e PIRC_NODE_ID=chat -e PIRC_NODE_TOKEN=smoke-token-that-is-long-enough-0123456789 \
    -e PIRC_DAEMON_URL=ws://127.0.0.1:9 -e PIRC_ALLOWED_USERS=smoke "$node" > /dev/null
  # The log is read whole: `grep -q` on a pipe can fail a match under pipefail.
  for _ in $(seq 1 45); do
    log=$(docker logs "$run_id-$name" 2>&1 || true)
    case $log in *'agent sandbox'*) break ;; esac
    sleep 1
  done
  sleep 2
  docker logs "$run_id-$name" > "$work/$name.log" 2>&1
  docker inspect -f '{{.State.Running}}' "$run_id-$name"
}
running=$(chat narrow --security-opt "seccomp=$work/narrow.json" --security-opt systempaths=unconfined "${apparmor[@]}")
if grep -q 'agent sandbox ready' "$work/narrow.log" && [ "$running" = true ]; then
  pass "chat node, P55 settings: agent sandbox ready"
else
  fail "chat node, P55 settings: no ready verdict (running: $running)"
  tail -n 20 "$work/narrow.log"
fi
running=$(chat default)
if grep -q 'no agent can start' "$work/default.log" && [ "$running" = true ]; then
  pass "chat node, Docker's defaults: agents refused, node still running"
else
  fail "chat node, Docker's defaults: not refused (running: $running)"
  tail -n 20 "$work/default.log"
fi

# -- web ------------------------------------------------------------------------
user=$(docker run --rm --entrypoint id "$web" -u)
[ "$user" = 10001 ] && pass "$web runs as 10001" || fail "$web runs as $user"
# The settings of compose.yaml's web service.
docker run -d --name "$run_id-web" --read-only --cap-drop ALL \
  --security-opt no-new-privileges --tmpfs /tmp:mode=1777 -p 127.0.0.1::8080 "$web" > /dev/null
# Docker picks a free port of the host's loopback.
address=$(docker port "$run_id-web" 8080/tcp | head -n 1 || true)
for _ in $(seq 1 30); do
  curl -fs -o /dev/null "http://$address/" 2> /dev/null && break
  sleep 1
done
mount=$(docker exec "$run_id-web" awk '$2 == "/" { print $4 }' /proc/mounts || true)
if [ "$(docker inspect -f '{{.State.Running}}' "$run_id-web")" = true ] && [[ $mount == ro* ]]; then
  pass "web: runs with a read-only root file system"
else
  fail "web: not running with a read-only root file system (mounted ${mount:-?})"
fi
if node "$here/smoke-web.mjs" "http://$address" "$version"; then
  :
else
  fail "web: see the checks above"
  docker logs "$run_id-web" 2>&1 | tail -n 20
fi

if [ "$failures" = 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
