#!/usr/bin/env bash
# The native update on Linux with real systemd.
#
#   scripts/native-update/linux.sh <build directory>     (build.sh's output)
#
# PIRC_NATIVE_MODE=system (the default) is system mode with the pirc group
# (docs/deploy/upgrades.md, the mode recommended for an always-on server). Meant
# for a disposable host (a CI runner): it creates the accounts `pirc` and
# `pirc-updater`, /opt/pirc, /var/lib/pirc*, /etc/pirc and system units, using sudo.
# PIRC_NATIVE_MODE=user is same-user mode: user units of the current user in its
# `systemd --user` manager, and nothing outside its home directory.
#
# Installs the first archive as `pirc-updater install` does, registers the
# Gateway and the chat node, starts them with the updater, then runs
# crates/pirc-conformance/tests/native_update.rs against them, as a member of
# the `pirc` group. `linux.sh ctl <action>` is what that test asks of the host.
set -euo pipefail

script=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
repo=$(cd "$(dirname "$0")/../.." && pwd)

mode=${PIRC_NATIVE_MODE:-system}
gateway_port=8787
llm_port=18900
github_port=18080
node_token=conformance-node-token-0123456789abcdef

case $mode in
  system)
    root=/opt/pirc
    base=/var/lib/pirc
    updater_state=/var/lib/pirc-updater
    etc=/etc/pirc
    testdir=/opt/pirc-test
    socket=/run/pirc-updater/control.sock
    units=/etc/systemd/system
    sc() { sudo systemctl "$@"; }
    as_root() { sudo "$@"; }
    ;;
  user)
    base=$HOME/pirc-native
    root=$base/pirc
    updater_state=${XDG_STATE_HOME:-$HOME/.local/state}/pirc-updater
    etc=$base/etc
    testdir=$base/test
    socket=/run/user/$(id -u)/pirc-updater/control.sock
    units=$HOME/.config/systemd/user
    sc() { systemctl --user "$@"; }
    as_root() { "$@"; }
    export XDG_RUNTIME_DIR=/run/user/$(id -u)
    export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
    ;;
  *)
    echo "PIRC_NATIVE_MODE is system or user" >&2
    exit 1
    ;;
esac
marker=$base/broken-gateway-ran

unit_of() {
  case $1 in
    gateway) echo pirc-gateway.service ;;
    chat) echo pirc-chat.service ;;
    updater) echo pirc-updater.service ;;
    *) echo "unknown service $1" >&2 && return 1 ;;
  esac
}

# -- What the test asks of the host -------------------------------------------
if [ "${1:-}" = ctl ]; then
  shift
  case ${1:?action} in
    exe) # the executable a service runs now: the real path, under releases/
      pid=$(sc show --property=MainPID --value "$(unit_of "$2")")
      # The node marks its process not dumpable (process_hardening.rs), so even
      # its own user cannot read this link: root does, in both modes.
      if [ "$pid" != 0 ]; then sudo readlink "/proc/$pid/exe"; fi
      ;;
    kill-updater) sc kill --signal=KILL pirc-updater.service ;;
    fault-previous)
      # The updater writes `native-previous` after its commit; a directory
      # there makes that write fail, which leaves the plan committed.
      case $2 in
        on) as_root rm -f "$updater_state/native-previous" && as_root mkdir "$updater_state/native-previous" ;;
        off) as_root rmdir "$updater_state/native-previous" ;;
      esac
      ;;
    broken-gateway-ran) if [ -e "$marker" ]; then echo yes; else echo no; fi ;;
    update-updater)
      if [ "$mode" = system ]; then
        # The updater moves its link itself; the administrator only restarts it.
        for _ in $(seq 1 120); do
          [ "$(as_root readlink "$root/updater")" = "releases/$2" ] && break
          sleep 1
        done
        if [ "$(as_root readlink "$root/updater")" != "releases/$2" ]; then
          echo "the updater did not move its link to $2" >&2 && exit 1
        fi
        sc restart pirc-updater.service
      else
        # Same-user mode: the updater starts the job by itself; wait for its outcome.
        for _ in $(seq 1 120); do
          tried=$(cat "$updater_state/updater-attempt" 2> /dev/null || true)
          case $tried in "$2"$'\n'done*) exit 0 ;; "$2"$'\n'"rolled back"*) echo "$tried" >&2 && exit 1 ;; esac
          sleep 1
        done
        echo "the updater did not update itself to $2: ${tried:-no attempt}" >&2
        exit 1
      fi
      ;;
    logs)
      if [ "$mode" = system ]; then
        sudo journalctl --no-pager --lines 300 -u pirc-updater -u pirc-updater-state -u pirc-gateway -u pirc-chat || true
      else
        journalctl --user --no-pager --lines 300 -u pirc-updater -u pirc-gateway -u pirc-chat || true
      fi
      ;;
    *) echo "unknown action $1" >&2 && exit 1 ;;
  esac
  exit 0
fi

