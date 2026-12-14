#!/usr/bin/env bash
# The native update on macOS with real launchd, in same-user mode (the only mode
# there: docs/deploy/upgrades.md). Everything lives in one temporary directory:
# the install root, the state, and a HOME holding the LaunchAgents, which are
# bootstrapped into the user's GUI domain (`launchctl bootstrap gui/<uid>`), as
# the guide tells.
#
#   scripts/native-update/macos.sh <build directory>     (build.sh's output)
#
# Installs the first archive as `pirc-updater install` does, registers the
# Gateway and the chat node, starts them with the updater, then runs
# crates/pirc-conformance/tests/native_update.rs against them.
# `macos.sh ctl <action>` is what that test asks of the host. Labels
# dev.pirc.updater, dev.pirc.gateway and dev.pirc.chat must be free.
set -euo pipefail

script=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
repo=$(cd "$(dirname "$0")/../.." && pwd)
uid=$(id -u)
gateway_port=${PIRC_NATIVE_GATEWAY_PORT:-8787}
llm_port=${PIRC_NATIVE_LLM_PORT:-18900}
github_port=${PIRC_NATIVE_GITHUB_PORT:-18080}
node_token=conformance-node-token-0123456789abcdef
labels=(dev.pirc.updater dev.pirc.gateway dev.pirc.chat)

