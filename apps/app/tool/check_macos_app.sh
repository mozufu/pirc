#!/bin/bash
# Checks a built macOS app: its signature is whole, it is ad-hoc signed for
# Apple silicon, it carries the entitlements of Release.entitlements and no
# others, and it is the app, not the keychain probe. It only reads the bundle.
#
#   tool/check_macos_app.sh build/macos/Build/Products/Release/pirc.app
set -euo pipefail

app=${1:?usage: check_macos_app.sh <pirc.app>}
declared=$(dirname "$0")/../macos/Runner/Release.entitlements

fail() {
  echo "FAILED: $*" >&2
  exit 1
}

codesign --verify --deep --strict "$app" || fail "the signature is broken"
# Read first: under pipefail, "grep -q" leaving early fails the writer.
details=$(codesign -dvv "$app" 2>&1)
grep -qx 'Signature=adhoc' <<<"$details" || fail "not ad-hoc signed"

json() { plutil -convert json -o - "$1" | jq -S .; }
signed=$(codesign -d --entitlements - --xml "$app" 2>/dev/null | json -)
[ "$signed" = "$(json "$declared")" ] ||
  fail "signed entitlements differ from Release.entitlements: $signed"

architectures=$(lipo -archs "$app/Contents/MacOS/pirc")
[ "$architectures" = arm64 ] || fail "architectures: $architectures"

if grep -q PIRC_PROBE "$app/Contents/Frameworks/App.framework/App"; then
  fail "this is the keychain probe, not the app"
fi

echo "ok: ad-hoc signed, $architectures, entitlements:"
echo "$signed"
