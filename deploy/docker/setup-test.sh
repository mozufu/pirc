#!/usr/bin/env bash
# Tests setup.sh without Docker, the network or sudo, on copies of this
# directory (compose-test.sh runs it for a real install). Needs python3.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
pass() { echo "ok   $1"; }
fail() {
  echo "FAIL $1"
  failures=$((failures + 1))
}
expect() { # label command...
  local label=$1
  shift
  if "$@" > /dev/null 2>&1; then pass "$label"; else fail "$label"; fi
}
fresh() { # name: a new copy of the install's files, and goes there
  mkdir "$work/$1"
  cd "$work/$1"
  cp "$here"/{compose.yaml,seccomp-chat.json,init-secrets.sh,setup.sh} \
    "$here"/{gateway.env.example,chat.env.example,pirc.nginx.conf.example,apparmor-pirc-bwrap} .
}
release() { # file image...: a pirc-release.json of 1.2.3
  python3 -I - "$@" << 'PY'
import json, sys
images = [{"name": f"ghcr.io/mozufu/pirc-{name}", "digest": "sha256:" + f"{n + 1:x}" * 64}
          for n, name in enumerate(sys.argv[2:])]
with open(sys.argv[1], "w") as out:
    json.dump({"format": 1, "version": "1.2.3", "tag": "v1.2.3", "images": images}, out, indent=2)
PY
}
release "$work/release.json" gateway node updater web
release "$work/no-web.json" gateway node updater
# The host may have AppArmor; the script must not reach sudo here.
mkdir "$work/bin"
printf '#!/bin/sh\necho "sudo was called" >&2\nexit 1\n' > "$work/bin/sudo"
chmod +x "$work/bin/sudo"
export PATH="$work/bin:$PATH"
setup() { ./setup.sh --version 1.2.3 --release-file "$work/release.json" "$@" < /dev/null; }
mode() { python3 -I -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777)[2:])' "$1"; }

fresh nginx
setup --address https://Pirc.Example.com:8443/ --users 'alice, bob@example.com' --timezone UTC \
  --proxy nginx --tls-cert /etc/ssl/a.pem --tls-key /etc/ssl/a.key > out
expect "the Gateway's settings" diff <(grep -v '^#' gateway.env | grep .) - << 'WANT'
PIRC_ALLOWED_USERS=alice,bob@example.com
PIRC_ALLOWED_ORIGINS=https://pirc.example.com:8443
PIRC_ALLOWED_HOSTS=pirc.example.com:8443
PIRC_TIMEZONE=UTC
PIRC_CLIENT_ADDRESS_HEADER=x-pirc-client-address
WANT
expect "the chat node's settings" diff <(grep -v '^#' chat.env | grep .) - << 'WANT'
PIRC_ALLOWED_USERS=alice,bob@example.com
PIRC_BROWSER_BLOCK_HOSTS=pirc.example.com
WANT
expect "the four images, each with its own digest" python3 -I - << 'PY'
want = {"GATEWAY": "1", "NODE": "2", "UPDATER": "3", "WEB": "4"}
lines = [l.strip() for l in open("pirc-images.env") if not l.startswith("#")]
assert sorted(lines) == sorted(
    f"PIRC_{k}_IMAGE=ghcr.io/mozufu/pirc-{k.lower()}@sha256:{d * 64}" for k, d in want.items())
PY
expect "docker compose finds the images through .env" [ "$(readlink .env)" = pirc-images.env ]
expect "nginx: the address, port and certificate" \
  grep -q "listen 8443 ssl" proxy/pirc.nginx.conf
expect "nginx: no example value is left" \
  sh -c '! grep -E "example\.ts\.net|EDIT|…" proxy/pirc.nginx.conf'
expect "nginx: the secret's file is private and holds the secret" \
  [ "$(mode proxy/pirc-proxy-secret.conf) $(cat proxy/pirc-proxy-secret.conf)" = \
  "600 proxy_set_header X-Pirc-Proxy-Secret \"$(cat secrets/proxy_secret)\";" ]
expect "the secret is not printed" sh -c '! grep -qF "$(cat secrets/proxy_secret)" out'

cp -R . "$work/before"
setup --address https://other.example.com --users eve --timezone UTC > again 2>&1
rm again
expect "a second run changes no file" diff -r . "$work/before"
rm chat.env
printf 'PIRC_ALLOWED_USERS=alice,bob@example.com\n' >> gateway.env
setup > /dev/null 2>&1
expect "a deleted file is made again from the settings that are there" diff chat.env "$work/before/chat.env"
sed -i.orig 's/^PIRC_ALLOWED_USERS=.*/PIRC_ALLOWED_USERS=carol/' chat.env
expect "users that differ between the two files are named" \
  sh -c './setup.sh < /dev/null 2>&1 | grep -q "differ"'

