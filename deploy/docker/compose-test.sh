#!/usr/bin/env bash
# Acceptance test of compose.yaml (plans/updates.md step 5c) on a Linux host
# with Docker and the Compose plugin, with locally built images:
#
#   deploy/docker/compose-test.sh <gateway image> <node image>
#
# Runs a copy of the install in a temporary directory with disposable
# secrets, as the guide does (docs/deploy/docker.md), and checks, acting as
# the reverse proxy through the published port:
# - the Gateway answers /api/health and the chat node is linked (nodes: 1);
# - the chat node's agent sandbox is ready;
# - a request without the proxy secret is refused;
# - after recreating the Gateway as the updater does (P46) and after
#   restarting it, the chat node is linked again without being touched.
# Uses the published port 127.0.0.1:8787 and the network 10.247.0.0/29, so do
# not run it next to a pirc install. Where the host has AppArmor, load
# deploy/docker/apparmor-pirc-bwrap first.
set -euo pipefail
gateway=${1:?gateway image}
node=${2:?node image}
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
project=pirc-test-$$
failures=0
compose() { docker compose -p "$project" --project-directory "$work" --env-file "$work/pirc-images.env" "$@"; }
cleanup() {
  compose down -v > /dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
pass() { echo "ok   $1"; }
fail() {
  echo "FAIL $1"
  failures=$((failures + 1))
}

cp "$here/compose.yaml" "$here/seccomp-chat.json" "$here/init-secrets.sh" "$work/"
sed -e 's|^PIRC_ALLOWED_USERS=.*|PIRC_ALLOWED_USERS=test-user|' \
  -e 's|^PIRC_ALLOWED_ORIGINS=.*|PIRC_ALLOWED_ORIGINS=https://pirc.test|' \
  -e 's|^PIRC_ALLOWED_HOSTS=.*|PIRC_ALLOWED_HOSTS=pirc.test|' \
  -e 's|^PIRC_TIMEZONE=.*|PIRC_TIMEZONE=UTC|' "$here/gateway.env.example" > "$work/gateway.env"
sed -e 's|^PIRC_ALLOWED_USERS=.*|PIRC_ALLOWED_USERS=test-user|' \
  -e 's|^PIRC_BROWSER_BLOCK_HOSTS=.*|PIRC_BROWSER_BLOCK_HOSTS=pirc.test|' \
  "$here/chat.env.example" > "$work/chat.env"
printf 'PIRC_GATEWAY_IMAGE=%s\nPIRC_NODE_IMAGE=%s\n' "$gateway" "$node" > "$work/pirc-images.env"
"$work/init-secrets.sh" > /dev/null

compose up -d --quiet-pull 2>&1 | tail -n 3

# The reverse proxy on the host: a container in the host's network namespace,
# connecting to the published port, with the secret, a user and an allowed Host.
health() { # extra curl arguments; prints the body, fails on an HTTP error
  docker run --rm --network host -v "$work/secrets/proxy_secret:/proxy_secret:ro" \
    --entrypoint bash "$node" -c 'curl -fsS -H "Host: pirc.test" -H "x-pirc-user: test-user" "$@" http://127.0.0.1:8787/api/health' \
    health "$@"
}
linked() { # label
  local body=""
  for _ in $(seq 1 60); do
    body=$(docker run --rm --network host -v "$work/secrets/proxy_secret:/proxy_secret:ro" \
      --entrypoint bash "$node" -c 'curl -fsS -H "Host: pirc.test" -H "x-pirc-user: test-user" \
        -H "x-pirc-proxy-secret: $(cat /proxy_secret)" http://127.0.0.1:8787/api/health' 2> /dev/null || true)
    case $body in *'"nodes":1'*) break ;; esac
    sleep 1
  done
  case $body in
    *'"nodes":1'*) pass "$1: the chat node is linked ($body)" ;;
    *)
      fail "$1: the chat node is not linked (${body:-no answer})"
      compose logs --tail 20 gateway chat
      ;;
  esac
}

linked "fresh install"
if compose logs chat 2>&1 | grep -q 'agent sandbox ready'; then
  pass "chat node: agent sandbox ready"
else
  fail "chat node: no ready verdict"
  compose logs --tail 20 chat
fi
if health > /dev/null 2>&1; then
  fail "a request without the proxy secret is answered"
else
  pass "a request without the proxy secret is refused"
fi
chat_before=$(compose ps -q chat)
compose up -d --no-deps --force-recreate gateway 2>&1 | tail -n 1
linked "after recreating the gateway"
compose restart gateway 2>&1 | tail -n 1
linked "after restarting the gateway"
if [ -n "$chat_before" ] && [ "$(compose ps -q chat)" = "$chat_before" ]; then
  pass "the chat container was not recreated"
else
  fail "the chat container changed"
fi

if [ "$failures" = 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
