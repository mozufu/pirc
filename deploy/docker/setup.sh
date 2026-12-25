#!/usr/bin/env bash
# Prepares a pirc install in this directory (docs/deploy/docker.md, "Install"):
#
#   ./setup.sh            asks for what is missing, then offers to start pirc
#   ./setup.sh --check    asks nothing and checks an install that runs
#   ./setup.sh --help     every option, for a run without questions
#
# It writes gateway.env, chat.env, pirc-images.env (the image digests of the
# release), a link .env to it (so that `docker compose` finds the images by
# itself), secrets/ (init-secrets.sh) and, for nginx, proxy/. A file that is
# there is kept, never changed: delete one to have it made again. It runs a
# command with sudo only for the AppArmor profile, shows it first and asks.
#
# Bash 3.2 and up; needs curl, and Docker to start and check.
set -euo pipefail
cd "$(dirname "$0")"

repository=mozufu/pirc
gateway_url=http://127.0.0.1:8787
link=.env
images=pirc-images.env

usage() {
  cat << 'USAGE'
Usage: ./setup.sh [options]

  --address <https://host[:port]>  the address you open pirc at
  --users <a,b>                    the names your login sends (Remote-User)
  --timezone <Area/City>           for schedules and the calendar
  --proxy <nginx|other>            nginx: also write its configuration
  --tls-cert <file>                certificate for the nginx configuration
  --tls-key <file>                 its private key
  --version <x.y.z>                the release (default: this checkout's)
  --install-apparmor               install the AppArmor profile without asking
  --start                          start pirc and check it without asking
  --check                          only check an install that runs
  --release-file <file>            a downloaded pirc-release.json of the release
  --help

Without a terminal nothing is asked: --address and --users are then needed.
USAGE
}

say() { printf '%s\n' "$*"; }
warn() { printf 'Note: %s\n' "$*" >&2; }
die() {
  printf 'setup.sh: %s\n' "$*" >&2
  exit 1
}

address='' users='' timezone='' proxy='' tls_cert='' tls_key='' version='' release_file=''
install_apparmor='' start='' only_check=''
while [ $# -gt 0 ]; do
  case $1 in
    --address | --users | --timezone | --proxy | --tls-cert | --tls-key | --version | --release-file)
      [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value"
      name=${1#--}
      printf -v "${name//-/_}" '%s' "$2"
      shift 2
      ;;
    --install-apparmor) install_apparmor=1 && shift ;;
    --start) start=1 && shift ;;
    --check) only_check=1 && shift ;;
    --help | -h) usage && exit 0 ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done
interactive=''
if [ -t 0 ]; then interactive=1; fi

# -- Reading and checking values ---------------------------------------------

setting() { # file name: the last value of the setting, or nothing
  [ -f "$1" ] || return 0
  sed -n "s/^$2=//p" "$1" | tail -n 1
}

ask() { # variable question default check
  local reply problem
  while :; do
    printf '%s%s: ' "$2" "${3:+ [$3]}"
    IFS= read -r reply || die "no answer"
    reply=${reply:-$3}
    if problem=$("$4" "$reply"); then
      printf -v "$1" '%s' "$reply"
      return
    fi
    say "  $problem"
  done
}

confirm() { # question: yes unless the answer is no
  local reply
  printf '%s [Y/n]: ' "$1"
  IFS= read -r reply || return 1
  case $reply in '' | [Yy] | [Yy][Ee][Ss]) return 0 ;; *) return 1 ;; esac
}

# Each prints what is wrong and fails, or prints nothing.
check_address() {
  local pattern='^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?/?$'
  [[ $1 =~ $pattern ]] ||
    { say "Give the address as the browser shows it, such as https://pirc.example.com" && return 1; }
}
check_users() {
  local pattern='^[A-Za-z0-9._@+-]+( *, *[A-Za-z0-9._@+-]+)*$'
  [[ $1 =~ $pattern ]] ||
    { say "Give one name, or several with commas between them, such as alice or you@example.com" && return 1; }
}
check_timezone() {
  local pattern='^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$'
  [[ $1 =~ $pattern ]] || { say "Give an IANA name, such as Europe/Berlin" && return 1; }
  [ ! -d /usr/share/zoneinfo ] || [ -f "/usr/share/zoneinfo/$1" ] ||
    { say "This host knows no time zone $1; give an IANA name, such as Europe/Berlin" && return 1; }
}
given() { # option value check
  local problem
  problem=$("$3" "$2") || die "$1 $2: $problem"
}

