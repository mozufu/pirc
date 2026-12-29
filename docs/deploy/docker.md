# Docker Compose

[Deployment guide](README.md)

pirc's Gateway, chat node and Web app on Docker Compose, for an always-on **Linux** host. The files are in [`deploy/docker/`](../../deploy/docker/).

**Linux hosts only.** Docker Desktop on macOS and Windows runs containers in a Linux VM, where the agent sandbox depends on a kernel and settings pirc does not control or test. On a Mac, run pirc from the native archive ([macOS node](macos-node.md)). Coding nodes stay native on every system: they need your workspaces and toolchains.

**Docker is a way to install pirc, not a security layer (P36).** The boundary around agents is the agent sandbox (bubblewrap), the same as on a native install. The container settings below exist so that bubblewrap can run inside the container; without them the chat node keeps running but starts no agent.

Your reverse proxy sends the browser to the Web app and the API to the Gateway ([Reverse proxy](#reverse-proxy)); phones and Macs pair with it as with any install ([Device tokens](reverse-proxy.md#device-tokens)). The updater answers the Gateway on its [control socket](#the-control-socket): an update you approve in the App drains the Gateway, is backed up and applied ([In the App](#in-the-app)). The [updater](#updating) can also be run by hand.

## What runs

| Service   | Image                         | Does                                                                                                                                                             |
| --------- | ----------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `net`     | Debian, pinned                | Holds the network namespace that `gateway` and `chat` share, and publishes the Gateway on `127.0.0.1:8787`. Runs `sleep` as `nobody`; never updated.             |
| `gateway` | `ghcr.io/mozufu/pirc-gateway` | The Gateway. State in the volume `pirc_gateway`.                                                                                                                 |
| `chat`    | `ghcr.io/mozufu/pirc-node`    | The chat node (`pirc-node chat`), with bubblewrap, Chromium and fonts. Connects to the Gateway on the shared loopback. State in the volume `pirc_chat`.          |
| `web`     | `ghcr.io/mozufu/pirc-web`     | The Web app's static files, served by nginx on `127.0.0.1:8788`, on a network of its own. It holds no state and passes no request on.                            |
| `updater` | `ghcr.io/mozufu/pirc-updater` | Answers the Gateway on its [control socket](#the-control-socket), and is run by hand to update ([Updating](#updating)). The only service with the Docker socket. |

Sharing one network namespace keeps the node link on loopback, where plain `ws://` is allowed, and lets either service be recreated without cutting the link. Agents do not share it: each runs in the sandbox's own network namespace, behind the node's proxy.

The Gateway, Node and Web images run as user 10001 with a read-only root file system, no capabilities and `no-new-privileges`. `HOME` and the state of the Gateway and the node are in their volumes (`/var/lib/pirc/gateway`, `/var/lib/pirc/chat`); the Web service has no volume and writes only to a `tmpfs` at `/tmp`. Images are referenced by digest only, from `pirc-images.env`. The updater runs as root in its container with only the `CHOWN` and `DAC_OVERRIDE` capabilities, to rewrite `pirc-images.env` in your directory and keep its owner.

The chat node also gets (P55, measured in [the Docker spike](../../plans/docker-spike.md)):

- `seccomp-chat.json`: Docker's default seccomp profile plus `clone`, `unshare`, `mount`, `umount2`, `pivot_root` and `chroot`, which bubblewrap and Chromium's sandbox need without `CAP_SYS_ADMIN`;
- an unmasked `/proc` (`systempaths=unconfined`), so the sandbox can mount its own. This is safe only because the container's user is not root and cannot become root;
- the AppArmor profile `pirc-bwrap` where the host has AppArmor ([host step](#host-step-apparmor)). Docker ignores it on a host without AppArmor.

## Requirements

- Linux x86_64 or arm64 with Docker Engine and the Compose plugin (`docker compose`). Measured: rootful Docker on Ubuntu 24.04. Rootless Docker and Podman ran the sandbox in the spike, but this Compose file is not measured on them: their port forwarding changes the address the Gateway sees for your proxy (see [Reverse proxy](#reverse-proxy)).
- A reverse proxy with forward authentication and TLS, on the same host ([Reverse proxy](reverse-proxy.md)).
- The address range `10.247.0.0/29` free for the `pirc` network. If it is taken, change the subnet, its gateway and `PIRC_TRUSTED_PROXIES` in `compose.yaml` together.

## Install

From a checkout of the release tag, or a copy of its `deploy/docker/` (then add `--version <x.y.z>`):

```sh
cd deploy/docker
./setup.sh
```

It asks for the address you will open pirc at, your user name as your login sends it, your time zone, and whether your proxy is nginx. Then it:

- writes `pirc-images.env` with the image digests of the release, read from its `pirc-release.json` on GitHub, and a link `.env` to it, so that `docker compose` finds the images by itself;
- writes `gateway.env` and `chat.env` with the same users and address ([Settings](#settings-and-models));
- writes `secrets/` ([Files](#the-files));
- for nginx, writes `proxy/pirc.nginx.conf`, the [example below](#nginx-authelia-auth_request) with your address, and `proxy/pirc-proxy-secret.conf`, and shows the commands that install them;
- on a host with AppArmor, shows the two commands of the [host step](#host-step-apparmor) and runs them with `sudo` if you agree. It uses `sudo` for nothing else;
- offers to start pirc, and then checks it.

A file that is there is kept, never changed, so you can run it again at any time; delete a file to have it made again. In an install you made by hand it adds only what is missing, such as the `.env` link. `./setup.sh --help` lists the options for a run without questions.

If you did not start pirc from the script:

```sh
docker compose up -d
./setup.sh --check
```

`--check` says whether the chat node is linked to the Gateway, whether agents can start, and whether the Web app answers, and names the log to read when one of them does not. It does not check your proxy or your login ([Checking](#checking)).

### The files

- `pirc-images.env` names the four images by digest, never by tag. A release whose `pirc-release.json` lists no `pirc-web` is older than the Web service, and the script refuses it: install it with the `compose.yaml` of its own tag.
- `.env` is a link to it. If you have a `.env` of your own there, the script keeps it; then add `--env-file pirc-images.env` to every `docker compose` command on this page.
- `secrets/` holds `node_token`, `node_tokens.json` (the same token as the Gateway's `PIRC_NODE_TOKENS`) and `proxy_secret`, which `init-secrets.sh` writes once. The directory is `0700`; the files are `0644` so that the containers' user can read them, because Compose mounts them as they are. The Gateway and the node read them through `<NAME>_FILE` ([Secrets in files](secrets.md#secrets-in-files)), and the node closes them to agents.
- `gateway.env`, `chat.env`, `pirc-images.env`, `secrets/` and `proxy/` hold your settings and secrets: keep them out of Git (a checkout ignores them).

By hand, without the script: copy each `.example` file to its name and edit it, run `./init-secrets.sh`, do the host step, and link `.env` with `ln -s pirc-images.env .env`.

### Host step: AppArmor

`setup.sh` offers this step. On a host with AppArmor (Ubuntu, Debian), the profile must be loaded before the chat container starts, and at every boot:

```sh
sudo install -m 0644 deploy/docker/apparmor-pirc-bwrap /etc/apparmor.d/pirc-bwrap
sudo apparmor_parser -r -W /etc/apparmor.d/pirc-bwrap
```

It is Docker's default profile with `mount`, `pivot_root` and `userns` allowed. On Ubuntu 24.04 as installed, rootful Docker needs it: Ubuntu restricts unprivileged user namespaces (`kernel.apparmor_restrict_unprivileged_userns=1`), and without the profile bubblewrap cannot set up the sandbox. Without the profile loaded, Docker refuses to start the chat container.

Check the chat node's sandbox at any time:

```sh
docker compose logs chat | grep 'agent sandbox'
```

`agent sandbox ready` means agents can start. `no agent can start` names the missing setting: the AppArmor profile, or a host that refuses user namespaces.

## Reverse proxy

Your proxy does the TLS and the forward authentication and sends each path to one of two services:

| Path                                           | To                           | Forward auth                                                                |
| ---------------------------------------------- | ---------------------------- | --------------------------------------------------------------------------- |
| `/api/…`                                       | `127.0.0.1:8787` (`gateway`) | yes; no for device tokens ([Device tokens](reverse-proxy.md#device-tokens)) |
| `POST /api/pairing/requests`, `…/<id>/claim`   | `127.0.0.1:8787` (`gateway`) | no ([Pairing routes](reverse-proxy.md#pairing-routes))                      |
| `/node/connect` (nodes on other machines only) | `127.0.0.1:8787` (`gateway`) | no; the node's token                                                        |
| `/` and every other path (the Web app)         | `127.0.0.1:8788` (`web`)     | yes                                                                         |

The `web` service passes nothing on to the Gateway. It sends the Web app's [security headers](reverse-proxy.md#security-response-headers), [those of `sandbox.html`](reverse-proxy.md#the-frame-for-agent-html) and `Cache-Control: no-cache` itself, so the proxy adds none and caches nothing. Everything else in [Reverse proxy](reverse-proxy.md) applies: what the proxy must strip and pass on, the shared secret from `secrets/proxy_secret` in `x-pirc-proxy-secret`, and the pairing routes. A connection from the host to the published port reaches the Gateway from the `pirc` network's gateway address, `10.247.0.1`, which `compose.yaml` sets as `PIRC_TRUSTED_PROXIES`. Every process on the host can connect from that address too, so the proxy secret is required.

So that pairing limits and the approval page know a client's address, also name the header your proxy states it in, in `gateway.env`, once the proxy replaces it ([Client address](reverse-proxy.md#client-address)): `PIRC_CLIENT_ADDRESS_HEADER=x-pirc-client-address` with the nginx example below, `x-real-ip` with Traefik.

### nginx (Authelia `auth_request`)

`setup.sh` writes this with your address into `proxy/pirc.nginx.conf`. Authelia itself is yours to set up: give it a rule for the host name, and change its address below if it is not on `127.0.0.1:9091`.

```nginx
# In http {}: the rate limits of the two pairing routes, per client address.
limit_req_zone $binary_remote_addr zone=pirc_pairing_create:1m rate=1r/m;
limit_req_zone $binary_remote_addr zone=pirc_pairing_claim:1m rate=10r/s;

server {
  listen 443 ssl http2;
  server_name pirc.example.ts.net;
  # ssl_certificate …; ssl_certificate_key …;

  location = /_pirc_auth {
    internal;
    # Device tokens: no identity, the gateway checks the token.
    if ($http_authorization ~* "^bearer\s+pirc_dev_") { return 200; }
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
    auth_request_set $pirc_user $upstream_http_remote_user;   # Authelia's Remote-User
    proxy_pass http://127.0.0.1:8787;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header x-pirc-user $pirc_user;                  # empty for device tokens
    include /etc/nginx/pirc-proxy-secret.conf;
    proxy_set_header Host $http_host;
    proxy_set_header Origin $http_origin;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_read_timeout 1h;
    client_max_body_size 12m;
  }

  # Pairing: an app with no token.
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

  # Nodes on other machines only.
  location = /node/connect {
    proxy_pass http://127.0.0.1:8787;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header x-pirc-user "";
    proxy_set_header X-Pirc-Proxy-Secret "";
    proxy_read_timeout 1h;
  }

  # The Web app: the web service, which sends the response headers itself.
  location / {
    auth_request /_pirc_auth;
    proxy_pass http://127.0.0.1:8788;
    proxy_http_version 1.1;
    proxy_set_header Host $http_host;
    # It serves files and has no use for your login.
    proxy_set_header Cookie "";
    proxy_set_header Authorization "";
  }
}
```

### Traefik (Authelia forward-auth middleware)

Set `PIRC_IDENTITY_HEADER=remote-user` on the Gateway: it is the header Authelia answers with, and Traefik replaces it on every request it authenticates. Every other router removes it.

Routers on the same host, ordered by priority. What the notes under [the Traefik example](reverse-proxy.md#traefik-authelia-forward-auth-middleware) say about the identity header, Traefik v2 and entry-point middlewares holds here too.

```yaml
http:
  routers:
    pirc-node: # nodes on other machines only; no auth middleware, identity header removed
      rule: Host(`pirc.example.ts.net`) && Path(`/node/connect`)
      priority: 300
      service: pirc-gateway
      middlewares: [pirc-strip-identity]
    pirc-pair-request: # an app with no token; no auth middleware
      rule: Host(`pirc.example.ts.net`) && Method(`POST`) && Path(`/api/pairing/requests`)
      priority: 250
      service: pirc-gateway
      middlewares: [pirc-pair-request-limit, pirc-pair-body, pirc-pair-headers, pirc-proxy-secret]
    pirc-pair-claim:
      rule: Host(`pirc.example.ts.net`) && Method(`POST`) && PathRegexp(`^/api/pairing/requests/[A-Za-z0-9_-]{32}/claim$`)
      priority: 250
      service: pirc-gateway
      middlewares: [pirc-pair-claim-limit, pirc-pair-body, pirc-pair-headers, pirc-proxy-secret]
    pirc-device: # phones and Macs; no auth middleware, identity header removed
      rule: Host(`pirc.example.ts.net`) && PathPrefix(`/api/`) && HeaderRegexp(`Authorization`, `(?i)^bearer\s+pirc_dev_`)
      priority: 200
      service: pirc-gateway
      middlewares: [pirc-strip-identity, pirc-proxy-secret]
    pirc-api: # browsers
      rule: Host(`pirc.example.ts.net`) && PathPrefix(`/api/`)
      priority: 100
      service: pirc-gateway
      middlewares: [authelia, pirc-proxy-secret]
    pirc-web: # the Web app, sandbox.html included: the web service sends the headers
      rule: Host(`pirc.example.ts.net`)
      priority: 50
      service: pirc-web
      middlewares: [authelia]
  middlewares:
    authelia:
      forwardAuth:
        address: http://127.0.0.1:9091/api/authz/forward-auth
        trustForwardHeader: true
        authResponseHeaders: [Remote-User] # replaces what the client sent
    pirc-strip-identity:
      headers:
        customRequestHeaders:
          Remote-User: '' # an empty value removes the header
    pirc-proxy-secret: # in a file only Traefik can read
      headers:
        customRequestHeaders:
          X-Pirc-Proxy-Secret: '<secret>'
    pirc-pair-headers: # nothing of the client's identity or login
      headers:
        customRequestHeaders:
          Remote-User: ''
          X-Pirc-Management: ''
          Cookie: ''
    pirc-pair-body:
      buffering:
        maxRequestBodyBytes: 4096
    pirc-pair-request-limit:
      rateLimit: { average: 1, period: 5m, burst: 6 }
    pirc-pair-claim-limit:
      rateLimit: { average: 10, period: 1s, burst: 21 }
  services:
    pirc-gateway:
      loadBalancer:
        servers: [{ url: 'http://127.0.0.1:8787' }]
    pirc-web:
      loadBalancer:
        servers: [{ url: 'http://127.0.0.1:8788' }]
```

### Checking

From the host, acting as the proxy:

```sh
curl -H 'Host: <PIRC_ALLOWED_HOSTS>' -H 'x-pirc-user: <a user>' \
  -H "x-pirc-proxy-secret: $(cat secrets/proxy_secret)" http://127.0.0.1:8787/api/health
curl -sI http://127.0.0.1:8788/
```

The first answer lists `"nodes":1` once the chat node is linked; without the secret it is `401`. The second is `200` with the security headers. Then run the checks of [Verifying](reverse-proxy.md#verifying) through the proxy.

There is no Compose health check yet: `/api/health` answers only the proxy.

## Settings and models

- Gateway settings: `gateway.env` ([Gateway](gateway.md)); chat node settings: `chat.env` ([Node](node.md)). `compose.yaml` sets the node ID (`chat`), the Gateway URL, the trusted proxy and the secret files. Recreate the service after a change: `docker compose up -d`.
- Model backends: add them in **Settings → AI → Model providers and default model**. For a `models.json`, mount it read-only into the Gateway and set `PIRC_MODELS_FILE` (both lines are in `compose.yaml`, commented), and give API keys as files (`apiKeyFile`) or another Compose secret.
- `EXA_API_KEY` (web search): add a Compose secret for the Gateway and set `EXA_API_KEY_FILE` in `gateway.env`.
- Browser recordings need ffmpeg, which the node image does not have: a recording fails and says so.

## Remote coding nodes

A coding node on another machine connects to the Gateway through your proxy over `wss://`, as with any install. Add its token to `secrets/node_tokens.json` (`{"chat": "…", "<node-id>": "<token>"}`) and recreate the Gateway. See [Node](node.md).

## State and backups

The state is in two named volumes, `pirc_gateway` and `pirc_chat`; the Web service has none. The updater backs them up before each update and keeps the last three snapshots in `pirc_updater` ([Updating](#updating)); those are for rolling back an update, not a backup of the host. Back the volumes up as described in [Backup and recovery](backup-and-recovery.md), with the containers stopped or through the SQLite backup API. Keep `secrets/`, `gateway.env` and `chat.env` with them. `docker compose down` keeps the volumes; `down -v` deletes them. The volumes of the Gateway and the chat node also hold their [log files](#logs).

## Logs

pirc's lines are in two places:

| Log                                                        | Holds                                                           | Size at most                           | Stays when the container is recreated |
| ---------------------------------------------------------- | --------------------------------------------------------------- | -------------------------------------- | ------------------------------------- |
| Container log (`docker compose logs`)                      | what a service writes to its output, every service              | five files of 10 MB for each container | no                                    |
| Log files (`gateway.jsonl`, `node.jsonl`, `updater.jsonl`) | the Gateway's, the chat node's and the updater's lines, as JSON | five files of 10 MiB for each of them  | yes                                   |

A container log goes with its container, and an update, a rollback, an `up` after a changed setting and `docker compose down` all recreate or remove containers. To follow a problem across an update, read the log files. If a service stops as soon as it starts, read its container log too.

The log files are in `logs/` in the service's state volume, which `compose.yaml` names in `PIRC_LOG_DIR`: `/var/lib/pirc/gateway/logs/` in `gateway`, `/var/lib/pirc/chat/logs/` in `chat` and `/var/lib/pirc/updater/logs/` in `updater`. The directory is `0700` and the files are `0600`, owned by the service's user. Each service sees only its own, and the chat node's are inside its state directory, which is closed to agents. The updater's backup does not include them, so a rollback leaves them as they are. `docker compose down -v` deletes them with the state, and a backup or restore of a whole volume ([Backup and recovery](backup-and-recovery.md)) includes them.

### Reading and copying them

From the install directory:

```sh
docker compose logs --timestamps gateway chat
docker compose exec gateway tail -n 200 /var/lib/pirc/gateway/logs/gateway.jsonl
docker compose exec chat tail -n 200 /var/lib/pirc/chat/logs/node.jsonl
docker compose exec updater tail -n 200 /var/lib/pirc/updater/logs/updater.jsonl
```

Older lines are in the other files of the same directory. To copy everything out:

```sh
out="$HOME/pirc-logs-$(date +%Y%m%d-%H%M%S)"
mkdir -m 0700 "$out"
docker compose cp gateway:/var/lib/pirc/gateway/logs "$out/gateway"
docker compose cp chat:/var/lib/pirc/chat/logs "$out/chat"
docker compose cp updater:/var/lib/pirc/updater/logs "$out/updater"
docker compose cp updater:/var/lib/pirc/updater/journal "$out/updater-journal"
docker compose logs --no-color --timestamps > "$out/containers.log"
```

`cp` also works on a stopped container, where `exec` does not. Read what you copied before you share it.

### Deleting them

Do this when pirc is idle, since replies in progress end:

```sh
docker compose exec gateway rm -rf /var/lib/pirc/gateway/logs
docker compose exec chat rm -rf /var/lib/pirc/chat/logs
docker compose exec updater rm -rf /var/lib/pirc/updater/logs
docker compose up -d --force-recreate gateway chat web updater
```

The first three commands delete the log files. The last one empties the container logs, and the services make their log directories again. Leave out `web` if the install has no Web service.

### The updater and the Web app

- **`updater`:** its container log goes when the updater is recreated, which includes [its own update](#the-updater-itself) after a plan; the container that does that update is removed with its log. What stays is in the volume `pirc_updater` (copied out above): `updater.jsonl`, which has the lines of a run by hand and of that update too, and the journal: for each plan, every state with its time and, for a failure, the reason.
- **`web`:** it writes no log file. nginx keeps no access log (your proxy logs the requests) and writes warnings and errors to its output. An error line about a request names the address it came from and the request line.

To keep the container logs too, on a host with systemd's journal, give the service this in place of `logging: *logging`:

```yaml
logging:
  driver: journald
```

Docker then writes that service's lines to the host's journal, which keeps them after the container is gone, within the journal's own limits. For the updater, including its own update: `journalctl CONTAINER_NAME=pirc-updater-1 CONTAINER_NAME=pirc-updater-swap`.

### An install made before these settings

The updater never changes `compose.yaml`: an install keeps working and updating without these settings, with container logs that grow without a limit and no log files. To add them, take the release's `compose.yaml` and carry over what you changed in yours, or add these lines to yours and keep everything else:

```yaml
x-logging: &logging
  driver: json-file
  options:
    max-size: 10m
    max-file: '5'

services:
  net:
    logging: *logging
  gateway:
    logging: *logging
    environment:
      PIRC_LOG_DIR: /var/lib/pirc/gateway/logs
  chat:
    logging: *logging
    environment:
      PIRC_LOG_DIR: /var/lib/pirc/chat/logs
  web: # only if the install has the Web service
    logging: *logging
  updater:
    logging: *logging
    environment:
      PIRC_LOG_DIR: /var/lib/pirc/updater/logs
```

Applying them recreates the containers, so save the current logs first:

```sh
docker compose logs --no-color --timestamps > "$HOME/pirc-before.log"
docker compose up -d
```

A version of pirc from before the log files ignores `PIRC_LOG_DIR`; the files appear once the install runs a version that writes them.

## Updating

An install made before the updater existed has two lines in `pirc-images.env`. Add `PIRC_UPDATER_IMAGE=ghcr.io/mozufu/pirc-updater@sha256:…` with the digest from the release's `pirc-release.json` (as in `pirc-images.env.example`), before using the new `compose.yaml`: without it every `docker compose` command, `up` included, stops with `set in pirc-images.env`. The current `compose.yaml` also has the `web` service, which needs a line of its own ([Adding the Web app](#adding-the-web-app-to-an-install-made-before-it)).

Run the updater from the install directory, as a user who may use Docker:

```sh
docker compose run --rm updater compose status
docker compose run --rm updater compose update <version>
```

Before it changes anything, the updater checks the release on GitHub itself and takes nothing from the Gateway:

- the release is in the release index and not withdrawn;
- GitHub reports it as immutable;
- its `pirc-release.json` matches GitHub's digest and the index entry;
- it is newer than what runs;
- a pre-release needs `--prereleases` (P52);
- inside the waiting period (48 hours after publishing, 24 for a security fix) it needs `--now` and says how long ago the release was published (P54). A release is a security fix for this install when it fixes an active `security` advisory for the Gateway, the chat node or coding nodes, whether or not one is connected, and, only for an install with the Web service, for the Web app (`app-web`). The App counts the same. A fix for the Android or macOS app alone waits 48 hours.

It then pulls the Gateway, Node and Web images by the digests in that file and checks their version. For an install with the Web service it refuses a release that lists no `pirc-web` image; for one without, it leaves that image alone. It backs up the state of `gateway` and `chat` (below), then writes the new images into `pirc-images.env` and keeps the old file as `pirc-images.env.previous`. It recreates `gateway`, then `chat`, then `web`, each alone, the same as `docker compose up -d --no-deps <service>`. Each must keep running its new image for 30 seconds (`--settle`). If one does not, the updater puts the old images back, stops `gateway` and `chat`, restores their state from the backup, and recreates every service it replaced. `compose rollback` returns to the images in `pirc-images.env.previous`; it backs up first too, but it does not restore an older backup, so what was written since the update is kept.

**The backup.** The updater mounts the volumes `pirc_gateway` and `pirc_chat` at the paths the services use. Before each update or rollback it copies the Gateway's database and state files (`backends/settings.json`, `vapid.json`, `local-node-token`, `agent-preferences.json`) and the chat node's database and workspace memory, through the SQLite backup API, into a snapshot in the volume `pirc_updater` (`snapshots/<plan ID>/`). The chat node's transcripts and uploads are copied only when the release says its migration rewrites them. It reads the snapshot back and checks every file before it swaps anything; a backup that fails ends the plan with nothing changed. The last three snapshots are kept. A snapshot holds secrets: it stays in that volume, which only the updater mounts. The services must keep their state in their volumes (the default): the updater refuses a `PIRC_DATABASE_PATH` or another state path that is not a name directly in the service's volume, and a link where the state is, since the services own their volumes and the updater runs as root. If a backup cannot be taken, or a rollback cannot restore one, `--no-backup` (for `compose update` and `compose rollback`) skips the backup and, for an unfinished plan the run finds, puts back only the images; a service that migrated its database may then not start on the old images. A run by hand does not drain, so if it rolls back, what the services wrote during the update is lost; an update approved in the App drains first ([In the App](#in-the-app)).

Each update or rollback is a plan with its own ID, recorded step by step in the updater's journal, in the volume `pirc_updater`, which only the updater mounts. If the updater is stopped part-way, for example by a reboot, the next update or rollback finds the plan and finishes it first:

- **before anything was swapped**, the plan is aborted;
- **after the services came up**, it is done;
- **while backing up**, the plan is aborted and nothing was changed;
- **in between**, the old images, `pirc-images.env.previous` and the state from the plan's snapshot are put back (a snapshot that is gone or damaged stops this; see `--no-backup` below).

That run then stops and says so; run the command again. `compose status` shows the last plan and its state. Keep the volume: `docker compose down -v` deletes it.

What it does not do yet (step 6):

- **A run by hand does not drain:** replies in progress, side-panel terminals and browsers end when their service restarts. Update when pirc is idle, or approve the update through the Gateway, which drains first.
- **No coordination with remote nodes:** update them yourself ([Upgrades](upgrades.md)).
- **No health check beyond running:** a service that keeps running its new image for 30 seconds counts as healthy.

An update run by hand is your consent to the update. An update you approve through the Gateway is run by the updater's service (below).

The updater holds the Docker socket, which with rootful Docker is root on the host (P46). It sees your install directory at the same path as on the host (`${PWD}` in `compose.yaml`), so run it from that directory; it refuses to work from anywhere else. With rootless Docker, set `DOCKER_SOCKET` to your socket. It writes only `pirc-images.env` (keeping its owner and mode), `pirc-images.env.previous` and its lock file `pirc-updater.lock` in the install directory, writes into the volumes `pirc_gateway` and `pirc_chat` only to restore a backup (what it writes there belongs to the services' user, 10001), and changes only the services `gateway`, `chat` and `web` of this project, and only to images named `ghcr.io/mozufu/pirc-gateway`, `ghcr.io/mozufu/pirc-node` and `ghcr.io/mozufu/pirc-web`. A plan never changes the updater's own image line; once a plan is done, the running updater replaces itself ([The updater itself](#the-updater-itself)).

### Adding the Web app to an install made before it

The updater keeps an install without the Web service working: it updates `gateway` and `chat` as before and never adds a service. To add it:

1. Update the install to a release that lists a `pirc-web` image, and check that the updater is that release's too: `PIRC_UPDATER_IMAGE` in `pirc-images.env` is the `pirc-updater` digest of its `pirc-release.json` (an older updater refuses a file with a Web line).
2. Take that release's `compose.yaml`, and carry over what you changed in yours. Its `gateway` service passes `PIRC_WEB_IMAGE` on, which is how the Gateway knows the install serves the Web app.
3. Add `PIRC_WEB_IMAGE=ghcr.io/mozufu/pirc-web@sha256:…` to `pirc-images.env`, with the digest of the release the install runs: the updater refuses to work on a Web app of another version.
4. `docker compose up -d`.
5. Point your proxy's `/` at `127.0.0.1:8788` ([Reverse proxy](#reverse-proxy)) instead of files you served yourself.

Until the next update, `compose rollback` is refused: `pirc-images.env.previous` names no Web image. Add the line to it with the Web image of the release it holds; if that release has none, take the `web` service and its line out of the install first.

To do without the Web service, delete `web` and its network from `compose.yaml` and have no `PIRC_WEB_IMAGE` line. The two must agree: the updater refuses an install where only one of them names the service.

### The control socket

The `updater` service runs `pirc-updater compose serve` (plans/updates.md step 6a). It has no network listener: it answers only on a Unix socket, `/run/pirc-updater/updater.sock`, in the volume `pirc_updater-socket`. Only `gateway` (read-only) and `updater` mount that volume; the chat node does not. The socket belongs to the Gateway's user (10001) with mode `0600`; the chat node runs as the same user, so what keeps it out is that it does not mount the volume. It is a file, not an abstract socket, because the chat node shares the Gateway's network namespace. The Gateway finds it through `PIRC_UPDATER_SOCKET`, which `compose.yaml` sets.

On the socket the Gateway can only:

- ask for the plan in progress and the last one;
- ask the updater to prepare an update to a version. The updater checks that release on GitHub itself, as above, and pulls its images by digest. The plan is then `ready`. Nothing is stopped or changed while preparing. Pre-releases follow the Gateway's **Also offer pre-releases** setting;
- pass on your consent, after the Gateway has spent a management grant you approved in the browser for that plan's digest. The updater takes it once, only for a `ready` plan it prepared itself with the same digest. **Update when idle** is refused while the release is in its waiting period; there only **Update now** is possible;
- tell the updater that pirc is idle, or that it has drained (below);
- cancel a plan that has not started backing up;
- renew the last plan when it expired before it started: the updater reads the release on GitHub again, checks that the images it pulled are still on the host, and makes the same plan `ready` again, with the same ID and digest. Nothing is downloaded. You then approve it as a new plan. A plan that expired more than a day ago, or was cancelled, is prepared again instead.

A `ready` plan that is not approved within 20 minutes expires. An approved plan must start draining before its deadline, or it expires: 15 minutes for **Update now**, or the time you chose for **Update when idle** (24 hours unless you choose, at most 7 days).

**The drain.** With **Update now** the updater starts at once; with **Update when idle** it waits until the Gateway reports that nothing has run for a few seconds. It first reads the release on GitHub again: a release that was withdrawn or changed since the plan was prepared ends the plan. The plan is then `draining`, and the Gateway puts up its drain fence: it starts no run until the plan ends. A message you send is refused with `409 update_draining` (the App keeps it in the composer and sends it once after the update; a first message of a new work you send again yourself), a first message stays unsent, and pot wakes and schedules wait; a schedule that falls due during the update runs when it is over. A Stop always goes through. The Gateway waits until no run is in progress (a run waiting for your answer counts as done: the restart ends the question; for 5 minutes after a node's link dropped during a run, that run counts as going on) and tells the updater. If that takes more than 10 minutes, the plan is cancelled, or after the extra time you chose. With **stop at the next tool boundary**, the Gateway then asks each run to stop once its running tool call ends (the calls after it are not run, and the agent is not asked for more); if runs still go on 5 minutes later, the plan is cancelled. The fence is kept in the Gateway's database, so a Gateway restarted during the update starts fenced; it stays up while the updater cannot be reached.

**Applying it.** Once the Gateway has drained, the plan is `backing_up`. You can still cancel until the swap starts. The updater's service backs up, swaps and recreates the services as a run by hand does (above). The new Gateway starts behind the fence, which it lifts when the plan is `done`; then the waiting wakes and schedules run. If a service does not come up, the old images and the state from before the update are put back, and the old Gateway, restored behind its fence, lifts it when the plan is `rolled_back`. If the updater's service stops while backing up, the plan is aborted with nothing changed; while swapping, it is rolled back when the service starts again; after the commit, the plan is finished then.

**If the drain stays**, check the updater container's logs, restore the service and check the shared control socket. Restarting the Gateway alone keeps the fence. See [If the drain stays](upgrades.md#native-installs-the-updater) before retiring an updater.

Only one plan exists at a time. A run by hand ends a plan that was prepared through the Gateway and has not started; that run then stops and says so, so run it again. If the updater restarts, a plan it was preparing or backing up is aborted, one it was swapping is rolled back, an **Update now** plan starts draining again, and a plan that waits or drains keeps doing so until its deadline.

An install made before the backup existed: take the new `compose.yaml`, which mounts `pirc_gateway` and `pirc_chat` into the updater, and run `docker compose up -d updater`. Without those mounts the updater refuses to update and says so.

An install made before the control socket existed: the new `compose.yaml` starts the updater with `docker compose up -d`. Its `PIRC_UPDATER_IMAGE` must be one with the control socket (the first release that ships images has it); an older updater image exits at once and restarts. Run that from the install directory, as for the updater.

### In the App

**Settings → About and updates** lists the advisories that apply to this install. With the Web service that includes those for the Web app it serves, also on a phone or a desktop app (**Affects the Web app**), and the Gateway's waiting period counts them as the updater does. The Gateway learns of the service from `PIRC_WEB_IMAGE`, which `compose.yaml` passes to it from `pirc-images.env`: if you keep a `compose.yaml` of your own, keep that line of the `gateway` service with the `web` service. Without the line the App shows 48 hours for a security fix of the Web app alone, while the plan the updater prepares carries 24.

On a paired phone or desktop app, **Settings → About and updates → Install an update** shows the newest release the Gateway offers and **Prepare the update to …**. The updater prepares the plan (above); then **Review and approve** opens the update sheet:

- **What you approve** is the summary the Gateway wrote from the plan, as plain text, with the first 16 characters of the plan's digest.
- Inside the release's waiting period the sheet says how many hours ago the release was published and how many hours it waits (48, or 24 for a security fix), offers only **Update now**, and asks once more before the browser approval.
- **Update when idle** gives up after 6 hours, 24 hours (the default), 3 days or 7 days.
- If runs take longer than 10 minutes to finish: **Cancel the update** (the default), **Wait longer** (15 to 120 more minutes), or **Stop them at the next tool step**.
- **Approve in a browser** shows an address to open where you are signed in. The browser shows the same summary and digest. Once you approve there, the app claims the grant for that digest and passes your choice on at once; it never uses the grant for anything else. **Not now** cancels the plan.

While the Gateway drains, the Chat and Work tabs show a banner. The app retries a held reply once after the update unless you edit or cancel it. Send the first message of a new work again yourself. When a plan expired before it started, About and updates offers **Approve the update to … again**, which renews it (above) without downloading it again.

The Web app can prepare an update too. It approves one itself, after asking you to confirm, only while you have no paired device; with one, approve on it (P37).

### The updater itself

A plan never replaces the updater: it keeps `PIRC_UPDATER_IMAGE`. When it prepares a plan, the updater notes the `pirc-updater` image that the release lists, checked on GitHub with the others. Once the plan is done, it pulls that image by digest and starts a one-off container of the `updater` service from it, named `pirc-updater-swap` (`docker compose run --detach --rm`). That container takes the install lock and reads the journal (an updater must read what the previous one wrote). It writes the new `PIRC_UPDATER_IMAGE` into `pirc-images.env` and recreates `updater`. If the new updater does not answer on the control socket within 60 seconds, it writes the previous image back and recreates `updater` again. `pirc-images.env.previous` is not touched. A failed try is not repeated for the same image, and neither is a try whose helper did not start; the updater log (`docker compose logs updater`) says what happened. To try again by hand, from the install directory: `docker compose run --rm updater compose update-updater --to <image>`, with the image the log names.

### Updating without the updater

To update without the updater: do what it does. Put the new digests into `pirc-images.env` (keep the old file) and run `docker compose up -d`. Data is kept across updates from 0.11.0 on ([Upgrades](upgrades.md)).
