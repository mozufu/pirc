#!/bin/bash
# Checks a built macOS app: its signature is whole, it is ad-hoc signed, every
# program in it is for Apple silicon only and needs no newer macOS than the app
# declares, it carries the entitlements of Release.entitlements and no others,
# and it is the app, not the keychain probe. It only reads the bundle.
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

# The oldest macOS the app says it runs on: a program it carries that needs a
# newer one would fail there only after the installation.
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")

# The frameworks and any other program the app carries, too.
while IFS= read -r -d '' file; do
  [[ $(file -b "$file") == *Mach-O* ]] || continue
  other=$(lipo -archs "$file")
  [ "$other" = arm64 ] || fail "architectures of $file: $other"
  grep -qx 'Signature=adhoc' <<<"$(codesign -dvv "$file" 2>&1)" ||
    fail "not ad-hoc signed: $file"
  needs=$(vtool -show-build "$file" | awk '$1 == "minos" || $1 == "version" { print $2; exit }')
  [ -n "$needs" ] || fail "no macOS version in $file"
  [ "$(printf '%s\n%s\n' "$needs" "$minimum" | sort -V | tail -n 1)" = "$minimum" ] ||
    fail "$file needs macOS $needs, the app declares $minimum"
done < <(find "$app" -type f -print0)

if grep -q PIRC_PROBE "$app/Contents/Frameworks/App.framework/App"; then
  fail "this is the keychain probe, not the app"
fi

echo "ok: ad-hoc signed, $architectures, macOS $minimum or later, entitlements:"
echo "$signed"