host_timezone() {
  local zone=''
  if [ -L /etc/localtime ]; then
    zone=$(readlink /etc/localtime)
    case $zone in */zoneinfo/*) zone=${zone##*/zoneinfo/} ;; *) zone='' ;; esac
  fi
  if [ -z "$zone" ] && [ -f /etc/timezone ]; then zone=$(head -n 1 /etc/timezone); fi
  zone=${zone:-UTC}
  check_timezone "$zone" > /dev/null && say "$zone" || say UTC
}

# -- Writing files -----------------------------------------------------------

publish() { # file mode: standard input becomes the file, whole or not at all
  (umask 077 && cat > "$1.tmp")
  chmod "$2" "$1.tmp"
  mv "$1.tmp" "$1"
  say "wrote $1"
}

fill() { # example, then name=value...: the example with these settings
  local line name pair example=$1
  shift
  while IFS= read -r line || [ -n "$line" ]; do
    for pair in "$@"; do
      name=${pair%%=*}
      case $line in "$name="* | "#$name="*) line=$pair ;; esac
    done
    printf '%s\n' "$line"
  done < "$example"
}

# -- The checks of a running install -------------------------------------------

check_install() {
  local host user body='' verdict='' tries=${1:-1}
  command -v docker > /dev/null || die "docker is not installed"
  command -v curl > /dev/null || die "curl is not installed"
  [ -f gateway.env ] && [ -f secrets/proxy_secret ] || die "no install here: run ./setup.sh first"
  host=$(setting gateway.env PIRC_ALLOWED_HOSTS) && host=${host%%,*}
  user=$(setting gateway.env PIRC_ALLOWED_USERS) && user=${user%%,*}
  while :; do
    # As the proxy; the secret goes through standard input, not the arguments.
    body=$(printf 'header = "Host: %s"\nheader = "%s: %s"\nheader = "x-pirc-proxy-secret: %s"\n' \
      "$host" "$(identity_header)" "$user" "$(cat secrets/proxy_secret)" |
      curl -sS --max-time 5 -K - "$gateway_url/api/health" 2>&1 || true)
    verdict=$(docker compose --env-file "$images" logs --no-color --no-log-prefix chat 2>&1 |
      grep -E 'agent sandbox (ready|unavailable)' | tail -n 1 || true)
    if [[ $body == *'"nodes":'[1-9]* && $verdict == *'agent sandbox ready'* ]]; then break; fi
    tries=$((tries - 1))
    [ "$tries" -gt 0 ] || break
    sleep 1
  done
  local failed=0
  if [[ $body == *'"nodes":'[1-9]* ]]; then
    say "ok    the Gateway answers and the chat node is linked"
  else
    say "FAIL  the Gateway or the chat node is not ready: ${body:-no answer}"
    say "      docker compose logs gateway chat"
    failed=1
  fi
  if [[ $verdict == *'agent sandbox ready'* ]]; then
    say "ok    agents can start (the sandbox is ready)"
  else
    say "FAIL  no agent can start: ${verdict:-the chat node has said nothing yet}"
    say "      docs/deploy/docker.md, \"Host step: AppArmor\""
    failed=1
  fi
  if curl -fsS --max-time 5 -o /dev/null http://127.0.0.1:8788/ 2> /dev/null; then
    say "ok    the Web app answers"
  else
    say "FAIL  the Web app does not answer on 127.0.0.1:8788"
    say "      docker compose logs web"
    failed=1
  fi
  return "$failed"
}

identity_header() {
  local name
  name=$(setting gateway.env PIRC_IDENTITY_HEADER)
  say "${name:-x-pirc-user}"
}

if [ -n "$only_check" ]; then
  check_install 1
  exit
fi

# -- The questions -------------------------------------------------------------

for file in compose.yaml seccomp-chat.json init-secrets.sh gateway.env.example chat.env.example; do
  [ -f "$file" ] || die "$file is missing: run this in the release's deploy/docker directory"
done
command -v curl > /dev/null || [ -n "$release_file" ] || [ -f "$images" ] || die "curl is not installed"

if [ -f gateway.env ]; then
  if [ -n "$address$users$timezone" ]; then
    warn "gateway.env is there and is kept: its address, users and time zone apply"
  fi
  address=$(setting gateway.env PIRC_ALLOWED_ORIGINS) && address=${address%%,*}
  users=$(setting gateway.env PIRC_ALLOWED_USERS)
  problem=$(check_address "$address") || die "gateway.env, PIRC_ALLOWED_ORIGINS: $problem"
  [ -n "$users" ] || die "gateway.env names no user in PIRC_ALLOWED_USERS"
