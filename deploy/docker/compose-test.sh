#!/usr/bin/env bash
# Acceptance test of compose.yaml (plans/updates.md steps 5c and 5d) on a
# Linux host with Docker and the Compose plugin, with locally built images:
#
#   deploy/docker/compose-test.sh <gateway image> <node image> <updater image>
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
#   with sudo), after the Docker daemon restarts, as on a reboot;
# - the updater, with a local registry and a GitHub stand-in serving releases
#   made from the images under test (1.0.0 installed, 1.0.1, a 1.0.2 whose
#   Gateway does not start, a withdrawn 1.0.3): it refuses the withdrawn
#   release and changes nothing, updates to 1.0.1 with the chat node linked
#   again, returns to 1.0.1 by itself when 1.0.2 fails, and rolls back to
#   1.0.0;
# - the updater's control socket (step 6a): only the Gateway and the updater
#   see it, owned by the Gateway's user, and the Gateway prepares 1.0.1
#   through it and cancels the plan; a consented plan drains the Gateway
#   behind its fence, which is lifted when the plan ends.
# Uses the published ports 127.0.0.1:8787, 18787 and 15000 and the network
# 10.247.0.0/29, so do not run it next to a pirc install. Where the host has
# AppArmor, load deploy/docker/apparmor-pirc-bwrap first.
set -euo pipefail
gateway=${1:?gateway image}
node=${2:?node image}
updater=${3:?updater image}
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
project=pirc-test-$$
port=8787
failures=0
# From the install directory, as the guide says: the updater service mounts
# the install at the caller's working directory (PWD).
compose() { (cd "$work" && docker compose -p "$project" --project-directory "$work" --env-file "$work/pirc-images.env" "$@"); }
registry=127.0.0.1:15000
helpers=(pirc-test-registry-$$ pirc-test-github-$$)
cleanup() {
  compose down -v > /dev/null 2>&1 || true
  docker rm -f "${helpers[@]}" > /dev/null 2>&1 || true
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
printf 'PIRC_GATEWAY_IMAGE=%s\nPIRC_NODE_IMAGE=%s\nPIRC_UPDATER_IMAGE=%s\n' \
  "$gateway" "$node" "$updater" > "$work/pirc-images.env"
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

# -- The updater (step 5d) ---------------------------------------------------
docker run -d --name "${helpers[0]}" -p "$registry:5000" \
  docker.io/library/registry:3@sha256:66d78699d82f4e3d727920a71d4eea2fca96629a9179a92e3e5374c93283fdf5 > /dev/null
for _ in $(seq 1 30); do curl -fs "http://$registry/v2/" > /dev/null && break; sleep 1; done
release_image() { # base image, version, name[, Dockerfile line]: pushes, prints name@digest
  local tag="$registry/pirc-$3:$2"
  printf 'FROM %s\nLABEL org.opencontainers.image.version=%s\n%s\n' "$1" "$2" "${4:-}" |
    docker build -q -t "$tag" - > /dev/null
  docker push -q "$tag" > /dev/null
  docker image inspect --format '{{index .RepoDigests 0}}' "$tag"
}
g100=$(release_image "$gateway" 1.0.0 gateway)
n100=$(release_image "$node" 1.0.0 node)
g101=$(release_image "$gateway" 1.0.1 gateway)
n101=$(release_image "$node" 1.0.1 node)
g102=$(release_image "$gateway" 1.0.2 gateway 'ENTRYPOINT ["false"]')
n102=$(release_image "$node" 1.0.2 node)
u=$(release_image "$updater" 1.0.0 updater)
printf 'PIRC_GATEWAY_IMAGE=%s\nPIRC_NODE_IMAGE=%s\nPIRC_UPDATER_IMAGE=%s\n' "$g100" "$n100" "$u" \
  > "$work/pirc-images.env"
compose up -d 2>&1 | tail -n 2
linked "1.0.0 installed from the local registry"

# GitHub's three places, as files: the index, the Releases API answer and the
# release file, whose digest the API answer gives. Published three days ago.
python3 -I "$here/updater-test-github.py" "$work/github" "$g101" "$n101" "$g102" "$n102"
docker run -d --name "${helpers[1]}" -v "$work/github:/www:ro" \
  docker.io/library/busybox:1.37.0@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec \
  httpd -f -p 127.0.0.1:8080 -h /www > /dev/null
# The updater joins the stand-in's network namespace, so GitHub is on its
# loopback as PIRC_UPDATES_GITHUB_BASE requires.
printf '%s\n' 'services:' '  updater:' "    network_mode: container:${helpers[1]}" \
  '    environment:' '      PIRC_UPDATES_GITHUB_BASE: http://127.0.0.1:8080' \
  "      PIRC_UPDATER_REGISTRY: $registry" > "$work/updater-test.yaml"
run_updater() { # arguments after `pirc-updater compose`
  (cd "$work" && docker compose -p "$project" --env-file pirc-images.env -f compose.yaml \
    -f updater-test.yaml run --rm --quiet-pull updater compose "$@")
}
running() { # service version
  [ "$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' \
    "$(compose ps -q "$1")")" = "$2" ]
}
names() { grep -q "$1" "$work/pirc-images.env"; }
owner() { python3 -I -c 'import os, sys; s = os.stat(sys.argv[1]); print(s.st_uid, s.st_gid, oct(s.st_mode))' "$1"; }

# Compose fills in PWD (the updater's mount and working directory) when the
# caller's environment has none, as under sudo, cron or systemd.
if (cd "$work" && env -u PWD docker compose -p "$project" --env-file pirc-images.env \
  config --quiet); then
  pass "compose.yaml reads without PWD in the environment"
else
  fail "compose.yaml needs PWD in the environment"
fi

# -- The control socket (step 6a), through the Gateway ---------------------------
# The updater service, with the stand-ins, answers the Gateway on its socket.
compose -f "$work/compose.yaml" -f "$work/updater-test.yaml" up -d updater 2>&1 | tail -n 1
api() { # method path [body]: prints the answer's body and then its status, as the proxy
  docker run --rm --network host -v "$work/secrets/proxy_secret:/proxy_secret:ro" \
    --entrypoint bash "$node" -c 'curl -sS -X "$2" -H "Host: pirc.test" \
      -H "Origin: https://pirc.test" -H "x-pirc-user: test-user" -H "x-pirc-client: web/2" \
      -H "x-pirc-request: 1" -H "content-type: application/json" \
      -H "x-pirc-proxy-secret: $(cat /proxy_secret)" ${4:+--data "$4"} \
      -w "\n%{http_code}" "http://127.0.0.1:$1$3"' api "$port" "$@"
}
socket=/run/pirc-updater/updater.sock
mode=$(compose exec -T updater stat -c '%u %a' "$socket" 2> /dev/null || true)
if [ "$mode" = "10001 600" ] && compose exec -T chat sh -c "test ! -e $socket" 2> /dev/null; then
  pass "control socket: owned by the Gateway's user, mode 0600, not in the chat container"
else
  fail "control socket: ${mode:-missing}, or the chat container sees it"
fi
seen=""
for _ in $(seq 1 30); do
  seen=$(api GET /api/updates/plan)
  case $seen in *'"available":true'*) break ;; esac
  sleep 1
