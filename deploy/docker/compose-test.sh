#!/usr/bin/env bash
# Acceptance test of compose.yaml (plans/updates.md steps 5c and 5d,
# plans/roadmap.md M11 step 10) on a Linux host with Docker, the Compose plugin
# and Node.js, with locally built images:
#
#   deploy/docker/compose-test.sh <gateway image> <node image> <updater image> \
#     <web image> [<next gateway image> <next node image>]
#
# The checks up to the last section label the first build 1.0.0, 1.0.1 and
# 1.0.2. With the images of a second build (deploy/docker/next-build.py makes its
# source: another version, node protocol and Gateway schema) the last section
# releases that build as 1.0.1 and updates between the two builds (it needs
# cargo, and for the host kill sudo and PIRC_COMPOSE_TEST_DAEMON_RESTART=1).
#
# Runs a copy of the install in a temporary directory with disposable
# secrets, made by setup.sh as the guide does (docs/deploy/docker.md), and
# checks, acting as the reverse proxy through the published port:
# - setup.sh: plain `docker compose` finds the images, nginx accepts the
#   configuration it writes, and its --check passes (setup-test.sh has the rest);
# - the Gateway answers /api/health and the chat node is linked (nodes: 1);
# - the chat node's agent sandbox is ready;
# - every service's container log has its size limit; the Gateway and the chat
#   node each write JSON lines to a log file of their own, mode 0600 in a 0700
#   directory, which can be copied out also from a stopped container; lines
#   written before an update or a rollback are still there after it, also those
#   of an update that was interrupted and put back;
# - the web service answers on its published port with the headers, caching and
#   fallback of nix/module.nix (smoke-web.mjs);
# - GET /api/updates reports the install kind `docker` for both, and that the
#   install serves the Web app exactly while it has the web service (the Gateway
#   then counts a security fix for the Web app as the updater does);
# - a request without the proxy secret is refused;
# - a phone pairs with v2 through the proxy: it asks without an identity, a
#   signed-in browser approves, it claims and then uses its device token; the
#   other routes refuse without an identity;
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
#   again, returns to 1.0.1 and its backed-up state by itself when 1.0.2
#   fails, also when only its web service does not start, and rolls back to
#   1.0.0; each update and rollback recreates web with the release's image,
#   and it serves the app afterwards, also when the updater is killed while web
#   settles;
# - an install without the web service is updated too, and gets neither the
#   service nor its line in pirc-images.env;
# - the updater's control socket (step 6a): only the Gateway and the updater
#   see it, owned by the Gateway's user, and the Gateway prepares 1.0.1
#   through it and cancels the plan;
# - an update approved through the Gateway (step 6a): it drains the Gateway
#   behind its fence, backs up, updates to 1.0.1 and lifts the fence; 1.0.2
#   fails, and 1.0.1 and its state come back, the fence lifted;
# - the updater updating itself after a plan is done (step 6a): the 1.0.1
#   release first lists an updater that never answers, which is replaced and
#   then put back; then one that works, which stays;
# - with a second build, three updates through the Gateway between the two
#   builds, each with a reply in progress, a queued pot wake and a due schedule
#   (crates/pirc-conformance/tests/compose_update.rs; the fake model runs on the
#   host): a successful one, one whose migration fails on the second build, and
#   one whose host dies while the new Gateway settles; and a node of the other
#   build, which the Gateway refuses.
# Uses the published ports 127.0.0.1:8787, 8788, 18787 and 15000 and the network
# 10.247.0.0/29, so do not run it next to a pirc install. Where the host has
# AppArmor, load deploy/docker/apparmor-pirc-bwrap first.
set -euo pipefail
gateway=${1:?gateway image}
node=${2:?node image}
updater=${3:?updater image}
web=${4:?web image}
# A second build, for the update between two builds at the end.
gateway_next=${5:-}
node_next=${6:-}
if [ -n "$gateway_next" ]; then : "${node_next:?next node image}"; fi
here=$(cd "$(dirname "$0")" && pwd)
version=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$here/../../Cargo.toml" | head -n 1)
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
# Whether what a command prints has a line matching. It is read whole first:
# under pipefail, `grep -q` leaving at the first match can break the pipe of
# the command that writes and fail a check that holds.
logged() { # pattern command...
  local pattern=$1 log
  shift
  log=$("$@" 2>&1 || true)
  grep -q "$pattern" <<< "$log"
}

# -- The install, made by setup.sh -------------------------------------------
# The release file names made-up digests; the images under test replace them.
cp "$here"/{compose.yaml,seccomp-chat.json,init-secrets.sh,setup.sh,apparmor-pirc-bwrap} \
  "$here"/{gateway.env.example,chat.env.example,pirc.nginx.conf.example} "$work/"
python3 -I -c '
import json, sys
images = [{"name": f"ghcr.io/mozufu/pirc-{name}", "digest": "sha256:" + "0" * 64}
          for name in ("gateway", "node", "updater", "web")]
json.dump({"format": 1, "version": "1.0.0", "tag": "v1.0.0", "images": images}, sys.stdout)' \
  > "$work/release.json"
setup=(--address https://pirc.test --users test-user --timezone UTC --version 1.0.0
  --release-file "$work/release.json" --proxy nginx --tls-cert /check/tls.pem --tls-key /check/tls.key)
# CI has sudo without a password: the script installs the host's profile there.
if [ "${PIRC_COMPOSE_TEST_DAEMON_RESTART:-}" = 1 ]; then setup+=(--install-apparmor); fi
"$work/setup.sh" "${setup[@]}" < /dev/null
printf 'PIRC_GATEWAY_IMAGE=%s\nPIRC_NODE_IMAGE=%s\nPIRC_WEB_IMAGE=%s\nPIRC_UPDATER_IMAGE=%s\n' \
  "$gateway" "$node" "$web" "$updater" > "$work/pirc-images.env"
# The link .env: a plain `docker compose` in the directory knows the images.
found=$(cd "$work" && docker compose config --images 2>&1 || true)
if grep -qxF "$gateway" <<< "$found" && grep -qxF "$web" <<< "$found"; then
  pass "setup: docker compose finds the images without --env-file"
else
  fail "setup: docker compose does not find the images by itself"
  echo "$found"
fi
# nginx reads the configuration it wrote (the web image's nginx; a
# certificate of its own).
mkdir "$work/check"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=pirc.test \
  -keyout "$work/check/tls.key" -out "$work/check/tls.pem" 2> /dev/null
