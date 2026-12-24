#!/bin/bash
# Shows that the Release build, ad-hoc signed and quarantined as the owner runs
# it, keeps a secret in the login keychain and reads it after a restart, and
# that its notification channel answers. It builds the app with
# macos_keychain_probe.dart as its entry point.
#
# It writes to the login keychain and leaves the probe build in build/macos, so
# it runs on a CI runner only.
set -euo pipefail

if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "This writes to the login keychain: it runs on a CI runner only." >&2
  exit 2
fi
cd "$(dirname "$0")/.."

service=flutter_secure_storage_service
account=keychainProbe
work=$(mktemp -d "$RUNNER_TEMP/keychain-proof.XXXXXX")
app="$work/pirc.app"

fail() {
  echo "FAILED: $*" >&2
  # A keychain or Gatekeeper dialog would show here.
  screencapture -x "$RUNNER_TEMP/keychain-proof.png" || true
  pkill -x pirc || true
  exit 1
}

# One start of the app, the way a user starts it: the steps, the value and the
# lines expected.
start() {
  local steps=$1 value=$2 expected=$3 waited=0
  : >"$work/out"
  open -n --stdout "$work/out" --env "PIRC_PROBE=$steps" \
    --env "PIRC_PROBE_VALUE=$value" "$app"
  # It ends by itself; a keychain prompt would hold it for ever.
  until [ "$(grep -c '^probe ' "$work/out")" -ge "$(wc -l <<<"$expected")" ]; do
    waited=$((waited + 1))
    [ "$waited" -le 60 ] || fail "no answer to $steps: $(cat "$work/out")"
    sleep 1
  done
  while pgrep -x pirc >/dev/null; do sleep 1; done
  echo "start ($steps):"
  grep '^probe ' "$work/out" | sed 's/^/  /'
  [ "$(grep '^probe ' "$work/out")" = "$expected" ] ||
    fail "$steps: expected $expected"
}

item() {
  security find-generic-password -s "$service" -a "$account" >/dev/null 2>&1
}

flutter build macos --release --no-pub -t tool/macos_keychain_probe.dart
ditto build/macos/Build/Products/Release/pirc.app "$app"
codesign --verify --deep --strict "$app"
codesign -dvv "$app" 2>&1 | grep -E '^(Signature|TeamIdentifier)'
codesign -d --entitlements - "$app" 2>/dev/null
# What a downloaded copy carries after "Open Anyway": quarantined, approved.
xattr -r -w com.apple.quarantine \
  "01c1;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$app"
xattr -p com.apple.quarantine "$app"

# The notification channel is in the packed app and says, with no prompt, that
# nothing was asked yet on a fresh runner.
start notifications "" "probe notifications: not asked"

first=$(uuidgen)
second=$(uuidgen)

start read,write,read "$first" "probe read: absent
probe write: ok
probe read: match"
start read "$first" "probe read: match"
# Token rotation: another start replaces it, the next one reads the new one.
start write "$second" "probe write: ok"
start read "$second" "probe read: match"

item || fail "no item in the login keychain"
echo "item: in the login keychain"
# 1 is "searched it all, found nothing"; 2 is a search that did not work.
searched=0
grep -rqF -e "$first" -e "$second" \
  "$HOME/Library/Containers/org.mozufu.pirc/Data" || searched=$?
[ "$searched" -ne 0 ] || fail "the value is in a file of the app"
[ "$searched" -eq 1 ] || fail "could not search the app's container"
echo "value: in no file of the app's container"

# Unpairing.
start delete,read "$second" "probe delete: ok
probe read: absent"
start read "$second" "probe read: absent"
! item || fail "the item is still in the login keychain"
echo "item: removed"