else
  [ -z "$address" ] || given --address "$address" check_address
  [ -z "$users" ] || given --users "$users" check_users
  [ -z "$timezone" ] || given --timezone "$timezone" check_timezone
  if [ -n "$interactive" ]; then
    [ -n "$address" ] || ask address "The address you will open pirc at (https://…)" "" check_address
    [ -n "$users" ] || ask users "Your user name, as your login sends it (Authelia: Remote-User)" "" check_users
    [ -n "$timezone" ] || ask timezone "Your time zone" "$(host_timezone)" check_timezone
  fi
  [ -n "$address" ] || die "--address is needed"
  [ -n "$users" ] || die "--users is needed"
  timezone=${timezone:-$(host_timezone)}
fi

# As the browser writes them: lower case, no default port, no path.
address=$(printf '%s' "${address%/}" | tr '[:upper:]' '[:lower:]')
address=${address%:443}
host=${address#https://}
name=${host%%:*}
port=443
case $host in *:*) port=${host##*:} ;; esac
users=${users// /}

case $proxy in
  nginx | other) ;;
  '')
    # Kept files answer it: what is there stays as it is.
    if [ -f proxy/pirc.nginx.conf ]; then
      proxy=nginx
    elif [ -n "$interactive" ] && confirm "Is your reverse proxy nginx? (its configuration is then written too)"; then
      proxy=nginx
    else
      proxy=other
    fi
    ;;
  *) die "--proxy is nginx or other" ;;
esac
if [ -n "$tls_cert$tls_key" ]; then
  [ "$proxy" = nginx ] || die "--tls-cert and --tls-key are for --proxy nginx"
  [ -n "$tls_cert" ] && [ -n "$tls_key" ] || die "--tls-cert and --tls-key go together"
  pattern='^/[A-Za-z0-9._/@+-]+$'
  [[ $tls_cert =~ $pattern && $tls_key =~ $pattern ]] ||
    die "--tls-cert and --tls-key are absolute paths without spaces"
fi

# -- The images ------------------------------------------------------------------