printf 'pid /tmp/nginx.pid;\nevents {}\nhttp { include /proxy/pirc.nginx.conf; }\n' > "$work/check/nginx.conf"
if docker run --rm --user 0 --entrypoint nginx -v "$work/check:/check:ro" -v "$work/proxy:/proxy:ro" \
  -v "$work/proxy/pirc-proxy-secret.conf:/etc/nginx/pirc-proxy-secret.conf:ro" \
  "$web" -t -c /check/nginx.conf; then
  pass "setup: nginx accepts the configuration it wrote"
else
  fail "setup: nginx refuses the configuration it wrote"
fi

compose up -d --quiet-pull 2>&1 | tail -n 3

# The reverse proxy on the host: a container in the host's network namespace,
# connecting to the published port, with the secret, a user and an allowed Host.
status_without_secret() { # prints the HTTP status of a request without the secret
  docker run --rm --network host --entrypoint curl "$node" -s -o /dev/null -w '%{http_code}' \
    -H "Host: pirc.test" -H "x-pirc-user: test-user" "http://127.0.0.1:$port/api/health" || true
}
api() { # method path [body]: prints the answer's body and then its status, as the proxy
  docker run --rm --network host -v "$work/secrets/proxy_secret:/proxy_secret:ro" \
    --entrypoint bash "$node" -c 'curl -sS -X "$2" -H "Host: pirc.test" \
      -H "Origin: https://pirc.test" -H "x-pirc-user: test-user" -H "x-pirc-client: web/2" \
      -H "x-pirc-request: 1" -H "content-type: application/json" \
      -H "x-pirc-proxy-secret: $(cat /proxy_secret)" ${4:+--data "$4"} \
      -w "\n%{http_code}" "http://127.0.0.1:$1$3"' api "$port" "$@"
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
      # Why a container is not up: its state, and what the daemon says.
      compose ps -aq | xargs -r docker inspect --format \
        '{{.Name}} {{.State.Status}} exit={{.State.ExitCode}} restarts={{.RestartCount}} started={{.State.StartedAt}} finished={{.State.FinishedAt}} {{.State.Error}}'
      sudo -n journalctl -u docker --no-pager --since '-3 min' 2> /dev/null | tail -n 40 || true
      ;;
  esac
}

linked "fresh install"
for _ in $(seq 1 30); do curl -fs -o /dev/null http://127.0.0.1:8788/ && break; sleep 1; done
# Through the published port, as your proxy reaches it (smoke.sh asks the image
# alone).
if node "$here/smoke-web.mjs" http://127.0.0.1:8788 "$version"; then
  pass "web: the service answers on 127.0.0.1:8788 with its headers"
else
  fail "web: see the checks above"
  compose logs --tail 20 web