done
prepared=$(api POST /api/updates/plan '{"version":"1.0.1"}')
plan_id=$(grep -o '"id":"upd_[0-9a-f]*"' <<< "$prepared" | head -n 1 | cut -d '"' -f 4)
for _ in $(seq 1 120); do
  seen=$(api GET /api/updates/plan)
  case $seen in *'"state":"ready"'* | *'"state":"aborted"'*) break ;; esac
  sleep 1
done
if [ -n "$plan_id" ] && grep -q '^202$' <<< "$prepared" && grep -q '"state":"ready"' <<< "$seen" &&
  grep -q "\"id\":\"$plan_id\"" <<< "$seen"; then
  pass "control socket: the Gateway prepared 1.0.1 through the updater ($plan_id is ready)"
else
  fail "control socket: no ready plan for 1.0.1"
  echo "$prepared"
  echo "$seen"
  compose logs --tail 20 updater
fi
cancelled=$(api POST /api/updates/plan/cancel "{\"planId\":\"$plan_id\"}")
if grep -q '"state":"aborted"' <<< "$cancelled" && running gateway 1.0.0; then
  pass "control socket: the plan was cancelled and nothing changed"
else
  fail "control socket: the plan was not cancelled"
  echo "$cancelled"
fi

# The drain: a consent sent as the Gateway sends it once the owner's grant is
# spent (the grant itself needs a paired device and the browser, which the
# Gateway's tests cover). The updater reads the release again and drains; the
# Gateway puts up its fence, reports drained, and lifts the fence when the plan
# ends. Backing up is not built yet, so the plan ends aborted.
updater_ask() { # one request line, as the Gateway's user, through Debian's perl-base
  docker run --rm -u 10001:10001 -v "${project}_updater-socket:/run/pirc-updater:ro" \
    --entrypoint perl "$node" -MIO::Socket::UNIX -e '
      my $s = IO::Socket::UNIX->new(Peer => "/run/pirc-updater/updater.sock") or die "$!\n";
      print $s "$ARGV[0]\n"; print scalar <$s>;' "$1"
}
prepared=$(api POST /api/updates/plan '{"version":"1.0.1"}')
plan_id=$(grep -o '"id":"upd_[0-9a-f]*"' <<< "$prepared" | head -n 1 | cut -d '"' -f 4)
for _ in $(seq 1 120); do
  seen=$(api GET /api/updates/plan)
  case $seen in *'"state":"ready"'* | *'"state":"aborted"'*) break ;; esac
  sleep 1