# -- What the test asks of the host -------------------------------------------
if [ "${1:-}" = ctl ]; then
  shift
  work=${PIRC_NATIVE_WORK:?}
  updater_state="$work/h/Library/Application Support/pirc-updater"
  label_of() {
    case $1 in
      gateway) echo dev.pirc.gateway ;;
      chat) echo dev.pirc.chat ;;
      updater) echo dev.pirc.updater ;;
      *) echo "unknown service $1" >&2 && return 1 ;;
    esac
  }
  case ${1:?action} in
    exe) # the executable a service runs now: the real path, under releases/
      pid=$(launchctl print "gui/$uid/$(label_of "$2")" | sed -n 's/^[[:space:]]*pid = \([0-9]*\)$/\1/p' | head -n 1)
      if [ -n "$pid" ]; then
        lsof -p "$pid" -a -d txt -Fn | sed -n 's/^n//p' | head -n 1
      fi
      ;;
    kill-updater)
      # launchd would start it again after a throttle (KeepAlive), but not an
      # agent it left pending (see the first start below): start it ourselves
      # once it is dead, as the supervisor does.
      launchctl kill SIGKILL "gui/$uid/dev.pirc.updater"
      for _ in $(seq 1 50); do
        [ -z "$("$script" ctl exe updater)" ] && break
        sleep 0.1
      done
      launchctl kickstart "gui/$uid/dev.pirc.updater"
      ;;
    fault-previous)
      case $2 in
        on) rm -f "$updater_state/native-previous" && mkdir "$updater_state/native-previous" ;;
        off) rmdir "$updater_state/native-previous" ;;
      esac
      ;;
    broken-gateway-ran) if [ -e "$work/broken-gateway-ran" ]; then echo yes; else echo no; fi ;;
    update-updater) # same-user mode: the updater starts the job by itself
      for _ in $(seq 1 120); do
        tried=$(cat "$updater_state/updater-attempt" 2> /dev/null || true)
        case $tried in "$2"$'\n'done*) exit 0 ;; "$2"$'\n'"rolled back"*) echo "$tried" >&2 && exit 1 ;; esac
        sleep 1
      done
      echo "the updater did not update itself to $2: ${tried:-no attempt}" >&2
      exit 1
      ;;
    logs)
      for log in "$work"/logs/*.log "$work/h/Library/Logs/pirc-updater.log"; do
        echo "---- $log"
        tail -n 200 "$log" 2> /dev/null || true
      done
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
# Short: a Unix socket path holds about 100 bytes.
work=$(mktemp -d /tmp/pnu.XXXXXX)
export PIRC_NATIVE_WORK=$work
root=$work/pirc
http_pid=""
cleanup() {
  for label in "${labels[@]}"; do launchctl bootout "gui/$uid/$label" 2> /dev/null || true; done
  [ -z "$http_pid" ] || kill "$http_pid" 2> /dev/null || true
  if [ -z "${PIRC_NATIVE_KEEP:-}" ]; then rm -rf "$work"; fi
}
step() { printf '\n== %s\n' "$*"; }

step "the test, built first"
cd "$repo"
binary=$(cargo test --locked -p pirc-conformance --test native_update --no-run \
  --message-format=json |
  jq -r 'select(.executable != null and .target.name == "native_update") | .executable' | tail -n 1)
test -x "$binary"

step "the GUI domain"
for label in "${labels[@]}"; do
  if launchctl print "gui/$uid/$label" > /dev/null 2>&1; then
    echo "$label is already loaded in gui/$uid" >&2
    exit 1
  fi
done
launchctl print "gui/$uid" | sed -n 1,3p
trap cleanup EXIT

step "configuration"
home=$work/h
mkdir -p "$home/Library/LaunchAgents" "$home/Library/Logs" "$work/logs" "$work/state/gateway" \
  "$work/state/chat" "$work/gateway-config" "$work/chat-config" "$work/node-home/work" \
  "$work/node-home/tmp" "$root"
cat > "$work/models.json" << EOF
{ "providers": { "fake": { "api": "openai-completions",
    "baseUrl": "http://127.0.0.1:$llm_port/v1", "apiKey": "test-key",
    "models": [{ "id": "fake-model", "reasoning": true, "contextWindow": 100000, "maxTokens": 1000 }] } },
  "defaultModel": { "provider": "fake", "id": "fake-model", "thinking": "low" } }
EOF
printf '{ "test": "%s" }\n' "$node_token" > "$work/node_tokens.json"
printf '{ "features": { "sessionTitle": { "enabled": false }, "autoMode": { "useModel": false } } }\n' \
  > "$work/chat-config/config.json"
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
chmod 755 "$work/fake-srt.sh"
socket="$home/Library/Application Support/pirc-updater/control.sock"
# The LaunchAgents of the Gateway and the chat node; launchd has no env files.
python3 -I - "$home/Library/LaunchAgents" "$root" "$work" "$socket" "$gateway_port" "$github_port" \
  "$node_token" << 'EOF'
import plistlib, sys
agents, root, work, socket, port, github_port, token = sys.argv[1:]

def agent(label, program, env, log):
    with open("%s/%s.plist" % (agents, label), "wb") as file:
        plistlib.dump({
            "Label": label,
            "ProgramArguments": program,
            "EnvironmentVariables": env,
            "KeepAlive": True,
            "WorkingDirectory": work,
            "StandardOutPath": "%s/logs/%s.log" % (work, log),
            "StandardErrorPath": "%s/logs/%s.log" % (work, log),
        }, file)

agent("dev.pirc.gateway", [root + "/current/bin/pirc-gateway"], {
    "PIRC_HOST": "127.0.0.1", "PIRC_PORT": port,
    "PIRC_STATE_DIR": work + "/state/gateway", "PIRC_CONFIG_DIR": work + "/gateway-config",
    "PIRC_TRUSTED_PROXIES": "127.0.0.1,::1", "PIRC_PROXY_SECRET_REQUIRED": "false",
    "PIRC_IDENTITY_HEADER": "x-pirc-user", "PIRC_ALLOWED_USERS": "test@example.com",
    "PIRC_ALLOWED_ORIGINS": "https://test.example", "PIRC_ALLOWED_HOSTS": "test.example",
    "PIRC_NODE_TOKENS_FILE": work + "/node_tokens.json", "PIRC_MODELS_FILE": work + "/models.json",
    "PIRC_TIMEZONE": "UTC",
    "PIRC_UPDATES_GITHUB_BASE": "http://127.0.0.1:" + github_port,
    "PIRC_UPDATER_SOCKET": socket, "PIRC_TEST_MARKER": work + "/broken-gateway-ran",
}, "gateway")
agent("dev.pirc.chat", [root + "/current/bin/pirc-node", "chat"], {
    "HOME": work + "/node-home", "PIRC_NODE_ID": "test", "PIRC_NODE_TOKEN": token,
    "PIRC_DAEMON_URL": "ws://127.0.0.1:" + port, "PIRC_ALLOWED_USERS": "test@example.com",
    "PIRC_STATE_DIR": work + "/state/chat", "PIRC_CONFIG_DIR": work + "/chat-config",
    "PIRC_SANDBOX_SRT": work + "/fake-srt.sh", "PIRC_BROWSER": "false",
    "PIRC_MODES": "pot,directory", "TMPDIR": work + "/node-home/tmp",
}, "chat")
EOF

step "pirc-updater install (same-user mode)"
first="$build/stage/pirc-v$from-$platform/bin/pirc-updater"
# The service manager must know a service before it is registered, so the
# agents are loaded first; with no executable yet, launchd keeps trying to
# start them (and does, once the install has unpacked the first release).
for label in dev.pirc.gateway dev.pirc.chat; do
  launchctl bootstrap "gui/$uid" "$home/Library/LaunchAgents/$label.plist"
done
HOME=$home "$first" install --mode user --root "$root" --service gateway \
  --name dev.pirc.gateway --state "$work/state/gateway" \
  --archive "$build/archives/pirc-v$from-$platform.tar.gz"
HOME=$home "$first" install --mode user --root "$root" --service chat \
  --name dev.pirc.chat --state "$work/state/chat"
python3 -m http.server "$github_port" --bind 127.0.0.1 --directory "$build/github" \
  > "$work/logs/github.log" 2>&1 &
http_pid=$!
# The updater's agent: the GitHub stand-in and a short settle time.
python3 -I - "$home/Library/LaunchAgents/dev.pirc.updater.plist" "$home" "$github_port" << 'EOF'
import plistlib, sys
path, home, github_port = sys.argv[1:]
with open(path, "rb") as file:
    agent = plistlib.load(file)
agent["ProgramArguments"] += ["--settle", "8"]
agent["EnvironmentVariables"] = {
    "HOME": home, "PIRC_UPDATES_GITHUB_BASE": "http://127.0.0.1:" + github_port,
}
with open(path, "wb") as file:
    plistlib.dump(agent, file)
EOF
launchctl bootstrap "gui/$uid" "$home/Library/LaunchAgents/dev.pirc.updater.plist"
# launchd may leave an agent bootstrapped from a session it does not count as the
# user's own "pended" (RunAtLoad not run), and one loaded before its executable
# existed is not started again by itself; the first start is the owner's.
for label in dev.pirc.gateway dev.pirc.chat dev.pirc.updater; do
  launchctl kickstart "gui/$uid/$label"
done

step "the update, by the real updater"
printf '#!/bin/sh\nPIRC_NATIVE_WORK="%s" exec "%s" ctl "$@"\n' "$work" "$script" > "$work/ctl"
chmod 755 "$work/ctl"
cat > "$work/config.json" << EOF
{ "gatewayPort": $gateway_port, "llmPort": $llm_port, "socket": "$socket",
  "ctl": "$work/ctl", "workspacePath": "$work/node-home/work",
  "from": "$from", "to": "$to", "broken": "$broken", "again": "$again" }
EOF
status=0
PIRC_NATIVE_UPDATE_CONFIG="$work/config.json" "$binary" --ignored --nocapture --test-threads=1 \
  || status=$?
if [ "$status" != 0 ]; then
  step "the test failed ($status): what the services logged"
  "$script" ctl logs || true
fi
exit "$status"