fi
# The images are built as the Docker install (PIRC_INSTALL_KIND), which About
# shows and picks the update steps by: the Gateway's own kind and the chat node's.
document=$(api GET /api/updates || true)
kinds=$(sed '$d' <<< "$document" | python3 -I -c '
import json, sys
document = json.load(sys.stdin)
chat = [node["installKind"] for node in document["nodes"] if node["role"] == "chat"]
print("gateway", document["gateway"]["installKind"], "chat", *chat)' || true)
if [ "$kinds" = "gateway docker chat docker" ]; then
  pass "install kind: $kinds"
else
  fail "install kind: ${kinds:-no answer}, not docker for both"
  echo "$document"
fi
# compose.yaml tells the Gateway that the install runs the web service, so
# that it counts the waiting period of a Web app fix as the updater does.
serves_web() { # prints True or False, as GET /api/updates says
  api GET /api/updates | sed '$d' | python3 -I -c '
import json, sys
print(json.load(sys.stdin)["gateway"].get("webService", False))' || true
}
[ "$(serves_web)" = True ] && pass "the Gateway knows that the install serves the Web app" ||
  fail "the Gateway does not know that the install has the web service"
# The node logs its verdict just after it links, so wait for it.
for _ in $(seq 1 30); do logged 'agent sandbox ready' compose logs chat && break; sleep 1; done
if logged 'agent sandbox ready' compose logs chat; then
  pass "chat node: agent sandbox ready"
else
  fail "chat node: no ready verdict"
  compose logs --tail 20 chat
fi
# -- Logs (docs/deploy/docker.md) ----------------------------------------------
resolved=$(compose config --format json || true)
if python3 -I -c '
import json, sys
services = json.load(sys.stdin)["services"]
limit = {"driver": "json-file", "options": {"max-size": "10m", "max-file": "5"}}
assert {"net", "gateway", "chat", "web", "updater"} <= set(services), sorted(services)
unlimited = [name for name, service in services.items() if service.get("logging") != limit]
assert not unlimited, unlimited' <<< "$resolved"; then
  pass "logs: every service's container log is limited to five files of 10 MB"
else
  fail "logs: a service's container log has no limit"
fi
gateway_log=/var/lib/pirc/gateway/logs/gateway.jsonl
chat_log=/var/lib/pirc/chat/logs/node.jsonl
# Copies both log files as they are now to $work/<label>.gateway.jsonl and
# $work/<label>.chat.jsonl.
keep_logs() { # label
  local ok=0
  compose exec -T gateway cat "$gateway_log" > "$work/$1.gateway.jsonl" || ok=1
  compose exec -T chat cat "$chat_log" > "$work/$1.chat.jsonl" || ok=1
  return "$ok"
}
extends() { # newer older: whether newer begins with all of older and goes on
  local size
  size=$(wc -c < "$2") || return 1
  [ "$size" -gt 0 ] && [ "$(wc -c < "$1")" -gt "$size" ] && cmp -s <(head -c "$size" "$1") "$2"
}
# Whether both logs still begin with what they held at the older label and have
# more lines at the newer one.
logs_extend() { # older label, newer label
  extends "$work/$2.gateway.jsonl" "$work/$1.gateway.jsonl" &&
    extends "$work/$2.chat.jsonl" "$work/$1.chat.jsonl"
}
# A line still being written has no newline yet and is left out.
json_lines() { # file: it has a line, and every line is a JSON object
  python3 -I -c '
import json, sys
lines = open(sys.argv[1], "rb").read().split(b"\n")[:-1]
assert lines and all(isinstance(json.loads(line), dict) for line in lines)' "$1"
}
keep_logs fresh || true
for service in gateway chat; do
  file=$gateway_log
  if [ "$service" = chat ]; then file=$chat_log; fi
  modes=$(compose exec -T "$service" stat -c %a "${file%/*}" "$file" || true)
  if [ "$modes" = $'700\n600' ] && json_lines "$work/fresh.$service.jsonl"; then
    pass "logs: $service writes JSON lines to $file (0600, directory 0700)"
  else
    fail "logs: $service has no log of JSON lines at $file with modes 700 and 600 (${modes:-none})"
    compose logs --tail 20 "$service"
  fi
done
if compose exec -T gateway test ! -e "$chat_log" && compose exec -T chat test ! -e "$gateway_log"; then
  pass "logs: neither service sees the other's log"
else
  fail "logs: a service sees the other's log"
fi
updater_log=/var/lib/pirc/updater/logs/updater.jsonl
modes=$(compose exec -T updater stat -c %a "${updater_log%/*}" "$updater_log" || true)
compose exec -T updater cat "$updater_log" > "$work/fresh.updater.jsonl" || true
if [ "$modes" = $'700\n600' ] && json_lines "$work/fresh.updater.jsonl"; then
  pass "logs: updater writes JSON lines to $updater_log (0600, directory 0700)"
else
  fail "logs: updater has no log of JSON lines at $updater_log with modes 700 and 600 (${modes:-none})"
fi
# The documented copy, from a stopped container too.
compose stop chat 2>&1 | tail -n 1
if compose cp "chat:${chat_log%/*}" "$work/copied-logs" && [ -s "$work/copied-logs/node.jsonl" ]; then
  pass "logs: copied out of a stopped container"
else
  fail "logs: not copied out of a stopped container"
fi
compose start chat 2>&1 | tail -n 1
linked "after the chat node was stopped and started"

if (cd "$work" && COMPOSE_PROJECT_NAME="$project" ./setup.sh --check); then
  pass "setup: --check passes on the running install"
else
  fail "setup: --check fails on the running install"
fi
status=$(status_without_secret)
[ "$status" = 401 ] && pass "a request without the proxy secret is refused (401)" ||
  fail "a request without the proxy secret got ${status:-no answer}, not 401"

# -- Pairing v2 through the proxy ----------------------------------------------
# The test is the proxy of reverse-proxy.md ("Pairing routes"): it adds the
# secret to every request, and an identity only to a signed-in browser's. The
# app that pairs sends none.
proxied() { # method path [curl option...]: prints the answer's body and then its status
  local method=$1 path=$2
  shift 2
  curl -sS -X "$method" -H "Host: pirc.test" \
    -H "x-pirc-proxy-secret: $(cat "$work/secrets/proxy_secret")" \
    -H "x-pirc-request: 1" -H "content-type: application/json" "$@" \
    -w '\n%{http_code}' "http://127.0.0.1:$port$path" || true
}
app=(-H "x-pirc-client: android/2")
browser=(-H "x-pirc-client: web/2" -H "x-pirc-user: test-user" -H "Origin: https://pirc.test")
status_of() { tail -n 1 <<< "$1"; }
value_of() { # answer, then the keys down to the value: prints it, or nothing
  sed '$d' <<< "$1" | python3 -I -c '
import json, sys
value = json.load(sys.stdin)
for key in sys.argv[1:]:
    value = value[key]
print(value)' "${@:2}" 2> /dev/null || true
}
verifier=$(python3 -I -c 'import secrets; print(secrets.token_urlsafe(32))')
challenge=$(printf %s "$verifier" | sha256sum | cut -d ' ' -f 1)
asked=$(proxied POST /api/pairing/requests "${app[@]}" \
  --data "{\"deviceName\":\"compose phone\",\"platform\":\"android\",\"challenge\":\"$challenge\"}")
request=$(value_of "$asked" id)
if [ "$(status_of "$asked")" = 201 ] && [ -n "$request" ]; then
  pass "pairing: the app asks without an identity"
else
  fail "pairing: the request was not created"
  echo "$asked"
fi
approval=/api/pairing/approvals/$request
claim=/api/pairing/requests/$request/claim
accepted=""
for route in "GET $approval" "POST $approval/approve" "POST $approval/deny" \
  "GET /api/sessions" "GET /api/device" "GET /api/devices"; do
  read -r method path <<< "$route"
  body=()
  if [ "$method" = POST ]; then body=(--data '{}'); fi
  # With an allowed Origin, so that only the missing identity can refuse it.
  got=$(status_of "$(proxied "$method" "$path" "${app[@]}" -H "Origin: https://pirc.test" "${body[@]}")")
  [ "$got" = 401 ] || accepted="$accepted $method $path got $got;"
done
[ -z "$accepted" ] && pass "pairing: the approval and the other routes refuse without an identity (401)" ||
  fail "pairing: without an identity,$accepted"
waiting=$(proxied POST "$claim" "${app[@]}" --data "{\"verifier\":\"$verifier\"}")
approved=$(proxied POST "$approval/approve" "${browser[@]}" --data '{}')
code=$(value_of "$approved" code)
if [ "$(status_of "$waiting")" = 202 ] && [ "$(status_of "$approved")" = 200 ] && [ -n "$code" ]; then
  pass "pairing: the app's claim waits until the signed-in browser approves"
else
  fail "pairing: not approved (claim before it: $(status_of "$waiting"), approval: $(status_of "$approved"))"
fi
claimed=$(proxied POST "$claim" "${app[@]}" --data "{\"verifier\":\"$verifier\",\"code\":\"$code\"}")
token=$(value_of "$claimed" token)
case $token in
  pirc_dev_*) pass "pairing: the app claims its device token without an identity" ;;
  *) fail "pairing: no device token ($(status_of "$claimed"))" ;;
esac
device=$(proxied GET /api/device "${app[@]}" -H "Authorization: Bearer $token")
sessions=$(proxied GET /api/sessions "${app[@]}" -H "Authorization: Bearer $token")
if [ "$(status_of "$device")" = 200 ] && [ "$(value_of "$device" device name)" = "compose phone" ] &&
  [ "$(status_of "$sessions")" = 200 ]; then
  pass "pairing: the device token works with no identity"
else
  fail "pairing: the device token is refused (device: $(status_of "$device"), sessions: $(status_of "$sessions"))"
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
docker run -d --restart unless-stopped --name "${helpers[0]}" -p "$registry:5000" \
  docker.io/library/registry:3@sha256:66d78699d82f4e3d727920a71d4eea2fca96629a9179a92e3e5374c93283fdf5 > /dev/null
