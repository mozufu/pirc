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
#   restarting it, the chat node is linked again without being touched;
# - after a change to `net` (its published port) and a plain `up -d`, which
#   recreates `net`, the chat node is linked again;
# - with PIRC_COMPOSE_TEST_DAEMON_RESTART=1 (CI: it restarts the host's Docker
#   with sudo), after the Docker daemon restarts, as on a reboot.
# Uses the published ports 127.0.0.1:8787 and 18787 and the network
# 10.247.0.0/29, so do not run it next to a pirc install. Where the host has
# AppArmor, load deploy/docker/apparmor-pirc-bwrap first.
set -euo pipefail
gateway=${1:?gateway image}
node=${2:?node image}
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
project=pirc-test-$$
port=8787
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
status_without_secret() { # prints the HTTP status of a request without the secret
  docker run --rm --network host --entrypoint curl "$node" -s -o /dev/null -w '%{http_code}' \
    -H "Host: pirc.test" -H "x-pirc-user: test-user" "http://127.0.0.1:$port/api/health" || true
}
linked() { # label
  local body=""
  for _ in $(seq 1 60); do
    body=$(docker run --rm --network host -v "$work/secrets/proxy_secret:/proxy_secret:ro" \
      --entrypoint bash "$node" -c 'curl -fsS -H "Host: pirc.test" -H "x-pirc-user: test-user" \
        -H "x-pirc-proxy-secret: $(cat /proxy_secret)" "http://127.0.0.1:$1/api/health"' health "$port" 2> /dev/null || true)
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
status=$(status_without_secret)
[ "$status" = 401 ] && pass "a request without the proxy secret is refused (401)" ||
  fail "a request without the proxy secret got ${status:-no answer}, not 401"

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
# A change to net (here its published port) recreates it on a plain `up -d`;
# gateway and chat join the new network namespace.
sed -i.orig "s|127.0.0.1:8787:8787|127.0.0.1:18787:8787|" "$work/compose.yaml"
compose up -d 2>&1 | tail -n 3
port=18787
linked "after net was recreated by a change to it"
if [ "${PIRC_COMPOSE_TEST_DAEMON_RESTART:-}" = 1 ]; then
  sudo systemctl restart docker
  for _ in $(seq 1 60); do docker info > /dev/null 2>&1 && break; sleep 1; done
  linked "after the Docker daemon restarted"
  compose ps --format '{{.Service}} {{.State}}'
fi

if [ "$failures" = 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