release_images() { # prints the image file for the release
  local json line service variable digest
  if [ -n "$release_file" ]; then
    json=$(tr -d ' \t\r\n' < "$release_file")
  else
    json=$(curl -fsSL --proto '=https' --max-time 60 \
      "https://github.com/$repository/releases/download/v$version/pirc-release.json" | tr -d ' \t\r\n') ||
      die "cannot read pirc-release.json of v$version from GitHub: is it released?"
  fi
  [[ $json == '{"format":1,'* ]] || die "pirc-release.json has a format this script does not know"
  [[ $json == *"\"tag\":\"v$version\""* ]] || die "pirc-release.json is not the one of v$version"
  say "# The images of pirc $version (setup.sh). The updater rewrites this file."
  for line in gateway:GATEWAY node:NODE web:WEB updater:UPDATER; do
    service=${line%%:*} variable=${line##*:}
    digest=$(printf '%s' "$json" |
      grep -oE "\"name\":\"ghcr\\.io/$repository-$service\",\"digest\":\"sha256:[0-9a-f]{64}\"" |
      grep -oE 'sha256:[0-9a-f]{64}' | head -n 1 || true)
    [ -n "$digest" ] ||
      die "v$version lists no pirc-$service image: it cannot be installed with this compose.yaml"
    say "PIRC_${variable}_IMAGE=ghcr.io/$repository-$service@$digest"
  done
}

if [ -f "$images" ]; then
  say "kept $images"
else
  if [ -z "$version" ] && [ -f ../../Cargo.toml ]; then
    version=$(sed -n 's/^version = "\(.*\)"$/\1/p' ../../Cargo.toml | head -n 1)
  fi
  [ -n "$version" ] || die "which release? give --version"
  version=${version#v}
  pattern='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
  [[ $version =~ $pattern ]] || die "--version is one release's version, such as 0.11.0"
  # Read first: a release that cannot be read leaves nothing behind.
  content=$(release_images) || exit 1
  printf '%s\n' "$content" | publish "$images" 0644
fi
if [ "$(readlink "$link" 2> /dev/null || true)" = "$images" ]; then
  say "kept $link"
elif [ -e "$link" ] || [ -L "$link" ]; then
  warn "$link is a file of your own and is kept: add '--env-file $images' to every docker compose command"
else
  ln -s "$images" "$link"
  say "wrote $link (a link to $images)"
fi

# -- Settings and secrets ----------------------------------------------------------

if [ -f gateway.env ]; then
  say "kept gateway.env"
else
  settings=("PIRC_ALLOWED_USERS=$users" "PIRC_ALLOWED_ORIGINS=$address"
    "PIRC_ALLOWED_HOSTS=$host" "PIRC_TIMEZONE=$timezone")
  # Only the configuration written below replaces this header, and the Gateway
  # believes what it says.
  if [ "$proxy" = nginx ]; then settings+=("PIRC_CLIENT_ADDRESS_HEADER=x-pirc-client-address"); fi
  fill gateway.env.example "${settings[@]}" | publish gateway.env 0644
fi
if [ -f chat.env ]; then
  say "kept chat.env"
  [ "$(setting chat.env PIRC_ALLOWED_USERS)" = "$(setting gateway.env PIRC_ALLOWED_USERS)" ] ||
    warn "PIRC_ALLOWED_USERS in chat.env and gateway.env differ; they must name the same users"
else
  fill chat.env.example "PIRC_ALLOWED_USERS=$users" "PIRC_BROWSER_BLOCK_HOSTS=$name" | publish chat.env 0644
fi
./init-secrets.sh

if [ "$proxy" = nginx ]; then
  mkdir -p proxy
  chmod 0700 proxy
  if [ -f proxy/pirc.nginx.conf ]; then
    say "kept proxy/pirc.nginx.conf"
  else
    [ -f pirc.nginx.conf.example ] || die "pirc.nginx.conf.example is missing"
    certificate="ssl_certificate /EDIT/fullchain.pem; ssl_certificate_key /EDIT/privkey.pem;"
    if [ -n "$tls_cert" ]; then certificate="ssl_certificate $tls_cert; ssl_certificate_key $tls_key;"; fi
    sed -e "s|listen 443 |listen $port |" -e "s|pirc\\.example\\.ts\\.net|$name|g" \
      -e "s|# ssl_certificate …; ssl_certificate_key …;|$certificate|" \
      pirc.nginx.conf.example | publish proxy/pirc.nginx.conf 0644
  fi
  if [ -f proxy/pirc-proxy-secret.conf ]; then
    say "kept proxy/pirc-proxy-secret.conf"
  else
    printf 'proxy_set_header X-Pirc-Proxy-Secret "%s";\n' "$(cat secrets/proxy_secret)" |
      publish proxy/pirc-proxy-secret.conf 0600
  fi
fi

# -- The host's AppArmor profile -----------------------------------------------------

profile=/etc/apparmor.d/pirc-bwrap
if [ "$(cat /sys/module/apparmor/parameters/enabled 2> /dev/null || true)" = Y ]; then
  if cmp -s apparmor-pirc-bwrap "$profile"; then
    say "kept $profile"
  else
    sudo=sudo
    if [ "$(id -u)" = 0 ]; then sudo=''; fi
    say ""
    say "This host uses AppArmor. The chat service needs its profile pirc-bwrap, installed with:"
    say "  $sudo install -m 0644 apparmor-pirc-bwrap $profile"
    say "  $sudo apparmor_parser -r -W $profile"
    if [ -n "$install_apparmor" ] || { [ -n "$interactive" ] && confirm "Run these two commands now?"; }; then
      $sudo install -m 0644 apparmor-pirc-bwrap "$profile"
      $sudo apparmor_parser -r -W "$profile"
      say "installed $profile"
    else
      warn "without the profile the chat service does not start: run the two commands first"
      start=''
      interactive=''
    fi
  fi
fi

# -- What is left ----------------------------------------------------------------------

say ""
if [ "$proxy" = nginx ]; then
  say "For nginx (proxy/ holds both files; Authelia is expected on 127.0.0.1:9091):"
  if grep -q /EDIT/ proxy/pirc.nginx.conf; then
    say "  1. Put your certificate and key where proxy/pirc.nginx.conf says /EDIT/."
  else
    say "  1. Read proxy/pirc.nginx.conf."
  fi
  say "  2. sudo install -m 0600 proxy/pirc-proxy-secret.conf /etc/nginx/pirc-proxy-secret.conf"
  say "     sudo install -m 0644 proxy/pirc.nginx.conf /etc/nginx/conf.d/pirc.conf"
  say "     sudo nginx -t && sudo systemctl reload nginx"
else
  say "Set up your reverse proxy: docs/deploy/docker.md, \"Reverse proxy\". It sends"
  say "the secret in secrets/proxy_secret as x-pirc-proxy-secret."
fi
say ""
if [ -n "$start" ] || { [ -n "$interactive" ] && command -v docker > /dev/null && confirm "Start pirc now?"; }; then
  docker compose --env-file "$images" up -d
  say ""
  check_install 90 || exit 1
  say ""
  say "pirc runs. Open $address once your proxy is set up."
else
  say "Start pirc with: docker compose up -d"
  say "Then check it with: ./setup.sh --check"
fi