for _ in $(seq 1 30); do curl -fs "http://$registry/v2/" > /dev/null && break; sleep 1; done
release_image() { # base image, version, name[, Dockerfile line[, tag suffix]]: pushes, prints name@digest
  local tag="$registry/pirc-$3:$2${5:+-$5}"
  printf 'FROM %s\nLABEL org.opencontainers.image.version=%s\n%s\n' "$1" "$2" "${4:-}" |
    docker build -q -t "$tag" - > /dev/null
  docker push -q "$tag" > /dev/null
  docker image inspect --format '{{index .RepoDigests 0}}' "$tag"
}
g100=$(release_image "$gateway" 1.0.0 gateway)
n100=$(release_image "$node" 1.0.0 node)
w100=$(release_image "$web" 1.0.0 web)
g101=$(release_image "$gateway" 1.0.1 gateway)
n101=$(release_image "$node" 1.0.1 node)
w101=$(release_image "$web" 1.0.1 web)
g102=$(release_image "$gateway" 1.0.2 gateway 'ENTRYPOINT ["false"]')
n102=$(release_image "$node" 1.0.2 node)
w102=$(release_image "$web" 1.0.2 web)
u=$(release_image "$updater" 1.0.0 updater)
# The updaters 1.0.1 lists: first one whose `compose serve` never answers on
# the socket (its other commands, the swap helper among them, work), then one
# that works.
u101bad=$(release_image "$updater" 1.0.1 updater \
  'ENTRYPOINT ["sh", "-c", "case $2 in serve) exec sleep infinity ;; esac; exec pirc-updater \"$@\"", "pirc-updater"]' bad)
u101=$(release_image "$updater" 1.0.1 updater)
printf 'PIRC_GATEWAY_IMAGE=%s\nPIRC_NODE_IMAGE=%s\nPIRC_WEB_IMAGE=%s\nPIRC_UPDATER_IMAGE=%s\n' \
  "$g100" "$n100" "$w100" "$u" > "$work/pirc-images.env"
compose up -d 2>&1 | tail -n 2
linked "1.0.0 installed from the local registry"

# GitHub's three places, as files: the index, the Releases API answer and the
# release file, whose digest the API answer gives. Published three days ago.
python3 -I "$here/updater-test-github.py" "$work/github" "$g101" "$n101" "$w101" \
  "$g102" "$n102" "$w102" "$u101bad"
docker run -d --restart unless-stopped --name "${helpers[1]}" -v "$work/github:/www:ro" \
  docker.io/library/busybox:1.37.0@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec \
  httpd -f -p 127.0.0.1:8080 -h /www > /dev/null
# The updater joins the stand-in's network namespace, so GitHub is on its
# loopback as PIRC_UPDATES_GITHUB_BASE requires.
printf '%s\n' 'services:' '  updater:' "    network_mode: container:${helpers[1]}" \
  '    environment:' '      PIRC_UPDATES_GITHUB_BASE: http://127.0.0.1:8080' \
  "      PIRC_UPDATER_REGISTRY: $registry" \
  '    command: [compose, serve, --socket-owner, "10001:10001", --settle, "10"]' \
  > "$work/updater-test.yaml"