done
digest=$(grep -o '"digest":"[0-9a-f]*"' <<< "$seen" | head -n 1 | cut -d '"' -f 4)
consented=$(updater_ask "{\"protocol\":1,\"request\":{\"op\":\"consent\",\"plan\":\"$plan_id\",\"digest\":\"$digest\",\"choice\":\"now\",\"overrun\":{\"kind\":\"cancel\"}}}")
fenced=no
for _ in $(seq 1 60); do
  seen=$(api GET /api/updates/plan)
  case $seen in *'"draining":true'*) fenced=yes ;; esac
  case $seen in *'"active":null'*'"draining":false'*) break ;; esac
  sleep 1
done
if grep -q '"state":"consented"' <<< "$consented" && [ "$fenced" = yes ] &&
  grep -q '"draining":false' <<< "$seen" && grep -q 'the Gateway drained' <<< "$seen" &&
  running gateway 1.0.0; then
  pass "drain: the consented plan drained the Gateway behind its fence, then the fence was lifted"
else
  fail "drain: the consented plan did not drain the Gateway (fence seen: $fenced)"
  echo "$consented"
  echo "$seen"
  compose logs --tail 20 updater gateway
fi

chmod 0640 "$work/pirc-images.env"
owned=$(owner "$work/pirc-images.env")

cp "$work/pirc-images.env" "$work/before"
refused=$(run_updater update 1.0.3 2>&1 || true)
if grep -q '^error: 1.0.3 was withdrawn' <<< "$refused" && cmp -s "$work/before" "$work/pirc-images.env"; then
  pass "updater: a withdrawn release is refused and nothing is changed"
else
  fail "updater: the withdrawn release was not refused, or the image file changed"
  echo "$refused"
fi
# An updater killed while the new Gateway settles: the next run finds its
# plan in the journal and rolls it back, and does nothing else.
run_updater update 1.0.1 --settle 300 > "$work/killed.log" 2>&1 &
killed_run=$!
for _ in $(seq 1 120); do running gateway 1.0.1 2> /dev/null && break; sleep 1; done
docker kill "$(docker ps -q --filter "label=com.docker.compose.project=$project" \
  --filter label=com.docker.compose.service=updater \
  --filter label=com.docker.compose.oneoff=True)" > /dev/null
wait "$killed_run" || true
killed_plan=$(grep -o 'upd_[0-9a-f]*' "$work/killed.log" | head -n 1)
reconciled=$(run_updater update 1.0.1 --settle 10 2>&1 || true)
if grep -q "plan $killed_plan was interrupted while restarting; the install runs 1.0.0 again" \
  <<< "$reconciled" && running gateway 1.0.0 && names "$g100" &&
  [ ! -e "$work/pirc-images.env.previous" ] &&
  run_updater status 2>&1 | grep -q "last plan: $killed_plan (update 1.0.0 → 1.0.1), rolled_back"; then
  pass "updater: a killed update ($killed_plan) is rolled back by the next run, which does nothing else"
else
  fail "updater: a killed update was not reconciled"
  cat "$work/killed.log"
  echo "$reconciled"
fi
linked "after the killed update was rolled back"

if run_updater update 1.0.1 --settle 10 && running gateway 1.0.1 && running chat 1.0.1 &&
  names "$g101" && grep -q "$g100" "$work/pirc-images.env.previous"; then
  pass "updater: updated to 1.0.1 and kept the 1.0.0 images to return to"
  [ "$(owner "$work/pirc-images.env")" = "$owned" ] &&
    pass "updater: pirc-images.env kept its owner and mode ($owned)" ||
    fail "updater: pirc-images.env is now $(owner "$work/pirc-images.env"), was $owned"
else
  fail "updater: the update to 1.0.1 did not complete"
fi
linked "after the update to 1.0.1"
if ! run_updater update 1.0.2 --settle 10 && running gateway 1.0.1 && names "$g101" &&
  grep -q "$g100" "$work/pirc-images.env.previous"; then
  pass "updater: 1.0.2 did not start and the install runs 1.0.1 again"
else
  fail "updater: a failed update did not return to 1.0.1"
fi
linked "after the failed update to 1.0.2"
if run_updater rollback --settle 10 && running gateway 1.0.0 && running chat 1.0.0 &&
  names "$g100"; then
  pass "updater: rolled back to 1.0.0"
  [ "$(owner "$work/pirc-images.env")" = "$owned" ] &&
    pass "updater: pirc-images.env still has its owner and mode after the rollback" ||
    fail "updater: pirc-images.env is now $(owner "$work/pirc-images.env"), was $owned"
else
  fail "updater: the rollback to 1.0.0 did not complete"
fi
linked "after the rollback to 1.0.0"

if [ "$failures" = 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