fresh other
echo 'MINE=1' > .env
setup --address https://pirc.example.com --users alice --timezone UTC > out 2>&1
expect "another proxy: no nginx files, and no client address header is believed" \
  sh -c '[ ! -e proxy ] && grep -q "^#PIRC_CLIENT_ADDRESS_HEADER=" gateway.env'
expect "a .env of your own is kept, and the output says what that means" \
  sh -c '[ "$(cat .env)" = MINE=1 ] && grep -q -- "--env-file pirc-images.env" out'

refused() { # label pattern option...: fails, says why and leaves no file
  local label=$1 pattern=$2 got
  shift 2
  rm -rf "$work/refused"
  fresh refused
  if got=$(setup "$@" 2>&1); then
    fail "refused: $label"
  elif [[ $got == *"$pattern"* ]] && [ ! -e gateway.env ] && [ ! -e pirc-images.env ] && [ ! -e secrets ]; then
    pass "refused: $label"
  else
    fail "refused: $label (said: $got)"
  fi
}
good=(--address https://pirc.example.com --users alice --timezone UTC)
refused "an address without https" "as the browser shows it" --address http://pirc.example.com --users a
refused "an address with a path" "as the browser shows it" --address https://pirc.example.com/app --users a
refused "an address that breaks out of a file" "as the browser shows it" \
  --address $'https://a.example\nX=1' --users a
refused "a user with other characters" "Give one name" --address https://pirc.example.com --users 'a;b'
refused "an unknown time zone" "time zone" --address https://pirc.example.com --users a --timezone Mars/Base
refused "no users" "--users is needed" --address https://pirc.example.com
refused "a release without the Web image" "lists no pirc-web image" "${good[@]}" --release-file "$work/no-web.json"
refused "the file of another release" "not the one of v1.2.4" "${good[@]}" --version 1.2.4
refused "a certificate without its key" "go together" "${good[@]}" --proxy nginx --tls-cert /a.pem
refused "an unknown option" "unknown option" --adress x

# The questions, on a terminal: a wrong answer is asked again, the time zone
# has a default, and nothing is started.
fresh asked
cat > "$work/ask.py" << 'PY'
import os, pty, select, sys, time
answers = [("open pirc at", "pirc.example.com"), ("open pirc at", "https://pirc.example.com"),
           ("user name", "alice"), ("time zone [", ""), ("proxy nginx?", "n")]
pid, terminal = pty.fork()
if pid == 0:
    os.execv("./setup.sh", ["./setup.sh", "--version", "1.2.3", "--release-file", sys.argv[1]])
seen, end = "", time.time() + 30
while time.time() < end:
    if not select.select([terminal], [], [], 1)[0]:
        continue
    try:
        data = os.read(terminal, 4096)
    except OSError:
        break
    if not data:
        break
    seen += data.decode(errors="replace")
    if answers and answers[0][0] in seen and seen.rstrip(" ").endswith(":"):
        os.write(terminal, (answers.pop(0)[1] + "\n").encode())
        seen = ""
    elif seen.rstrip(" ").endswith("[Y/n]:"):
        os.write(terminal, b"n\n")
        seen = ""
status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
sys.exit(status or bool(answers))
PY
expect "the questions on a terminal" python3 -I "$work/ask.py" "$work/release.json"
expect "their answers are in the settings" sh -c \
  'grep -q "^PIRC_ALLOWED_ORIGINS=https://pirc.example.com$" gateway.env && grep -q "^PIRC_ALLOWED_USERS=alice$" chat.env && grep -qE "^PIRC_TIMEZONE=[A-Z]" gateway.env'

# --check, with stand-ins for curl and docker.
cat > "$work/bin/curl" << 'SH'
#!/bin/sh
case "$*" in
  *8788*) exit "${WEB:-0}" ;;
  *) cat > "$ASKED"; echo "$HEALTH" ;;
esac
SH
cat > "$work/bin/docker" << 'SH'
#!/bin/sh
echo "$VERDICT"
SH
chmod +x "$work/bin/curl" "$work/bin/docker"
export ASKED="$work/asked.conf"
ready='{"msg":"agent sandbox ready: bubblewrap"}'
expect "--check passes on an install that runs" \
  env HEALTH='{"ok":true,"version":2,"nodes":1}' VERDICT="$ready" ./setup.sh --check
expect "--check asks as the proxy, the secret not among the arguments" \
  grep -qF "x-pirc-proxy-secret: $(cat secrets/proxy_secret)" "$ASKED"
expect "--check fails without a linked node" \
  sh -c "! HEALTH='{\"ok\":true,\"nodes\":0}' VERDICT='$ready' ./setup.sh --check"
expect "--check fails without a sandbox" sh -c \
  '! HEALTH="{\"nodes\":1}" VERDICT="agent sandbox unavailable, no agent can start: x" ./setup.sh --check'
expect "--check fails without the Web app" \
  sh -c "! WEB=7 HEALTH='{\"nodes\":1}' VERDICT='$ready' ./setup.sh --check"

echo
[ "$failures" = 0 ] || { echo "$failures failed" && exit 1; }
echo "all passed"