run_updater() { # arguments after `pirc-updater compose`
  (cd "$work" && docker compose -p "$project" --env-file pirc-images.env -f compose.yaml \
    -f updater-test.yaml run --rm --quiet-pull updater compose "$@")
}
running() { # service version
  [ "$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' \
    "$(compose ps -q "$1")")" = "$2" ]
}
web_runs() { # version: the web service runs that version's image and serves the app
  local page
  running web "$1" &&
    page=$(curl -fs --retry 10 --retry-delay 1 --retry-all-errors http://127.0.0.1:8788/) &&
    grep -q flutter_bootstrap.js <<< "$page"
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
# As compose.override.yaml, so the Compose the updater runs itself (its own
# update) reads the stand-ins too.
cp "$work/updater-test.yaml" "$work/compose.override.yaml"
compose up -d updater 2>&1 | tail -n 1
# The updater's own update after a plan is done: waits until the try of
# `image` ended, prints how.
self_updated() { # image
  local tried=""
  for _ in $(seq 1 300); do
    tried=$(compose exec -T updater cat /var/lib/pirc/updater/updater-attempt 2> /dev/null || true)
    case $tried in "$1"$'\n'done* | "$1"$'\n'"rolled back"*) break ;; esac
    sleep 1
  done
  sed -n 2p <<< "$tried"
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
# An updater killed while a new service settles: the next run finds its plan in
# the journal and rolls it back, and does nothing else. It is killed once web,
# recreated last, runs 1.0.1, so that every service has been replaced.
keep_logs before-killed || true
run_updater update 1.0.1 --settle 8 > "$work/killed.log" 2>&1 &
killed_run=$!
for _ in $(seq 1 240); do running web 1.0.1 2> /dev/null && break; sleep 0.5; done
replaced=no
if running web 1.0.1; then replaced=yes; fi
docker kill "$(docker ps -q --filter "label=com.docker.compose.project=$project" \
  --filter label=com.docker.compose.service=updater \
  --filter label=com.docker.compose.oneoff=True)" > /dev/null
wait "$killed_run" || true
killed_plan=$(grep -o 'upd_[0-9a-f]*' "$work/killed.log" | head -n 1)
# What the logs hold while the new containers run, before the rollback.
keep_logs during-killed || true
reconciled=$(run_updater update 1.0.1 --settle 10 2>&1 || true)
if [ "$replaced" = yes ] &&
  grep -q "plan $killed_plan was interrupted while restarting; the install runs 1.0.0 again" \
    <<< "$reconciled" && running gateway 1.0.0 && names "$g100" && web_runs 1.0.0 && names "$w100" &&
  [ ! -e "$work/pirc-images.env.previous" ] &&
  logged "last plan: $killed_plan (update 1.0.0 → 1.0.1), rolled_back" run_updater status; then
  pass "updater: a killed update ($killed_plan) is rolled back by the next run, web too, which does nothing else"
else
  fail "updater: a killed update was not reconciled (web had been replaced: $replaced)"
  cat "$work/killed.log"
  echo "$reconciled"
fi
linked "after the killed update was rolled back"
keep_logs after-killed || true
if logs_extend before-killed during-killed && logs_extend during-killed after-killed; then
  pass "logs: the lines of an update that was put back, and those before it, are still there"
else
  fail "logs: lines were lost when the interrupted update was put back"
fi
compose exec -T updater cat "$updater_log" > "$work/after.updater.jsonl" || true
if extends "$work/after.updater.jsonl" "$work/fresh.updater.jsonl" &&
  json_lines "$work/after.updater.jsonl"; then
  pass "logs: the updater's file has the lines of the runs by hand"
else
  fail "logs: the updater's file has no lines of the runs by hand"
fi

keep_logs before-update || true
if run_updater update 1.0.1 --settle 10 && running gateway 1.0.1 && running chat 1.0.1 &&
  names "$g101" && web_runs 1.0.1 && names "$w101" &&
  grep -q "$g100" "$work/pirc-images.env.previous"; then
  pass "updater: updated to 1.0.1 and kept the 1.0.0 images to return to"
  [ "$(owner "$work/pirc-images.env")" = "$owned" ] &&
    pass "updater: pirc-images.env kept its owner and mode ($owned)" ||
    fail "updater: pirc-images.env is now $(owner "$work/pirc-images.env"), was $owned"
else
  fail "updater: the update to 1.0.1 did not complete"
fi
# The updater 1.0.1 lists never answers: it is put back.
outcome=$(self_updated "$u101bad")
answers=$(api GET /api/updates/plan)
if [ "$outcome" = "rolled back" ] && names "$u" && ! names "$u101bad" &&
  grep -q '"available":true' <<< "$answers"; then
  pass "updater: its own update to an updater that never answers was put back"
else
  fail "updater: its own update to a broken updater ended ${outcome:-unknown}"
  compose logs --tail 30 updater
fi
linked "after the update to 1.0.1"
keep_logs after-update || true
if logs_extend before-update after-update; then
  pass "logs: the lines from before the update are still there"
else
  fail "logs: lines were lost in the update to 1.0.1"
fi
failed=$(run_updater update 1.0.2 --settle 10 2>&1 || true)
if grep -q "state from before plan upd_[0-9a-f]* is restored" <<< "$failed" &&
  running gateway 1.0.1 && names "$g101" && web_runs 1.0.1 && names "$w101" &&
  grep -q "$g100" "$work/pirc-images.env.previous"; then
  pass "updater: 1.0.2 did not start and the install runs 1.0.1 again, its state restored"
else
  fail "updater: a failed update did not return to 1.0.1"
  echo "$failed"
fi
linked "after the failed update to 1.0.2"

# The same release with a Gateway and a Node that start and a web service that
# does not: web is replaced last, so all three have been by then. The releases
# of the next section put the first 1.0.2 back.
g102web=$(release_image "$gateway" 1.0.2 gateway "" web)
w102bad=$(release_image "$web" 1.0.2 web 'ENTRYPOINT ["false"]' bad)
python3 -I "$here/updater-test-github.py" "$work/github" "$g101" "$n101" "$w101" \
  "$g102web" "$n102" "$w102bad" "$u101bad"
web_before=$(compose ps -q web)
failed=$(run_updater update 1.0.2 --settle 3 2>&1 || true)
if grep -q "gateway is running $g102web" <<< "$failed" && grep -Eq "web (restarted|stopped) " <<< "$failed" &&
  grep -q "state from before plan upd_[0-9a-f]* is restored" <<< "$failed" &&
  running gateway 1.0.1 && running chat 1.0.1 && names "$g101" && web_runs 1.0.1 && names "$w101" &&
  [ "$(compose ps -q web)" != "$web_before" ] && grep -q "$w100" "$work/pirc-images.env.previous"; then
  pass "updater: 1.0.2's web service did not start; all three services run 1.0.1 again"
else
  fail "updater: a failing web service did not return the install to 1.0.1"
  echo "$failed"
fi
linked "after the failed web service of 1.0.2"

keep_logs before-rollback || true
if run_updater rollback --settle 10 && running gateway 1.0.0 && running chat 1.0.0 &&
  names "$g100" && web_runs 1.0.0 && names "$w100"; then
  pass "updater: rolled back to 1.0.0"
  [ "$(owner "$work/pirc-images.env")" = "$owned" ] &&
    pass "updater: pirc-images.env still has its owner and mode after the rollback" ||
    fail "updater: pirc-images.env is now $(owner "$work/pirc-images.env"), was $owned"
else
  fail "updater: the rollback to 1.0.0 did not complete"
fi
linked "after the rollback to 1.0.0"
keep_logs after-rollback || true
if logs_extend before-rollback after-rollback; then
  pass "logs: the lines from before the rollback are still there"
else
  fail "logs: lines were lost in the rollback to 1.0.0"
fi

# -- An install without the web service ----------------------------------------
# One made before the service, or one that does without it: no `web` in
# compose.yaml and no Web line in pirc-images.env.
cp "$work/compose.yaml" "$work/compose.yaml.web"
python3 -I - "$work/compose.yaml" << 'PY'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
# The service, up to the next one, and its network.
text, service = re.subn(r"\n  web:\n    image:.*?(?=\n  updater:\n)", "", text, flags=re.S)
text, network = re.subn(r"\n  web:\n(?=\nvolumes:\n)", "", text)
assert service == 1 and network == 1, (service, network)
open(path, "w", encoding="utf-8").write(text)
PY
sed -i '/^PIRC_WEB_IMAGE=/d' "$work/pirc-images.env"
web_containers() {
  docker ps -aq --filter "label=com.docker.compose.project=$project" \
    --filter label=com.docker.compose.service=web
}
compose up -d --remove-orphans 2>&1 | tail -n 3
if [ -z "$(web_containers)" ] && run_updater update 1.0.1 --settle 3 && running gateway 1.0.1 &&
  running chat 1.0.1 && names "$g101" && ! names PIRC_WEB_IMAGE && [ -z "$(web_containers)" ]; then
  pass "without the web service: updated to 1.0.1, neither the service nor its image added"
else
  fail "without the web service: the update to 1.0.1 did not go through"
fi
linked "after the update without the web service"
[ "$(serves_web)" = False ] && pass "without the web service: the Gateway counts no Web app" ||
  fail "without the web service: the Gateway still says it serves the Web app"
if run_updater rollback --settle 3 && running gateway 1.0.0 && running chat 1.0.0 && names "$g100"; then
  pass "without the web service: rolled back to 1.0.0"
else
  fail "without the web service: the rollback to 1.0.0 did not complete"
fi
# Back with the service, as docker.md adds it.
mv "$work/compose.yaml.web" "$work/compose.yaml"
printf 'PIRC_WEB_IMAGE=%s\n' "$w100" >> "$work/pirc-images.env"
compose up -d 2>&1 | tail -n 3
if web_runs 1.0.0; then
  pass "the web service added again runs 1.0.0"
else
  fail "the web service added again does not serve 1.0.0"
  compose logs --tail 20 web
fi
linked "after the web service was added again"
[ "$(serves_web)" = True ] && pass "the Gateway counts the Web app again" ||
  fail "the Gateway does not know that the web service is back"

# -- An update approved through the Gateway (step 6a) --------------------------
# A consent sent as the Gateway sends it once the owner's grant is spent (the
# grant itself needs a paired device and the browser, which the Gateway's tests
# cover). The updater reads the release again and drains; the Gateway puts up
# its fence and reports drained; the updater backs up, swaps and commits, and
# the new Gateway lifts the fence. 1.0.2 does not start: the updater puts back
# 1.0.1 and the state from before, whose Gateway lifts the fence.
updater_ask() { # one request line, as the Gateway's user, through Debian's perl-base
  docker run --rm -u 10001:10001 -v "${project}_updater-socket:/run/pirc-updater:ro" \
    --entrypoint perl "$node" -MIO::Socket::UNIX -e '
      my $s = IO::Socket::UNIX->new(Peer => "/run/pirc-updater/updater.sock") or die "$!\n";
      print $s "$ARGV[0]\n"; print scalar <$s>;' "$1"
}
update_through_gateway() { # version: prints the last answer of GET /api/updates/plan
  local prepared plan_id seen digest
  prepared=$(api POST /api/updates/plan "{\"version\":\"$1\"}")
  plan_id=$(grep -o '"id":"upd_[0-9a-f]*"' <<< "$prepared" | head -n 1 | cut -d '"' -f 4)
  for _ in $(seq 1 120); do
    seen=$(api GET /api/updates/plan)
    case $seen in *'"state":"ready"'* | *'"state":"aborted"'*) break ;; esac
    sleep 1
  done
  digest=$(grep -o '"digest":"[0-9a-f]*"' <<< "$seen" | head -n 1 | cut -d '"' -f 4)
  updater_ask "{\"protocol\":1,\"request\":{\"op\":\"consent\",\"plan\":\"$plan_id\",\"digest\":\"$digest\",\"choice\":\"now\",\"overrun\":{\"kind\":\"cancel\"}}}" > "$work/consented"
  echo no > "$work/fenced"
  for _ in $(seq 1 300); do
    seen=$(api GET /api/updates/plan 2> /dev/null || true)
    case $seen in *'"draining":true'*) echo yes > "$work/fenced" ;; esac
    case $seen in *'"active":null'*'"draining":false'*) break ;; esac
    sleep 1
  done
  echo "$seen"
}
# 1.0.1 now lists an updater that works.
python3 -I "$here/updater-test-github.py" "$work/github" "$g101" "$n101" "$w101" \
  "$g102" "$n102" "$w102" "$u101"
