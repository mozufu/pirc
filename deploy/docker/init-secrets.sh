#!/usr/bin/env bash
# Writes the secrets compose.yaml mounts, once (docs/deploy/docker.md):
#   secrets/node_token         the chat node's token
#   secrets/node_tokens.json   the Gateway's PIRC_NODE_TOKENS, {"chat": <same token>}
#   secrets/proxy_secret       the shared secret your reverse proxy sends as
#                              x-pirc-proxy-secret
# Each is 48 random characters. Existing files are kept; delete one (and its
# pair) to make a new one. The directory is 0700 and the files 0644, so that
# the containers' user (10001) can read them while other host users cannot
# reach them; Compose mounts the files as they are.
set -euo pipefail
cd "$(dirname "$0")"
random() { head -c 36 /dev/urandom | base64 | tr -d '\n'; }
umask 077
mkdir -p secrets
chmod 0700 secrets
write() { # name, value
  [ -e "secrets/$1" ] && { echo "kept secrets/$1"; return; }
  printf '%s\n' "$2" > "secrets/$1.tmp"
  chmod 0644 "secrets/$1.tmp"
  mv "secrets/$1.tmp" "secrets/$1"
  echo "wrote secrets/$1"
}
if [ -e secrets/node_token ] && [ -e secrets/node_tokens.json ]; then
  echo "kept secrets/node_token and secrets/node_tokens.json"
elif [ -e secrets/node_token ] || [ -e secrets/node_tokens.json ]; then
  echo "only one of secrets/node_token and secrets/node_tokens.json exists; delete it and run again" >&2
  exit 1
else
  token=$(random)
  write node_token "$token"
  write node_tokens.json "{\"chat\":\"$token\"}"
fi
write proxy_secret "$(random)"
