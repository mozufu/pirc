#!/bin/bash
# Runs inside the spike container (run.Containerfile), as uid 10001, with the
# build volume at /target. Prints one result line per check:
#   RESULT <check> <passed> <failed> <skipped> <verdict>
# A test that cannot find bubblewrap prints "skipped:" and passes, so skips
# are counted from the output, not taken from the test result.
set -u
TESTS="sandbox_native sandbox_registry sandbox_persistence agent_process_privacy
sandbox_linux_uid0 sandbox_linux_readonly sandbox_linux_agent sandbox_linux_panel_git
sandbox_network sandbox_linux_processes sandbox_linux_ssh_agent sandbox_launch_guard"

# "proc": what the container's processes may read or write in /proc and /sys
# (a one-byte read, and an open for writing that writes nothing). One line per path:
#   PROC <uid> <path> <readable> <writable>
if [ "${1:-}" = proc ]; then
  for path in /proc/kcore /proc/keys /proc/timer_list /proc/sched_debug /proc/acpi /proc/scsi \
    /sys/firmware /proc/sysrq-trigger /proc/sys/kernel/core_pattern /proc/sys/kernel/modprobe \
    /proc/sys/vm/drop_caches; do
    readable=no writable=no
    # The engine masks a path with /dev/null over a file or an empty tmpfs
    # over a directory: neither is the kernel's.
    if [ -c "$path" ] || { [ -d "$path" ] && [ "$(stat -f -c %T "$path")" = tmpfs ]; }; then
      echo "PROC $(id -u) $path masked -"
      continue
    fi
    if [ -d "$path" ]; then ls "$path" >/dev/null 2>&1 && readable=yes
    elif [ -e "$path" ]; then head -c 1 "$path" >/dev/null 2>&1 && readable=yes
    else readable=absent; fi
    # Opened for writing, nothing written: unlike access(2), the open is what
    # AppArmor checks.
    [ -e "$path" ] && { : >>"$path"; } 2>/dev/null && writable=yes
    echo "PROC $(id -u) $path $readable $writable"
  done
  exit 0
fi

export PIRC_PROCESS_SCOPE_REQUIRED=1 PIRC_TEST_SCRATCH=/tmp RUST_BACKTRACE=0
mkdir -p /tmp/spike-logs
echo "VERSION kernel=$(uname -r) arch=$(uname -m) uid=$(id -u)" \
  "bwrap=$(bwrap --version 2>&1 | cut -d' ' -f2)" \
  "chromium=$(/usr/lib/chromium/chromium --version 2>/dev/null | cut -d' ' -f2)"

binary() { # the test binary of a target, from the build's list
  grep "\"name\":\"$1\",\"src_path\"" /target/test-binaries.jsonl \
    | sed -n 's/.*"executable":"\([^"]*\)".*/\1/p' | head -n 1
}

summarize() { # name log exit
  local passed failed skipped verdict
  passed=$(sed -n 's/^test result: .* \([0-9]*\) passed; \([0-9]*\) failed.*/\1/p' "$2" | head -n 1)
  failed=$(sed -n 's/^test result: .* \([0-9]*\) passed; \([0-9]*\) failed.*/\2/p' "$2" | head -n 1)
  # Skips that are not about the sandbox: nested podman, no name-service
  # socket, not WSL. Any other skip counts.
  skipped=$(grep -i 'skipped' "$2" | grep -c -v -e 'podman is not on PATH' \
    -e 'no name-service socket' -e 'not WSL')
  verdict=pass
  if [ "$3" != 0 ] || [ "${failed:-1}" != 0 ] || [ "${passed:-0}" = 0 ]; then verdict=fail
  elif [ "$skipped" != 0 ]; then verdict=skip; fi
  echo "RESULT $1 ${passed:-0} ${failed:-?} $skipped $verdict"
}

for name in $TESTS; do
  exe=$(binary "$name")
  if [ -z "$exe" ]; then echo "RESULT $name 0 ? 0 missing"; continue; fi
  log=/tmp/spike-logs/$name.log
  timeout 900 "$exe" --nocapture --test-threads=1 >"$log" 2>&1
  summarize "$name" "$log" $?
done

# The node's own probe: start the chat node against no Gateway and read what
# it says about the sandbox.
state=$(mktemp -d /tmp/pirc-chat.XXXXXX)
log=/tmp/spike-logs/chat-node.log
env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$HOME" TMPDIR=/tmp \
  PIRC_NODE_ID=spike-chat PIRC_NODE_TOKEN=spike-token-that-is-long-enough-0123456789 \
  PIRC_DAEMON_URL=ws://127.0.0.1:9 PIRC_ALLOWED_USERS=spike \
  PIRC_STATE_DIR="$state/state" PIRC_CONFIG_DIR="$state/config" PIRC_BROWSER=false \
  timeout 45 /target/debug/pirc-node chat >"$log" 2>&1 &
node=$!
for _ in $(seq 1 45); do
  grep -q 'agent sandbox' "$log" && break
  sleep 1
done
# Still running after its verdict: a refused sandbox does not stop the node.
alive=stopped
sleep 2
kill -0 "$node" 2>/dev/null && alive=running
kill "$node" 2>/dev/null
wait 2>/dev/null
if grep -q 'agent sandbox ready' "$log"; then
  echo "RESULT chat_node_probe 1 0 0 ready node=$alive"
elif grep -q 'no agent can start' "$log"; then
  echo "RESULT chat_node_probe 0 0 0 refused node=$alive"
  grep -o 'no agent can start[^"]*' "$log" | head -n 1 | sed 's/^/REASON chat_node_probe /'
else
  echo "RESULT chat_node_probe 0 ? 0 no-verdict node=$alive"
fi

# Chromium's renderer sandbox, as M9 requires it (no root, no_new_privs).
probe=$(grep '"kind":\["lib"\][^}]*"name":"pirc_node"' /target/test-binaries.jsonl \
  | sed -n 's/.*"executable":"\([^"]*\)".*/\1/p' | head -n 1)
# Debian's /usr/bin/chromium is a wrapper that adds /etc/chromium.d flags.
if [ -n "$probe" ] && [ -x /usr/lib/chromium/chromium ]; then
  log=/tmp/spike-logs/browser.log
  PIRC_BROWSER_EXECUTABLE=/usr/lib/chromium/chromium timeout 300 setpriv --no-new-privs -- "$probe" \
    browser::engine::launch::linux_sandbox_probe::native_linux_renderer_sandbox \
    --ignored --exact --nocapture >"$log" 2>&1
  summarize browser_renderer_sandbox "$log" $?
else
  echo "RESULT browser_renderer_sandbox 0 ? 0 missing"
fi

if [ "${PIRC_SPIKE_LOGS:-}" = 1 ]; then
  for log in /tmp/spike-logs/*.log; do
    echo "===== $log"; grep -v '^test .* ok$' "$log"
  done
fi