web_before=$(compose ps -q web)
seen=$(update_through_gateway 1.0.1)
fenced=$(cat "$work/fenced")
granted=$(grep -o '"id":"upd_[0-9a-f]*"' <<< "$seen" | head -n 1 | cut -d '"' -f 4 || true)
if grep -q '"state":"consented"' "$work/consented" && [ "$fenced" = yes ] &&
  grep -q '"state":"done"' <<< "$seen" && grep -q '"draining":false' <<< "$seen" &&
  running gateway 1.0.1 && running chat 1.0.1 && names "$g101" && web_runs 1.0.1 && names "$w101" &&
  [ "$(compose ps -q web)" != "$web_before" ]; then
  pass "update through the Gateway: drained behind the fence, backed up, updated to 1.0.1, fence lifted"
else
  fail "update through the Gateway: not updated to 1.0.1 (fence seen: $fenced)"
  cat "$work/consented"
  echo "$seen"
  compose logs --tail 30 updater gateway
fi
linked "after the update to 1.0.1 through the Gateway"
snapshots=$(compose exec -T updater ls /var/lib/pirc/updater/snapshots 2> /dev/null || true)
if [ -n "$granted" ] && grep -q "^$granted\$" <<< "$snapshots" &&
  [ "$(wc -l <<< "$snapshots" | tr -d ' ')" -le 3 ]; then
  pass "update through the Gateway: backed up as $granted; at most three snapshots kept"
else
  fail "update through the Gateway: no snapshot of ${granted:-the plan}, or more than three"
  echo "$snapshots"
fi
outcome=$(self_updated "$u101")
answers=$(api GET /api/updates/plan)
if [ "$outcome" = done ] && names "$u101" &&
  [ "$(docker inspect --format '{{.Image}}' "$(compose ps -q updater)")" = \
    "$(docker image inspect --format '{{.Id}}' "$u101")" ] &&
  grep -q '"available":true' <<< "$answers"; then
  pass "updater: after the plan was done it updated itself to the 1.0.1 updater, which answers"
else
  fail "updater: its own update to the 1.0.1 updater ended ${outcome:-unknown}"
  compose logs --tail 30 updater
fi
seen=$(update_through_gateway 1.0.2)
fenced=$(cat "$work/fenced")
if [ "$fenced" = yes ] && grep -q '"state":"rolled_back"' <<< "$seen" &&
  grep -q '"draining":false' <<< "$seen" && running gateway 1.0.1 && names "$g101" &&
  web_runs 1.0.1 && names "$w101" &&
  logged "state from before plan upd_[0-9a-f]* is restored" compose logs updater; then
  pass "update through the Gateway: 1.0.2 did not start; 1.0.1 and its state are back, fence lifted"
else
  fail "update through the Gateway: the failed 1.0.2 was not rolled back (fence seen: $fenced)"
  echo "$seen"
  compose logs --tail 30 updater gateway
fi
linked "after the failed update to 1.0.2 through the Gateway"

# -- An update between two builds (step 6's done-when on Compose) ----------------
# Only with a second build. The install returns to the first build, gets a
# fake model on the host and a home for the chat node (a chat node's agents work
# in directory workspaces only outside its state directory), and
# crates/pirc-conformance/tests/compose_update.rs updates it through the Gateway
# three times: a reply in progress, a pot wake queued and a schedule due while
# it drains, each done once afterwards.
if [ -n "$gateway_next" ]; then
  llm_port=18089
  version_of() { docker run --rm --entrypoint /usr/local/bin/pirc-gateway "$1" --version; }
  first_build=$(version_of "$gateway")
  second_build=$(version_of "$gateway_next")
  if [ -n "$first_build" ] && [ "$first_build" != "$second_build" ]; then
    pass "two builds: 1.0.0 is $first_build, 1.0.1 is $second_build"
  else
    fail "two builds: both are '$first_build'"
  fi
  if run_updater rollback --settle 10 && running gateway 1.0.0 && running chat 1.0.0 &&
    names "$g100" && web_runs 1.0.0 && names "$w100"; then
    pass "two builds: back on the first build"
  else
    fail "two builds: the rollback to 1.0.0 did not complete"
  fi

  # Release 1.0.1 is now the second build (the checks above ran on the first
  # build under both labels: a return to the first build needs no schema
  # change). A run by hand cannot return to a build whose schema is older than
  # the database's, so the scenarios end where an update, or its rollback,
  # leaves the install, and the update that succeeds comes last.
  gB=$(release_image "$gateway_next" 1.0.1 gateway "" next)
  nB=$(release_image "$node_next" 1.0.1 node "" next)
  # The second build has no Web bundle of its own: its web image is the first's.
  python3 -I "$here/updater-test-github.py" "$work/github" "$gB" "$nB" "$w101" \
    "$g102" "$n102" "$w102" "$u101"

  # The fake model, as the Gateway's models file; the host answers on the
  # network's gateway address.
  printf '%s\n' "{\"providers\":{\"fake\":{\"api\":\"openai-completions\",\"baseUrl\":\"http://10.247.0.1:$llm_port/v1\",\"apiKey\":\"test-key\",\"models\":[{\"id\":\"fake-model\",\"reasoning\":true,\"contextWindow\":100000,\"maxTokens\":1000}]}},\"defaultModel\":{\"provider\":\"fake\",\"id\":\"fake-model\",\"thinking\":\"low\"}}" \
    > "$work/models.json"
  chmod 0644 "$work/models.json"
  echo 'PIRC_MODELS_FILE=/etc/pirc/models.json' >> "$work/gateway.env"
  sed -i.orig 's|^\([[:space:]]*\)# - ./models.json:|\1- ./models.json:|' "$work/compose.yaml"
  grep -q '^ *- ./models.json:/etc/pirc/models.json:ro' "$work/compose.yaml" ||
    fail "two builds: compose.yaml has no models.json line to enable"
  cat >> "$work/compose.override.yaml" << 'YAML'
  chat:
    environment:
      HOME: /home/work
      PIRC_MODES: pot,directory
    volumes:
      - chathome:/home/work
