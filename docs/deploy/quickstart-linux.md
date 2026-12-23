# Linux quick start

[Deployment guide](README.md)

One path from a blank Debian 12 or Ubuntu 24.04 host to your first pot, with every setting and every check in one place. The other deployment pages stay the reference; this page links to them for detail instead of repeating it.

You end with the Gateway and the chat node running, nginx and your forward-auth login in front, the Web app open in a browser, and a pot that answers you.

What you need before you start:

- **A host** running Debian 12 or Ubuntu 24.04, with `sudo`. It stays on, because the Gateway and the chat node do.
- **A name and a certificate** for the host, on a private network (your tailnet, VPN or LAN). Do not expose pirc on the public Internet.
- **Forward auth and TLS**: an Authelia-compatible service that nginx can ask (`auth_request`). This page assumes Authelia on `127.0.0.1:9091` and nginx on the same host. Setting up Authelia itself is out of scope.
- **A model backend**: a subscription login (GitHub Copilot, ChatGPT/Codex) or an API key or endpoint. You add it in the app in [Step 6](#6-your-first-pot).

pirc is a single-user tool: everyone in `PIRC_ALLOWED_USERS` is treated as the same person, and the agents run as accounts you own. Read [One user](README.md#one-user) and the [security model](../../README.md#security-model) first if that is new to you.

Examples use `pirc.example.ts.net` for the host name and `alice` for the user. Lines you must change are marked `EDIT`.

## 1. Choose the install

Releases of pirc 0.11.0 and later ship a Linux archive for each architecture (`pirc-v<version>-linux-x86_64.tar.gz`, `pirc-v<version>-linux-arm64.tar.gz`) beside the Web bundle (`pirc-web-v<version>.tar.gz`), `pirc-release.json` and `SHA256SUMS`. **The Linux archives are published from the first release after `v0.11.0-dev.1`**; that release has only the macOS archive, the Web bundle, an Android APK and the two files. Until you have a release with a Linux archive, build from source (the fallback in Step 2). On Linux there are two ways to get the servers:

| Install                                     | Pick it when                                                                                                                                                                                     |
| ------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Docker Compose** ([docker.md](docker.md)) | The release's `pirc-release.json` lists Docker images (`images` is not `[]`), the host runs Docker Engine with the Compose plugin, and you want only the Gateway and the chat node on this host. |
| **Native** (Step 2)                         | The release lists no images, you want coding workspaces on this host, or you want browser recordings (the Compose node image has no ffmpeg). Coding nodes are always native.                     |

A release lists images only when its Release CI run was started by hand with the `images` option; a tag push builds none. Check `pirc-release.json` on the release page. `v0.11.0-dev.1` lists none.

**Compose path.** Do [Requirements](docker.md#requirements), [Host step: AppArmor](docker.md#host-step-apparmor) and [Install](docker.md#install) in docker.md, then come back here at [Step 4](#4-reverse-proxy-and-the-web-app) (the proxy secret is `secrets/proxy_secret`, the allowlists are in `gateway.env` and `chat.env`) and use the Compose commands marked in [Step 5](#5-checks). What Compose does not give you today, from docker.md:

- no Web app and no phone pairing (planned for M11): Compose runs the Gateway and the chat node only;
- no updater yet (update by hand), and no ffmpeg in the node image.

**How the first pot is reached on Compose today.** In a browser, with the Web bundle from the release served by your own nginx as in [Step 4](#4-reverse-proxy-and-the-web-app). The bundle is an ordinary static site that talks to the Gateway through the proxy, so it works against the Compose Gateway at `127.0.0.1:8787`, but Compose does not ship or serve it and its acceptance does not cover it. The Android app needs phone pairing, which is not part of the Compose install yet. Use the browser.

## 2. Native install

### Packages

```sh
sudo apt-get update
sudo apt-get install -y git bubblewrap ffmpeg curl ca-certificates openssl nginx
```

`ffmpeg` is optional (browser recordings). Install Chromium or Chrome for the agents' browser tools and `web_read`:

- **Debian 12**: `sudo apt-get install -y chromium`.
- **Ubuntu 24.04**: Ubuntu's package archive has no Chromium `.deb`; `chromium-browser` is a snap stub. Install the Google Chrome `.deb` (x86_64) or another Chromium you maintain yourself, not the snap:

  ```sh
  curl -fLO https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
  sudo apt-get install -y ./google-chrome-stable_current_amd64.deb
  ```

  On Ubuntu 23.10 and later, AppArmor may refuse user namespaces to a Chromium without its own profile; see [An AppArmor profile for Chromium](sandbox-and-browser.md#ubuntu-2310-and-later-an-apparmor-profile-for-chromium).

The minimum Chromium is **131.0.6778.0** for this release (`chromiumMinimum` in `pirc-release.json`); [Step 5](#5-checks) checks it.

### Install the release

Download the archive for your CPU, check it against `SHA256SUMS` and unpack it. The archive has the same layout as the macOS one: `bin/pirc-gateway`, `bin/pirc-node`, `bin/pirc-updater` and the Web bundle in `share/pirc/web`. The executables need glibc 2.36 or newer, which Debian 12 and Ubuntu 24.04 have (`ldd --version`). Every part (Gateway, nodes, Web bundle) must come from the same release ([Upgrades](upgrades.md#upgrade-order-and-the-node-protocol)).

```sh
TAG=v0.11.0                  # EDIT: a release that has the Linux archives
ARCH=$(uname -m | sed 's/aarch64/arm64/')     # x86_64 or arm64
mkdir -p ~/pirc-download && cd ~/pirc-download
curl -fLO https://github.com/mozufu/pirc/releases/download/$TAG/pirc-$TAG-linux-$ARCH.tar.gz
curl -fLO https://github.com/mozufu/pirc/releases/download/$TAG/SHA256SUMS
sha256sum --check --ignore-missing SHA256SUMS
sudo install -d /opt/pirc
sudo tar -xzf pirc-$TAG-linux-$ARCH.tar.gz -C /opt/pirc --strip-components=1
/opt/pirc/bin/pirc-gateway --version
/opt/pirc/bin/pirc-node --version
```

`sha256sum` must print `pirc-<tag>-linux-<arch>.tar.gz: OK`; the two `--version` lines print the version without the `v`. The `--strip-components=1` drops the archive's top directory, so the files land in `/opt/pirc/bin` and `/opt/pirc/share/pirc/web`. Keep the executables out of `~/.local/pirc-node` and any directory hidden from agents ([State](node.md#state)); `/opt/pirc/bin` is fine.

**Fallback: build from source**, for a release without a Linux archive (such as `v0.11.0-dev.1`). The Rust toolchain is pinned in `rust-toolchain.toml` (1.98.1). Use `rustup`; the distribution's `rustc` is too old. Build from the release's tag, then install the same layout (the Web bundle then comes from `pirc-web-v<version>.tar.gz`, [Step 4](#4-reverse-proxy-and-the-web-app)):

```sh
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain none
. "$HOME/.cargo/env"
git clone https://github.com/mozufu/pirc.git
cd pirc
git checkout v0.11.0-dev.1        # EDIT: the tag of the release you chose
cargo build --locked --release -p pirc-gateway -p pirc-node
sudo install -d /opt/pirc/bin
sudo install -m 0755 target/release/pirc-gateway target/release/pirc-node /opt/pirc/bin/
```

The first build downloads the pinned toolchain and the crates and takes a while. The build also needs `sudo apt-get install -y build-essential`.

### Accounts and directories

The Gateway and the chat node run as separate accounts that hold nothing else. Agents can read everything their node's account can read, outside a short list of credential stores and pirc's own state ([What the policy is](sandbox-and-browser.md#what-the-policy-is)).

```sh
for name in pirc-gateway pirc-chat; do
  sudo useradd --system --user-group --no-create-home --home-dir /var/lib/$name --shell /usr/sbin/nologin $name
  sudo install -d -m 0700 -o $name -g $name /var/lib/$name
done
sudo install -d -m 0750 -o root -g pirc-gateway /etc/pirc/gateway
sudo install -d -m 0750 -o root -g pirc-chat /etc/pirc/chat
```

State goes to `/var/lib/pirc-gateway/state` and `/var/lib/pirc-chat/state`; pirc creates them with mode `0700`.

### Secrets

Make one node token for the chat node and one proxy secret. Both must be at least 32 characters. The files are read through `<NAME>_FILE` ([Secrets in files](secrets.md#secrets-in-files)), so no secret is in an environment file or a process listing.

```sh
CHAT_TOKEN=$(openssl rand -base64 36)
PROXY_SECRET=$(openssl rand -base64 36)
sudo install -m 0640 -o root -g pirc-gateway /dev/null /etc/pirc/gateway/node_tokens.json
sudo install -m 0640 -o root -g pirc-gateway /dev/null /etc/pirc/gateway/proxy_secret
sudo install -m 0640 -o root -g pirc-chat /dev/null /etc/pirc/chat/node_token
printf '{"chat":"%s"}\n' "$CHAT_TOKEN" | sudo tee /etc/pirc/gateway/node_tokens.json > /dev/null
printf '%s\n' "$PROXY_SECRET" | sudo tee /etc/pirc/gateway/proxy_secret > /dev/null
printf '%s\n' "$CHAT_TOKEN" | sudo tee /etc/pirc/chat/node_token > /dev/null
unset CHAT_TOKEN PROXY_SECRET
```

The gateway's `node_tokens.json` and the chat node's `node_token` carry the same token. The node ID `chat` in the JSON must equal `PIRC_NODE_ID` below.

### Environment files

systemd reads these files itself; do not `source` them in a shell. Put comments on their own lines: systemd would read a trailing `# …` as part of the value. Both files are minimal examples; every setting is in [Gateway](gateway.md) and [Node](node.md).

`/etc/pirc/gateway/gateway.env` (mode `0640`, group `pirc-gateway`):

```sh
PIRC_HOST=127.0.0.1
PIRC_PORT=8787
PIRC_STATE_DIR=/var/lib/pirc-gateway/state
# Exact addresses nginx connects from. nginx is on this host and proxies to 127.0.0.1.
PIRC_TRUSTED_PROXIES=127.0.0.1,::1
# EDIT: exactly what your auth sends in Remote-User (for Authelia, the account's username).
PIRC_ALLOWED_USERS=alice
# EDIT: the address you open in the browser, scheme and host (and port, if not 443).
PIRC_ALLOWED_ORIGINS=https://pirc.example.ts.net
# EDIT: the same host name, as the browser sends it in Host (with the port if it sends one).
PIRC_ALLOWED_HOSTS=pirc.example.ts.net
PIRC_NODE_TOKENS_FILE=/etc/pirc/gateway/node_tokens.json
PIRC_PROXY_SECRET_FILE=/etc/pirc/gateway/proxy_secret
```

`/etc/pirc/chat/chat.env` (mode `0640`, group `pirc-chat`). The chat node must have no `PIRC_WORKSPACES`:

```sh
PIRC_NODE_ID=chat
PIRC_DAEMON_URL=ws://127.0.0.1:8787
PIRC_NODE_TOKEN_FILE=/etc/pirc/chat/node_token
PIRC_STATE_DIR=/var/lib/pirc-chat/state
# EDIT: the same users as the gateway's PIRC_ALLOWED_USERS.
PIRC_ALLOWED_USERS=alice
# EDIT: the gateway's public host name, without a port. The agents' browser never opens it.
PIRC_BROWSER_BLOCK_HOSTS=pirc.example.ts.net
# The account has no login shell; side-panel terminals need a real one.
PIRC_TERMINAL_SHELL=/bin/bash
```

Create each file empty with the right owner, then edit it:

```sh
sudo install -m 0640 -o root -g pirc-gateway /dev/null /etc/pirc/gateway/gateway.env
sudo install -m 0640 -o root -g pirc-chat /dev/null /etc/pirc/chat/chat.env
sudoedit /etc/pirc/gateway/gateway.env
sudoedit /etc/pirc/chat/chat.env
```

`PIRC_ALLOWED_USERS` must match the identity that [Step 4](#4-reverse-proxy-and-the-web-app) puts in `x-pirc-user`.

### systemd units

Minimal examples, mirroring the hardening of the NixOS module (`nix/module.nix`; [Hardening and its consequences](nixos.md#hardening-and-its-consequences)). The node unit leaves out `ProtectKernelTunables`, `RestrictNamespaces` and `SystemCallFilter` on purpose: bubblewrap creates namespaces and mounts its own `/proc`, and those settings stop it, so no agent starts. Do not add them.

`/etc/systemd/system/pirc-gateway.service`:

```ini
[Unit]
Description=pirc gateway
After=network.target

[Service]
Type=simple
User=pirc-gateway
Group=pirc-gateway
WorkingDirectory=/var/lib/pirc-gateway
EnvironmentFile=/etc/pirc/gateway/gateway.env
ExecStart=/opt/pirc/bin/pirc-gateway
ExecReload=/usr/bin/kill -HUP $MAINPID
Restart=on-failure
RestartSec=3
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectSystem=strict
ReadWritePaths=/var/lib/pirc-gateway
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
ProtectProc=invisible
RestrictSUIDSGID=true
RestrictRealtime=true
RestrictNamespaces=true
LockPersonality=true
CapabilityBoundingSet=
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
SystemCallFilter=@system-service
SystemCallArchitectures=native

[Install]
WantedBy=multi-user.target
```

`/etc/systemd/system/pirc-chat.service`:

```ini
[Unit]
Description=pirc chat node
After=pirc-gateway.service
Requires=pirc-gateway.service

[Service]
Type=simple
User=pirc-chat
Group=pirc-chat
WorkingDirectory=/var/lib/pirc-chat
EnvironmentFile=/etc/pirc/chat/chat.env
ExecStart=/opt/pirc/bin/pirc-node chat
Restart=on-failure
RestartSec=3
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectSystem=strict
ReadWritePaths=/var/lib/pirc-chat
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
RestrictRealtime=true
LockPersonality=true
CapabilityBoundingSet=
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK

[Install]
WantedBy=multi-user.target
```

```sh
sudo systemctl daemon-reload
```

Do not start them yet: run checks 1 and 2 of [Step 5](#5-checks) first. The units are named `pirc-gateway` and `pirc-chat`; [Troubleshooting](troubleshooting.md) uses the NixOS names `pirc` and `pirc-node` in its `journalctl` examples.

### Optional: a coding node

A coding node runs agents in your repositories on this host. Skip it for the first pot; add it when the first pot works. It needs its own account, token and state, and its workspaces must not live under `/home` (the unit hides it).

```sh
sudo useradd --system --user-group --no-create-home --home-dir /var/lib/pirc-code --shell /usr/sbin/nologin pirc-code
sudo install -d -m 0700 -o pirc-code -g pirc-code /var/lib/pirc-code
sudo install -d -m 0750 -o pirc-code -g pirc-code /srv/work
sudo install -d -m 0750 -o root -g pirc-code /etc/pirc/code
CODE_TOKEN=$(openssl rand -base64 36)
sudo install -m 0640 -o root -g pirc-code /dev/null /etc/pirc/code/node_token
printf '%s\n' "$CODE_TOKEN" | sudo tee /etc/pirc/code/node_token > /dev/null
printf '{"chat":"%s","code":"%s"}\n' "$(sudo cat /etc/pirc/chat/node_token)" "$CODE_TOKEN" | sudo tee /etc/pirc/gateway/node_tokens.json > /dev/null
unset CODE_TOKEN
```

Clone a repository into `/srv/work` as `pirc-code` (the workspace path must exist), and create `/etc/pirc/code/code.env` (mode `0640`, group `pirc-code`) as you did the other two:

```sh
sudo -u pirc-code git clone https://example.com/you/repo.git /srv/work/repo   # EDIT: your repository
```

```sh
PIRC_NODE_ID=code
PIRC_DAEMON_URL=ws://127.0.0.1:8787
PIRC_NODE_TOKEN_FILE=/etc/pirc/code/node_token
PIRC_STATE_DIR=/var/lib/pirc-code/state
# EDIT: the same users as the gateway.
PIRC_ALLOWED_USERS=alice
# EDIT: the gateway's public host name, without a port.
PIRC_BROWSER_BLOCK_HOSTS=pirc.example.ts.net
PIRC_TERMINAL_SHELL=/bin/bash
# EDIT: your repositories. JSON, so keep the single quotes (systemd strips them).
PIRC_WORKSPACES='[{"id":"repo","path":"/srv/work/repo","displayName":"repo"}]'
```

Copy `pirc-chat.service` to `pirc-code.service`, then change `Description`, `User`, `Group`, `WorkingDirectory`, `EnvironmentFile`, `ExecStart=/opt/pirc/bin/pirc-node` (no `chat`) and `ReadWritePaths=/var/lib/pirc-code /srv/work`. Restart the Gateway (it reads the tokens at start), then enable `pirc-code`. Git and GitHub credentials for its agents are in [Git and the GitHub CLI](sandbox-and-browser.md#git-and-the-github-cli).

## 3. Start the servers

```sh
sudo systemctl enable --now pirc-gateway
journalctl -u pirc-gateway -n 20 --no-pager
```

Check 3 below says what to expect. Then start the chat node and run checks 4 and 5:

```sh
sudo systemctl enable --now pirc-chat
journalctl -u pirc-chat -n 20 --no-pager
```

Both log JSON lines to the journal ([Signals and lifecycle](gateway.md#signals-and-lifecycle)).

## 4. Reverse proxy and the web app

### The web bundle

The Gateway does not serve the Web client; nginx does. On the native path with a release archive you already have it: `/opt/pirc/share/pirc/web`. On Compose, or when you built from source, download the bundle of the same release, check it and unpack it:

```sh
TAG=v0.11.0-dev.1        # EDIT: the release tag
mkdir -p ~/pirc-download && cd ~/pirc-download
curl -fLO https://github.com/mozufu/pirc/releases/download/$TAG/pirc-web-$TAG.tar.gz
curl -fLO https://github.com/mozufu/pirc/releases/download/$TAG/SHA256SUMS
sha256sum --check --ignore-missing SHA256SUMS
sudo mkdir -p /srv/pirc
sudo tar -xzf pirc-web-$TAG.tar.gz -C /srv/pirc --strip-components=1
```

`sha256sum` must print `pirc-web-v<version>.tar.gz: OK`. That archive holds `web/`, third-party notices and the license, so the files are in `/srv/pirc/web`. Set nginx's `root` below to the directory you use. What the bundle contains and how it must be cached: [Web bundle](reverse-proxy.md#web-bundle).

### The proxy secret

nginx proves itself to the Gateway with the secret in the header `x-pirc-proxy-secret`, on every `/api/` request ([Proxy shared secret](reverse-proxy.md#proxy-shared-secret)). Put it in a file only root and nginx can read:

```sh
sudo install -m 0640 -o root -g www-data /dev/null /etc/nginx/pirc-proxy-secret.conf
printf 'proxy_set_header X-Pirc-Proxy-Secret "%s";\n' "$(sudo cat /etc/pirc/gateway/proxy_secret)" | sudo tee /etc/nginx/pirc-proxy-secret.conf > /dev/null
```

On Compose, read the secret from `deploy/docker/secrets/proxy_secret` instead.

### nginx

A minimal example for `/etc/nginx/sites-available/pirc` (link it into `sites-enabled`), from the Authelia `auth_request` example in [Reverse proxy](reverse-proxy.md#nginx-authelia-auth_request). It includes what a phone needs: the two [pairing routes](reverse-proxy.md#pairing-routes) and the line that lets [device tokens](reverse-proxy.md#device-tokens) through. It leaves out `/node/connect` for nodes on other machines (the nodes on this host connect to `127.0.0.1:8787` directly). Add it from the reference when you need it.

```nginx
# Included in http {}: the rate limits of the two pairing routes, per client address.
limit_req_zone $binary_remote_addr zone=pirc_pairing_create:1m rate=1r/m;
limit_req_zone $binary_remote_addr zone=pirc_pairing_claim:1m rate=10r/s;

server {
  listen 443 ssl http2;
  # EDIT: your host name and certificate.
  server_name pirc.example.ts.net;
  ssl_certificate     /etc/ssl/pirc/pirc.example.ts.net.crt;
  ssl_certificate_key /etc/ssl/pirc/pirc.example.ts.net.key;

  # EDIT: /opt/pirc/share/pirc/web (release archive) or /srv/pirc/web (pirc-web archive).
  root /opt/pirc/share/pirc/web;

  location = /_pirc_auth {
    internal;
    # Device tokens: no identity, the gateway checks the token.
    if ($http_authorization ~* "^bearer\s+pirc_dev_") { return 200; }
    # EDIT if your Authelia listens elsewhere.
    proxy_pass http://127.0.0.1:9091/api/authz/auth-request;
    proxy_pass_request_body off;
    proxy_set_header Content-Length "";
    proxy_set_header X-Original-URL $scheme://$http_host$request_uri;
    proxy_set_header X-Original-Method $request_method;
    proxy_set_header Host $http_host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
  }

  location /api/ {
    auth_request /_pirc_auth;
    auth_request_set $pirc_user $upstream_http_remote_user;
    proxy_pass http://127.0.0.1:8787;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header x-pirc-user $pirc_user;
    proxy_set_header Host $http_host;
    proxy_set_header Origin $http_origin;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    include /etc/nginx/pirc-proxy-secret.conf;
    proxy_read_timeout 1h;
    # Uploads: nginx refuses bodies over 1 MiB by default; the Gateway allows up
    # to PIRC_UPLOAD_MAX_BYTES (10 MiB by default, at most 11 MiB).
    client_max_body_size 12m;
  }

  # Pairing: an app with no token (reverse-proxy.md, "Pairing routes"). nginx matches the decoded,
  # normalised path, so both locations forward the route they matched and not
  # the path as written. \z, not $, which also matches before a final newline.
  # Keep the second above any regex location of yours that matches /api/.
  location = /api/pairing/requests {
    limit_except POST { deny all; }
    limit_req zone=pirc_pairing_create burst=5 nodelay;
    limit_req_status 429;
    auth_request off;
    client_max_body_size 4k;
    proxy_pass http://127.0.0.1:8787/api/pairing/requests;
    proxy_set_header x-pirc-user "";
    proxy_set_header X-Pirc-Management "";
    proxy_set_header Cookie "";
    proxy_set_header X-Pirc-Client-Address $remote_addr;      # PIRC_CLIENT_ADDRESS_HEADER
    include /etc/nginx/pirc-proxy-secret.conf;
    proxy_set_header Host $http_host;
    proxy_set_header Origin $http_origin;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  }

  location ~ "^/api/pairing/requests/(?<pairing_id>[A-Za-z0-9_-]{32})/claim\z" {
    limit_except POST { deny all; }
    limit_req zone=pirc_pairing_claim burst=20 nodelay;
    limit_req_status 429;
    auth_request off;
    client_max_body_size 4k;
    rewrite ^ /api/pairing/requests/$pairing_id/claim? break;
    proxy_pass http://127.0.0.1:8787;
    proxy_set_header x-pirc-user "";
    proxy_set_header X-Pirc-Management "";
    proxy_set_header Cookie "";
    proxy_set_header X-Pirc-Client-Address $remote_addr;      # PIRC_CLIENT_ADDRESS_HEADER
    include /etc/nginx/pirc-proxy-secret.conf;
    proxy_set_header Host $http_host;
    proxy_set_header Origin $http_origin;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  }

  # The frame for HTML an agent wrote has headers of its own (reverse-proxy.md).
  location = /sandbox.html {
    auth_request /_pirc_auth;
    add_header Content-Security-Policy "sandbox allow-scripts; frame-ancestors 'self'" always;
    add_header Connection-Allowlist "()" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Cache-Control "no-cache" always;
  }

  location / {
    auth_request /_pirc_auth;
    try_files $uri $uri/ /index.html;
    add_header Content-Security-Policy "frame-ancestors 'none'" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "DENY" always;
    add_header Cache-Control "no-cache" always;
  }
}
```

The two pairing locations tell the Gateway the address of the device that asks. Once nginx is reloaded with them, name that header to the Gateway: add `PIRC_CLIENT_ADDRESS_HEADER=x-pirc-client-address` to `gateway.env` and restart the Gateway. Not before: the Gateway believes what the header says.

Authelia needs an access rule for the host name that applies forward auth (and the login) to it. nginx always overwrites `x-pirc-user` with Authelia's `Remote-User`, so a header sent by a client never reaches the Gateway. Then:

```sh
sudo ln -s /etc/nginx/sites-available/pirc /etc/nginx/sites-enabled/pirc
sudo nginx -t && sudo systemctl reload nginx
```

`nginx -t` must say `syntax is ok` and `test is successful`.

## 5. Checks

These are the environment checks, in the order you can run them. They cover items 1 to 7 of the [Minimum checklist](README.md#minimum-checklist) and add the host checks that come before them; item 8 (restoring a backup once) is in [Backup and recovery](backup-and-recovery.md). Where each item is covered:

- Items 1 to 4 are settings you made in Step 2 (loopback listener, exact allowlists, 36-byte random tokens in files only the right account reads); checks 3, 4 and 6 show that they took effect. This example has only local nodes, so no `/node/connect` route is exposed.
- Item 5, the forged header, is checks 6 and 7. Item 6, the node list, is check 8. Item 7, a prompt in each workspace, is check 9.

**Before you start the servers**

1. **Bubblewrap works for the node's account.** A quick test of the capability the node's start-up probe needs (unprivileged user namespaces and bubblewrap):

   ```sh
   sudo -u pirc-chat sh -c 'cd / && bwrap --unshare-all --ro-bind / / --dev /dev true' && echo sandbox-ok
   ```

   Expected: `sandbox-ok` and no other output. An error about namespaces, a uid map or the loopback device means unprivileged user namespaces are refused. On Ubuntu 23.10 and later (24.04 included) look at `sysctl kernel.apparmor_restrict_unprivileged_userns`: `1` means AppArmor restricts them. Install the AppArmor profile for bubblewrap ([An AppArmor profile for bubblewrap](sandbox-and-browser.md#ubuntu-2310-and-later-an-apparmor-profile-for-bubblewrap)), which allows user namespaces to `bwrap` alone, and run this check again. Do not turn the restriction off for the whole system. Debian 12 allows them by default. This check runs outside the unit, so check 5 is what proves the unit's hardening.

2. **Chromium is new enough.** Compare the four numbers one by one against **131.0.6778.0**:

   ```sh
   chromium --version              # Debian; on Ubuntu with Chrome: google-chrome-stable --version
   ```

   Expected: for example `Chromium 131.0.6778.264 built on Debian GNU/Linux 12 (bookworm)`, with a version at or above the minimum. If it is older, or prints nothing like a version, the browser tools and `web_read` are off ([Minimum Chromium version](sandbox-and-browser.md#minimum-chromium-version)). Compose: skip checks 1 and 2; the image carries its own Chromium and its build refuses one below the minimum, and the AppArmor step is in docker.md.

**After you start the servers**

3. **The Gateway is up.** The journal shows `"msg":"listening on http://127.0.0.1:8787"` (after `daemon startup recovery complete`). Then, from the host, acting as the proxy:

   ```sh
   curl -s -H 'Host: pirc.example.ts.net' -H 'x-pirc-user: alice' \
     -H "x-pirc-proxy-secret: $(sudo cat /etc/pirc/gateway/proxy_secret)" http://127.0.0.1:8787/api/health
   ```

   Expected before the node starts: `{"ok":true,"version":2,"nodes":0}`. (Use your `PIRC_ALLOWED_HOSTS` value in `Host`, and a user from `PIRC_ALLOWED_USERS`.) Compose: the same command with `$(cat secrets/proxy_secret)` ([Reverse proxy](docker.md#reverse-proxy) in docker.md).

4. **The node is linked.** The chat node's journal has `registered with daemon ws://127.0.0.1:8787; providers: …` (the list is empty until you add a backend). Run the command of check 3 again: the answer now ends in `"nodes":1`. A coding node adds one more.

5. **The sandbox is ready.** `journalctl -u pirc-chat | grep 'agent sandbox'` shows `agent sandbox ready: bubblewrap: /usr/bin/bwrap`. If it says `agent sandbox unavailable, no agent can start: …`, the reason follows; no agent runs until it is fixed ([Troubleshooting](troubleshooting.md#agents)). Compose: `docker compose --env-file pirc-images.env logs chat | grep 'agent sandbox'`.

6. **The Gateway refuses a request without the proxy secret** (checklist items 1 and 5). From the host:

   ```sh
   curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: pirc.example.ts.net' -H 'x-pirc-user: alice' http://127.0.0.1:8787/api/health
   ```

   Expected: `401`.

7. **The proxy refuses a forged identity** (checklist item 5). From another machine, with no login:

   ```sh
   curl -s -o /dev/null -w '%{http_code}\n' https://pirc.example.ts.net/api/health
   curl -s -o /dev/null -w '%{http_code}\n' -H 'x-pirc-user: alice' https://pirc.example.ts.net/api/health
   ```

   Expected: both `401` (or the login redirect `302` if your Authelia is set to redirect), never `200`. A `200` on the second means a client header got through: stop and fix the proxy.

8. **Through the proxy, signed in.** Open `https://pirc.example.ts.net/api/health` in a browser and sign in. Expected: `{"ok":true,"version":2,"nodes":1}`. Then open `https://pirc.example.ts.net/api/nodes`: it lists a node with `"id":"chat"` (checklist item 6), plus every coding node you added.

9. **A prompt runs in each workspace** (checklist item 7). This is the first message in [Step 6](#6-your-first-pot): a pot's own session runs in the sandbox, so an answer proves the link, the sandbox and the model together. For a coding node, send a trivial prompt in a new work session in its workspace.

## 6. Your first pot

1. Open `https://pirc.example.ts.net/` and sign in. The Web app uses the address of its own page as the Gateway, so there is nothing to pair or type.
2. **Add a model backend.** Open **Settings** in the app's side menu, then **AI → Model providers and default model**. Under **Accounts**, **Sign in** with a subscription, or choose **Add a provider**: pick the **Provider**, give it a **Name on this Gateway**, enter the **API key** and use **Find models**. Check that a **Default model** is set. Details and the supported backends: [Model backends](../guides/model-backends.md). Without one, the new-pot form says "The Gateway serves no models yet."
3. **Create the pot.** On the **Chat** tab, a real empty account shows **Your first pot** and **Create first pot**; choose it (otherwise use **New pot or group** at the top bar). The form has four steps:
   1. **Look and personality**: give it a **Name**. The rest can stay.
   2. **Work**: leave as is.
   3. **What it can do**: under **How far it can go**, choose **Only answer you**. The pot then watches nothing and cannot start work. **Reviews its own work** stays **Off**, its default for this choice.
   4. **Models**: the **Main model** is already the Gateway's default model. Choose **Create** (**Create** followed by the pot's name).
4. **Send a message.** The pot opens, with **Only answers you** in its header. Type in **Message…** and choose **Send**. A reply means the Gateway, the chat node, the sandbox and the model all work.

To use the Android app instead, pair it from the Web app: **Settings → Devices → Pair a phone** shows the Gateway address as a QR code ([Pairing routes](reverse-proxy.md#pairing-routes) shows the proxy rules an app that has no token needs, [Device tokens](reverse-proxy.md#device-tokens) the one a paired phone needs). The phone must reach the Gateway host on your private network over TLS. On the first native launch, a short welcome offers **Language & appearance** (language, appearance, text size and motion effects) and **Get started** goes to pairing. With a camera, **Scan QR code** is primary and **Enter the address manually** opens the fields; without a scanner the fields are shown directly. Press **Continue**, press **Approve** in the signed-in browser that opens, then type the 6-digit code into the app and press **Pair**. **Use a pairing link** is the older second way: a one-time link from **Pair a new device**. Success shows **Paired and connected** only after the token is saved and the connection is online. The welcome appears once per install; later launches, unpairing and re-pairing go straight to pairing, and there is no in-app reset (clear app data or reinstall). **Help** on the pairing screen links to this page and the deployment docs.

## 7. When something fails

| What you see                                                                                                          | Likely cause and where to look                                                                                                                                                                                                                                                                                                                                                                                                       |
| --------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `pirc-gateway` or `pirc-chat` exits at start with a message naming a variable                                         | A required value is missing or wrong (an empty allowlist, a token under 32 characters, a node-only variable in the gateway's file). Read `journalctl -u pirc-gateway -n 30`; [Start-up](troubleshooting.md#start-up).                                                                                                                                                                                                                |
| `401 … not from a trusted proxy`, `403` for you, or an `Origin`/`Host` error in the browser                           | `PIRC_TRUSTED_PROXIES`, `PIRC_ALLOWED_USERS`, `PIRC_ALLOWED_ORIGINS` or `PIRC_ALLOWED_HOSTS` does not match exactly what nginx and the browser send, including scheme and port. [Authentication](troubleshooting.md#authentication).                                                                                                                                                                                                 |
| Check 3 works, but `"nodes"` stays `0`                                                                                | The node's token or ID does not match `node_tokens.json` (`the gateway refused this node's credentials`), or the executables are from different releases (`daemon rejected this node protocol version`). [Nodes and the link](troubleshooting.md#nodes-and-the-link).                                                                                                                                                                |
| `agent sandbox unavailable, no agent can start`, or prompts fail with **Agents on this node must run in the sandbox** | User namespaces are refused (check 1; on Ubuntu 24.04 the AppArmor restriction: [install the profile for bubblewrap](sandbox-and-browser.md#ubuntu-2310-and-later-an-apparmor-profile-for-bubblewrap)), bubblewrap is missing, or a hardening setting was added to the node unit. On Compose, the chat container needs the AppArmor profile and the seccomp settings of [docker.md](docker.md). [Agents](troubleshooting.md#agents). |
| The app opens, but there are no models or no default model                                                            | No backend yet: do [Step 6](#6-your-first-pot), item 2. [Model backends](gateway.md#model-backends).                                                                                                                                                                                                                                                                                                                                 |
| The page shows an old version, or the Gateway answers `426 client_upgrade_required`                                   | The Web bundle is not from the same release as the Gateway, or an old copy is cached. Use the Web bundle of the same release and keep `Cache-Control: no-cache`. [Web client](troubleshooting.md#web-client).                                                                                                                                                                                                                        |

Browser tools missing, or `Could not start the browser` naming a version: Chromium is missing or below the minimum (check 2).

## Next

- Back up both state directories and restore them once on a scratch machine ([Backup and recovery](backup-and-recovery.md)).
- Update the Gateway and every node together ([Upgrades](upgrades.md#upgrade-order-and-the-node-protocol)).
- Add a coding node, a phone, remote nodes ([Topology](topology.md)) or web search (`EXA_API_KEY_FILE`, [Secrets in files](secrets.md#secrets-in-files)).