build=$(cd "${1:?build directory (build.sh output)}" && pwd)
platform=$(cat "$build/platform")
from=${PIRC_NATIVE_FROM:-1.0.0}
to=${PIRC_NATIVE_TO:-1.0.1}
broken=${to%.*}.$((${to##*.} + 1))
again=${to%.*}.$((${to##*.} + 2))
work=$(mktemp -d)
http_pid=""
cleanup() {
  [ -z "$http_pid" ] || kill "$http_pid" 2> /dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

step() { printf '\n== %s\n' "$*"; }

step "the test, built first"
cd "$repo"
binary=$(cargo test --locked -p pirc-conformance --test native_update --no-run \
  --message-format=json |
  jq -r 'select(.executable != null and .target.name == "native_update") | .executable' | tail -n 1)
test -x "$binary"

if [ "$mode" = system ]; then
  step "polkit, accounts and directories"
  if ! command -v pkaction > /dev/null || ! dpkg -s polkitd > /dev/null 2>&1; then
    sudo apt-get update -qq
    sudo apt-get install -y -qq --no-install-recommends polkitd
  fi
  sudo systemctl is-active --quiet polkit.service || sudo systemctl start polkit.service
  sudo useradd --system --user-group --home-dir "$base" --shell /usr/sbin/nologin pirc
  sudo useradd --system --user-group --home-dir "$updater_state" --shell /usr/sbin/nologin pirc-updater
  # The services' state (created by the administrator, as the guide says, and
  # private to pirc: the updater never reads it), the node's home and workspace.
  sudo install -d -m 0750 -o pirc -g pirc "$base"
  for dir in gateway chat gateway-config chat-config home home/work tmp; do
    sudo install -d -m 0700 -o pirc -g pirc "$base/$dir"
  done
  sudo install -d -m 0755 "$etc" "$testdir" "$root"
  sudo install -d -m 0755 -o pirc-updater -g pirc-updater "$root"
else
  step "the user's systemd and directories"
  # A user manager that outlives this shell: what an always-on host has.
  sudo loginctl enable-linger "$USER"
  for _ in $(seq 1 30); do [ -S "$XDG_RUNTIME_DIR/bus" ] && break; sleep 1; done
  systemctl --user is-system-running --wait || true
  install -d -m 0700 "$base"
  for dir in gateway chat gateway-config chat-config home home/work tmp; do
    install -d -m 0700 "$base/$dir"
  done
  install -d -m 0755 "$etc" "$testdir" "$root" "$units"
fi

step "configuration"
cat > "$work/models.json" << EOF
{ "providers": { "fake": { "api": "openai-completions",
    "baseUrl": "http://127.0.0.1:$llm_port/v1", "apiKey": "test-key",
    "models": [{ "id": "fake-model", "reasoning": true, "contextWindow": 100000, "maxTokens": 1000 }] } },
  "defaultModel": { "provider": "fake", "id": "fake-model", "thinking": "low" } }
EOF
printf '{ "features": { "sessionTitle": { "enabled": false }, "autoMode": { "useModel": false } } }\n' \
  > "$work/node-config.json"
printf '{ "test": "%s" }\n' "$node_token" > "$work/node_tokens.json"
cat > "$work/gateway.env" << EOF
PIRC_HOST=127.0.0.1
PIRC_PORT=$gateway_port
PIRC_STATE_DIR=$base/gateway
PIRC_CONFIG_DIR=$base/gateway-config
PIRC_TRUSTED_PROXIES=127.0.0.1,::1
PIRC_PROXY_SECRET_REQUIRED=false
PIRC_IDENTITY_HEADER=x-pirc-user
PIRC_ALLOWED_USERS=test@example.com
PIRC_ALLOWED_ORIGINS=https://test.example
PIRC_ALLOWED_HOSTS=test.example
PIRC_NODE_TOKENS_FILE=$etc/node_tokens.json
PIRC_MODELS_FILE=$etc/models.json
PIRC_TIMEZONE=UTC
PIRC_UPDATES_GITHUB_BASE=http://127.0.0.1:$github_port
PIRC_UPDATER_SOCKET=$socket
EOF
cat > "$work/chat.env" << EOF
PIRC_NODE_ID=test
PIRC_NODE_TOKEN=$node_token
PIRC_DAEMON_URL=ws://127.0.0.1:$gateway_port
PIRC_ALLOWED_USERS=test@example.com
PIRC_STATE_DIR=$base/chat
PIRC_CONFIG_DIR=$base/chat-config
PIRC_SANDBOX_SRT=$testdir/fake-srt.sh
PIRC_BROWSER=false
PIRC_MODES=pot,directory
TMPDIR=$base/tmp
EOF
# The sandbox runtime replaced by one that runs the agent unconfined.
cat > "$work/fake-srt.sh" << 'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
  case "$1" in
    --) shift; break ;;
    --settings|--control-fd) shift 2 ;;
    *) shift ;;
  esac
done
exec "$@"
EOF
as_root install -m 0644 "$work/models.json" "$etc/models.json"
as_root install -m 0644 "$work/gateway.env" "$etc/gateway.env"
as_root install -m 0644 "$work/chat.env" "$etc/chat.env"
as_root install -m 0755 "$work/fake-srt.sh" "$testdir/fake-srt.sh"
if [ "$mode" = system ]; then
  sudo install -m 0640 -g pirc "$work/node_tokens.json" "$etc/node_tokens.json"
  sudo install -m 0644 "$work/node-config.json" "$base/chat-config/config.json"
  sudo chown pirc:pirc "$base/chat-config/config.json"
else
  install -m 0600 "$work/node_tokens.json" "$etc/node_tokens.json"
  install -m 0644 "$work/node-config.json" "$base/chat-config/config.json"
fi

# The units, as the guide asks (system mode: User=pirc; the services keep their
# state to themselves whatever the umask), started from <root>/current/bin/.
if [ "$mode" = system ]; then
  account='User=pirc
Group=pirc
UMask=0077'
  wanted=multi-user.target
else
  account='UMask=0077'
  wanted=default.target
fi
as_root tee "$units/pirc-gateway.service" > /dev/null << EOF
[Unit]
Description=pirc gateway
After=network.target

[Service]
$account
WorkingDirectory=$base
EnvironmentFile=$etc/gateway.env
Environment=PIRC_TEST_MARKER=$marker
ExecStart=$root/current/bin/pirc-gateway
Restart=on-failure
RestartSec=3

[Install]
WantedBy=$wanted
EOF
as_root tee "$units/pirc-chat.service" > /dev/null << EOF
[Unit]
Description=pirc chat node
After=network.target pirc-gateway.service

[Service]
$account
WorkingDirectory=$base
Environment=HOME=$base/home
EnvironmentFile=$etc/chat.env
ExecStart=$root/current/bin/pirc-node chat
Restart=on-failure
RestartSec=3

[Install]
WantedBy=$wanted
EOF
sc daemon-reload

step "pirc-updater install ($mode mode)"
# The first archive is unpacked and linked by the install itself. The updater
# used here is the archive's own, run as root as the guide says.
first="$build/stage/pirc-v$from-$platform/bin/pirc-updater"
as_root "$first" install --mode "$mode" --root "$root" --service gateway \
  --name pirc-gateway.service --state "$base/gateway" \
  --archive "$build/archives/pirc-v$from-$platform.tar.gz"
as_root "$first" install --mode "$mode" --root "$root" --service chat \
  --name pirc-chat.service --state "$base/chat"
# The GitHub stand-in: the updater reads it where it would read GitHub.
if [ "$mode" = system ]; then
  serve="native serve --system --socket $socket --settle 8"
else
  serve="native serve --socket $socket --settle 8"
fi
as_root mkdir -p "$units/pirc-updater.service.d"
as_root tee "$units/pirc-updater.service.d/test.conf" > /dev/null << EOF
[Service]
Environment=PIRC_UPDATES_GITHUB_BASE=http://127.0.0.1:$github_port
ExecStart=
ExecStart=$root/updater/bin/pirc-updater $serve
EOF
python3 -m http.server "$github_port" --bind 127.0.0.1 --directory "$build/github" \
  > "$work/github.log" 2>&1 &
http_pid=$!

step "start the install"
sc daemon-reload
sc enable --now pirc-updater.service
sc start pirc-gateway.service pirc-chat.service
sc --no-pager status pirc-updater.service pirc-gateway.service pirc-chat.service || true
if [ "$mode" = system ]; then
  sudo cat /etc/polkit-1/rules.d/50-pirc-updater.rules /etc/systemd/system/pirc-updater-state.service
fi

step "the update, by the real updater"
printf '#!/bin/sh\nPIRC_NATIVE_MODE=%s exec bash -x "%s" ctl "$@"\n' "$mode" "$script" > "$work/ctl"
chmod 755 "$work/ctl"
cat > "$work/config.json" << EOF
{ "gatewayPort": $gateway_port, "llmPort": $llm_port, "socket": "$socket",
  "ctl": "$work/ctl", "workspacePath": "$base/home/work",
  "from": "$from", "to": "$to", "broken": "$broken", "again": "$again" }
EOF
status=0
if [ "$mode" = system ]; then
  # This user, with the pirc group first, for the socket (mode 0660, group pirc).
  sudo setpriv --reuid "$(id -u)" --regid pirc --init-groups \
    env "PIRC_NATIVE_UPDATE_CONFIG=$work/config.json" \
    "$binary" --ignored --nocapture --test-threads=1 || status=$?
else
  PIRC_NATIVE_UPDATE_CONFIG="$work/config.json" \
    "$binary" --ignored --nocapture --test-threads=1 || status=$?
fi
if [ "$status" != 0 ]; then
  step "the test failed ($status): what the services logged"
  PIRC_NATIVE_MODE=$mode "$script" ctl logs || true
  step "the state directories as the services left them"
  as_root ls -lAR "$base/gateway" "$base/chat" 2>&1 | head -80 || true
  if [ "$mode" = system ]; then
    step "the snapshots the state job left (only pirc reads them)"
    sudo ls -ldA /var/lib/pirc-snapshots /var/lib/pirc-snapshots/* /run/pirc-updater /run/pirc-updater-state 2>&1 || true
    sudo cat /run/pirc-updater-state/result 2>&1 || true
  fi
  cat "$work/github.log" || true
fi
exit "$status"