volumes:
  chathome:
YAML
  compose up -d --no-deps gateway chat 2>&1 | tail -n 2
  docker run --rm -u 0:0 -v "${project}_chathome:/h" --entrypoint chown "$node" 10001:10001 /h
  compose restart chat 2>&1 | tail -n 1
  linked "with the fake model and a home for the chat node"
  # Settings that keep the node's side requests (titles, the auto-mode
  # classifier) from taking the fake model's scripted replies.
  compose exec -T chat sh -c 'set -e
    for d in update update-after migration migration-poison killed; do mkdir -p /home/work/work-$d; done
    mkdir -p /home/work/.config/.pirc
    printf "%s\n" "$1" > /home/work/.config/.pirc/config.json' sh \
    '{"features":{"sessionTitle":{"enabled":false},"autoMode":{"useModel":false}}}'

  kill_script=""
  if [ "${PIRC_COMPOSE_TEST_DAEMON_RESTART:-}" = 1 ]; then kill_script=$here/compose-test-kill.sh; fi
  stack_test() { # test name: runs it against this install, its output in a log
    (cd "$here/../.." &&
      PIRC_STACK_URL="http://127.0.0.1:$port" PIRC_STACK_SECRET_FILE="$work/secrets/proxy_secret" \
        PIRC_STACK_LLM_ADDR="0.0.0.0:$llm_port" PIRC_STACK_CONSENT="$here/compose-test-consent.sh" \
        PIRC_STACK_KILL="$kill_script" PIRC_STACK_TARGET=1.0.1 \
        PIRC_STACK_VERSIONS="$first_build,$second_build" PIRC_STACK_PROJECT="$project" \
        PIRC_STACK_NODE_IMAGE="$node" PIRC_STACK_HELPERS="${helpers[*]}" \
        PIRC_STACK_IMAGES_FILE="$work/pirc-images.env" PIRC_STACK_TARGET_IMAGES="$gB $nB $w101" \
        cargo test --locked -p pirc-conformance --test compose_update -- --ignored --exact "$1" --nocapture) \
      > "$work/$1.log" 2>&1
  }
  show_log() { # test name
    tail -n 60 "$work/$1.log"
    compose ps -a --format '{{.Service}} {{.State}} {{.Image}}'
    # shellcheck disable=SC2046
    docker inspect --format '{{.Name}}: {{.State.Status}}, exit code {{.State.ExitCode}}, finished {{.State.FinishedAt}}, restarts {{.RestartCount}}' \
      $(compose ps -aq) 2> /dev/null || true
    compose logs --tail 40 gateway updater
    # From the file: the container the scenario ran in may have been replaced.
    compose exec -T chat tail -n 80 "$chat_log" || true
  }
  mixed_node() { # image, what it is: a node of that build joins the Gateway of the other
    local name=pirc-test-mixed-$$ rejected=no
    docker run -d --name "$name" --network "container:$(compose ps -q net)" \
      -v "$work/secrets/node_token:/run/secrets/node_token:ro" \
      -e PIRC_NODE_ID=chat -e PIRC_NODE_TOKEN_FILE=/run/secrets/node_token \
      -e PIRC_DAEMON_URL=ws://127.0.0.1:8787 -e PIRC_ALLOWED_USERS=test-user \
      -e PIRC_BROWSER=false "$1" chat > /dev/null
    for _ in $(seq 1 40); do
      if logged 'the link is update-only' docker logs "$name"; then
        rejected=yes
        break
      fi
      sleep 1
    done
    if [ "$rejected" = yes ]; then
      pass "mixed builds: $2 gets an update-only link (node protocol)"
    else
      fail "mixed builds: $2 did not get an update-only link"
      docker logs --tail 20 "$name" 2>&1
    fi
    docker rm -f "$name" > /dev/null
    linked "after $2 got an update-only link"
  }

  # Every Gateway container's log, kept while a scenario runs, also of one the
  # updater removes again (a failed one) or Docker restarts. A follower per
  # container, `docker logs -f` into gwlog-<id>, starts when Docker reports the
  # container (`docker events`, started again when the daemon restarts) or when
  # a sweep finds it; the lock directory lets one of them follow it. A
  # follower that Docker's restart ended is started again by the sweep and
  # reads the whole log again: the larger copy is kept. Everything runs in
  # one process group, which stop_gateway_logs kills.
  gateway_filters=(--filter "label=com.docker.compose.project=$project"
    --filter label=com.docker.compose.service=gateway)
  keep_gateway_log() { # a capture of a container's log, the file that keeps it
    sed '/^Error response from daemon: /d' "$1" > "$1.kept"
    if [ "$(wc -c < "$1.kept")" -ge "$(wc -c 2> /dev/null < "$2" || echo 0)" ]; then
      mv "$1.kept" "$2"
    else
      rm -f "$1.kept"
    fi
  }
  follow_gateway() { # container id
    local id=$1 out=$work/gwlog-$1 state
    [ -e "$out" ] || : > "$out"
    while :; do
      docker logs -f "$id" > "$out.run" 2>&1 || true
      keep_gateway_log "$out.run" "$out"
      state=$(docker inspect --format '{{.State.Status}}' "$id" 2> /dev/null) || break
      # A container that is only created has no log yet and may be gone
      # within a blink: look again at once.
      if [ "$state" = created ]; then sleep 0.02; else sleep 0.5; fi
    done
    rmdir "$work/gwlock-$id"
  }
  snapshot_gateway() { # container id: at its death, in case the follower is late
    local out=$work/gwlog-$1
    [ -e "$out.snap" ] || : > "$out.snap"
    docker logs "$1" > "$out.snap.new" 2>&1 || true
    keep_gateway_log "$out.snap.new" "$out.snap"
  }
  follow_new_gateways() { # container ids on stdin
    local id _rest
    while read -r id _rest; do
      if [ -n "$id" ] && mkdir "$work/gwlock-$id" 2> /dev/null; then
        follow_gateway "$id" &
      fi
    done
  }
  start_gateway_logs() {
    rm -rf "$work"/gwlog-* "$work"/gwlock-* "$work/gwevents.log"
    set -m
    (
      set +e +m
      (
        while :; do
          docker ps -aq --no-trunc "${gateway_filters[@]}" 2> /dev/null | follow_new_gateways
          sleep 1
        done
      ) &
      while :; do
        since=$(date +%s)
        docker ps -aq --no-trunc "${gateway_filters[@]}" 2> /dev/null | follow_new_gateways
        docker events --since "$since" --filter type=container "${gateway_filters[@]}" \
          --filter event=create --filter event=start --filter event=die --filter event=destroy \
          --format '{{.ID}} {{.Action}} {{.Actor.Attributes.name}} {{.Actor.Attributes.exitCode}}' \
          2> /dev/null | while read -r id action name code; do
          echo "$(date +%T.%N) $action $id $name $code" >> "$work/gwevents.log"
          case "$action" in
            create | start) echo "$id" | follow_new_gateways ;;
            die) snapshot_gateway "$id" & ;;
          esac
        done
        sleep 1
      done
    ) &
    watcher=$!
    set +m
  }
  stop_gateway_logs() {
    kill -- "-$watcher" 2> /dev/null || true
    { wait "$watcher"; } 2> /dev/null || true
    local run
    for run in "$work"/gwlog-*.run; do
      if [ -e "$run" ]; then keep_gateway_log "$run" "${run%.run}"; fi
    done
    rm -f "$work"/gwlog-*.run "$work"/gwlog-*.new "$work"/gwlog-*.kept
    rm -rf "$work"/gwlock-*
  }
  # grep over the Gateway containers' logs, as if they were one file
  gateway_logs_match() { grep -Eqs "$1" "$work"/gwlog-*; }
  show_gateway_logs() {
    local f
    for f in "$work"/gwlog-*; do
      [ -e "$f" ] || continue
      echo "== ${f##*/} ($(wc -l < "$f") lines)"
      tail -n 25 "$f"
    done
    echo "== events"
    cat "$work/gwevents.log" 2> /dev/null || true
    docker ps -a --filter "label=com.docker.compose.project=$project" \
      --format '{{.ID}} {{.Label "com.docker.compose.service"}} {{.Status}} {{.Image}}'
  }

  # 1. A migration that fails: the second build's step fails on a database that
  # holds the marker workspace. The updater puts back the first build and the
  # state from before; the work is done once there. The failed Gateway's log
  # is kept as it dies.
  start_gateway_logs
  if stack_test compose_update_with_a_failing_migration; then
    pass "failing migration: the plan rolled back, the first build and its state are back, and the work ran once"
  else
    fail "failing migration: the scenario failed"
    show_log compose_update_with_a_failing_migration
  fi
  stop_gateway_logs
  if running gateway 1.0.0 && running chat 1.0.0 && names "$g100" && web_runs 1.0.0 && names "$w100" &&
    gateway_logs_match 'the schema step from [0-9]+ failed' &&
    logged "state from before plan upd_[0-9a-f]* is restored" compose logs updater; then
    pass "failing migration: the new Gateway stopped on its migration; the updater restored the state from before"
  else
    fail "failing migration: no trace of the failed step in the dead Gateway's log, or the state was not restored"
    show_gateway_logs
    compose logs --tail 30 updater
  fi
  linked "after the failing migration"
  mixed_node "$node_next" "a node of the second build, with the first build's Gateway"

  # 2. The host dies after the drain, the backup, the swap and the new
  # Gateway's migration, while it settles; the updater that comes back with
  # Docker rolls the same plan back.
  if [ -n "$kill_script" ]; then
    if stack_test compose_update_with_the_host_killed_after_the_swap; then
      pass "killed host: the same plan was rolled back after Docker came back, and the work ran once"
    else
      fail "killed host: the scenario failed"
      show_log compose_update_with_the_host_killed_after_the_swap
    fi
    if running gateway 1.0.0 && running chat 1.0.0 && names "$g100" && web_runs 1.0.0 && names "$w100" &&
      logged "plan upd_[0-9a-f]* was interrupted while restarting; the install runs 1.0.0 again" compose logs updater; then
      pass "killed host: the updater found the plan left while restarting and put 1.0.0 back"
    else
      fail "killed host: the updater did not report the plan it rolled back"
      compose logs --tail 30 updater
    fi
    linked "after the killed host's update was rolled back"
  else
    echo "skipped: the killed host (needs PIRC_COMPOSE_TEST_DAEMON_RESTART=1 and sudo)"
  fi
  # 3. The update goes through: the new Gateway and chat node run, the work is
  # done once, nothing ran before the commit, and a write after the commit
  # survives a kill of the whole host.
  web_before=$(compose ps -q web)
  start_gateway_logs
  if stack_test compose_update_between_two_builds; then
    pass "update between two builds: the reply, the wake and the schedule each ran once; no work before the commit; a write after the commit survived the killed host"
  else
    fail "update between two builds: the scenario failed"
    show_log compose_update_between_two_builds
  fi
  stop_gateway_logs
  if ! running gateway 1.0.1; then show_gateway_logs; fi
  if running gateway 1.0.1 && running chat 1.0.1 && names "$gB" && web_runs 1.0.1 && names "$w101" &&
    [ "$(compose ps -q web)" != "$web_before" ]; then
    pass "update between two builds: the install runs the second build, its web service recreated"
  else
    fail "update between two builds: the install does not run 1.0.1"
  fi
  # The old chat node and the new Gateway met while the update swapped them:
  # the Gateway's log (JSON, so the node's name is in escaped quotes) says it
  # gave the node an update-only link (P69). The killed host replaced the new
  # Gateway's container, hence the logs of all its containers.
  if gateway_logs_match 'node \\?"chat\\?" speaks node protocol [0-9]+ and this gateway [0-9]+: its link is update-only'; then
    pass "update between two builds: the new Gateway gave the old chat node an update-only link until it was swapped"
  else
    fail "update between two builds: the new Gateway never gave the old chat node an update-only link"
    show_gateway_logs
  fi
  mixed_node "$node" "a node of the first build, with the second build's Gateway"

fi
if [ "$failures" = 0 ]; then
  echo "all checks passed"
else
  echo "$failures check(s) failed"
  exit 1
fi
