# Docker Compose

[Deployment guide](README.md)

pirc's Gateway and chat node on Docker Compose, for an always-on **Linux** host. The files are in [`deploy/docker/`](../../deploy/docker/).

**Linux hosts only.** Docker Desktop on macOS and Windows runs containers in a Linux VM, where the agent sandbox depends on a kernel and settings pirc does not control or test. On a Mac, run pirc from the native archive ([macOS node](macos-node.md)). Coding nodes stay native on every system: they need your workspaces and toolchains.

**Docker is a way to install pirc, not a security layer (P36).** The boundary around agents is the agent sandbox (bubblewrap), the same as on a native install. The container settings below exist so that bubblewrap can run inside the container; without them the chat node keeps running but starts no agent.

Not yet part of this install: the Web app and phone pairing on Compose (M11), and the coordinated update of step 6 (drain, backup, consent from the App). Until then the [updater](#updating) is run by hand.

## What runs

| Service   | Image                         | Does                                                                                                                                                    |
| --------- | ----------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `net`     | Debian, pinned                | Holds the network namespace that `gateway` and `chat` share, and publishes the Gateway on `127.0.0.1:8787`. Runs `sleep` as `nobody`; never updated.    |
| `gateway` | `ghcr.io/mozufu/pirc-gateway` | The Gateway. State in the volume `pirc_gateway`.                                                                                                        |
| `chat`    | `ghcr.io/mozufu/pirc-node`    | The chat node (`pirc-node chat`), with bubblewrap, Chromium and fonts. Connects to the Gateway on the shared loopback. State in the volume `pirc_chat`. |
| `updater` | `ghcr.io/mozufu/pirc-updater` | Run by hand to update ([Updating](#updating)); `up` never starts it. The only service with the Docker socket.                                           |

Sharing one network namespace keeps the node link on loopback, where plain `ws://` is allowed, and lets either service be recreated without cutting the link. Agents do not share it: each runs in the sandbox's own network namespace, behind the node's proxy.

The Gateway and Node images run as user 10001 with a read-only root file system, no capabilities and `no-new-privileges`. `HOME` and the state are in the volume (`/var/lib/pirc/gateway`, `/var/lib/pirc/chat`). Images are referenced by digest only, from `pirc-images.env`. The updater runs as root in its container with only the `CHOWN` and `DAC_OVERRIDE` capabilities, to rewrite `pirc-images.env` in your directory and keep its owner.

The chat node also gets (P55, measured in [the Docker spike](../../plans/docker-spike.md)):

- `seccomp-chat.json`: Docker's default seccomp profile plus `clone`, `unshare`, `mount`, `umount2`, `pivot_root` and `chroot`, which bubblewrap and Chromium's sandbox need without `CAP_SYS_ADMIN`;
- an unmasked `/proc` (`systempaths=unconfined`), so the sandbox can mount its own. This is safe only because the container's user is not root and cannot become root;
- the AppArmor profile `pirc-bwrap` where the host has AppArmor ([host step](#host-step-apparmor)). Docker ignores it on a host without AppArmor.

## Requirements

- Linux x86_64 or arm64 with Docker Engine and the Compose plugin (`docker compose`). Measured: rootful Docker on Ubuntu 24.04. Rootless Docker and Podman ran the sandbox in the spike, but this Compose file is not measured on them: their port forwarding changes the address the Gateway sees for your proxy (see [Reverse proxy](#reverse-proxy)).
- A reverse proxy with forward authentication and TLS, on the same host ([Reverse proxy](reverse-proxy.md)).
- The address range `10.247.0.0/29` free for the `pirc` network. If it is taken, change the subnet, its gateway and `PIRC_TRUSTED_PROXIES` in `compose.yaml` together.

## Host step: AppArmor

On a host with AppArmor (Ubuntu, Debian), load the profile before the chat container starts, and make it load at boot:

```sh
sudo install -m 0644 deploy/docker/apparmor-pirc-bwrap /etc/apparmor.d/pirc-bwrap
sudo apparmor_parser -r -W /etc/apparmor.d/pirc-bwrap
```

It is Docker's default profile with `mount`, `pivot_root` and `userns` allowed. On Ubuntu 24.04 as installed, rootful Docker needs it: Ubuntu restricts unprivileged user namespaces (`kernel.apparmor_restrict_unprivileged_userns=1`), and without the profile bubblewrap cannot set up the sandbox. Without the profile loaded, Docker refuses to start the chat container.

## Install

From a checkout of the release tag (or a copy of `deploy/docker/`):

```sh
cd deploy/docker
cp gateway.env.example gateway.env       # then edit: users, origin, host, time zone
cp chat.env.example chat.env             # then edit: the same users, the blocked host
cp pirc-images.env.example pirc-images.env
./init-secrets.sh
```

- In `pirc-images.env`, put the three image digests from the release's `pirc-release.json` (`images`): `ghcr.io/mozufu/pirc-gateway@sha256:…`, `ghcr.io/mozufu/pirc-node@sha256:…` and `ghcr.io/mozufu/pirc-updater@sha256:…`. Never a tag.
- `init-secrets.sh` writes `secrets/node_token`, `secrets/node_tokens.json` (the same token as the Gateway's `PIRC_NODE_TOKENS`) and `secrets/proxy_secret`, once. The directory is `0700`; the files are `0644` so that the containers' user can read them, because Compose mounts them as they are. The Gateway and the node read them through `<NAME>_FILE` ([Secrets in files](secrets.md#secrets-in-files)), and the node closes them to agents.
- `gateway.env`, `chat.env`, `pirc-images.env` and `secrets/` hold your settings and secrets: keep them out of Git (a checkout ignores them).

Start it, always with the image file:

```sh
docker compose --env-file pirc-images.env up -d
```

`--env-file pirc-images.env` is part of every `docker compose` command for this install: without it Compose does not know the images. Check the chat node:

```sh
docker compose --env-file pirc-images.env logs chat | grep 'agent sandbox'
```

`agent sandbox ready` means agents can start. `no agent can start` names the missing setting: the AppArmor profile, or a host that refuses user namespaces.

## Reverse proxy

Point your proxy at `http://127.0.0.1:8787` and configure it as in [Reverse proxy](reverse-proxy.md), with the shared secret from `secrets/proxy_secret` in `x-pirc-proxy-secret`. A connection from the host to the published port reaches the Gateway from the `pirc` network's gateway address, `10.247.0.1`, which `compose.yaml` sets as `PIRC_TRUSTED_PROXIES`. Every process on the host can connect from that address too, so the proxy secret is required.

Check from the host, acting as the proxy:

```sh
curl -H 'Host: <PIRC_ALLOWED_HOSTS>' -H 'x-pirc-user: <a user>' \
  -H "x-pirc-proxy-secret: $(cat secrets/proxy_secret)" http://127.0.0.1:8787/api/health
```

The answer lists `"nodes":1` once the chat node is linked. Without the secret it is `401`.

There is no Compose health check yet: `/api/health` answers only the proxy.

## Settings and models

- Gateway settings: `gateway.env` ([Gateway](gateway.md)); chat node settings: `chat.env` ([Node](node.md)). `compose.yaml` sets the node ID (`chat`), the Gateway URL, the trusted proxy and the secret files. Recreate the service after a change: `docker compose --env-file pirc-images.env up -d`.
- Model backends: add them in **Settings → AI → Model providers and default model**. For a `models.json`, mount it read-only into the Gateway and set `PIRC_MODELS_FILE` (both lines are in `compose.yaml`, commented), and give API keys as files (`apiKeyFile`) or another Compose secret.
- `EXA_API_KEY` (web search): add a Compose secret for the Gateway and set `EXA_API_KEY_FILE` in `gateway.env`.
- Browser recordings need ffmpeg, which the node image does not have: a recording fails and says so.

## Remote coding nodes

A coding node on another machine connects to the Gateway through your proxy over `wss://`, as with any install. Add its token to `secrets/node_tokens.json` (`{"chat": "…", "<node-id>": "<token>"}`) and recreate the Gateway. See [Node](node.md).

## State and backups

The state is in two named volumes, `pirc_gateway` and `pirc_chat`. Back them up as described in [Backup and recovery](backup-and-recovery.md), with the containers stopped or through the SQLite backup API. Keep `secrets/`, `gateway.env` and `chat.env` with them. `docker compose down` keeps the volumes; `down -v` deletes them.

## Updating

An install made before the updater existed has two lines in `pirc-images.env`. Add the third, `PIRC_UPDATER_IMAGE=ghcr.io/mozufu/pirc-updater@sha256:…` with the digest from the release's `pirc-release.json` (as in `pirc-images.env.example`), before using the new `compose.yaml`: without it every `docker compose` command, `up` included, stops with `set in pirc-images.env`.

Run the updater from the install directory, as a user who may use Docker:

```sh
docker compose --env-file pirc-images.env run --rm updater compose status
docker compose --env-file pirc-images.env run --rm updater compose update <version>
```

Before it changes anything, the updater checks the release on GitHub itself and takes nothing from the Gateway:

- the release is in the release index and not withdrawn;
- GitHub reports it as immutable;
- its `pirc-release.json` matches GitHub's digest and the index entry;
- it is newer than what runs;
- a pre-release needs `--prereleases` (P52);
- inside the waiting period (48 hours after publishing, 24 for a security fix) it needs `--now` and says how long ago the release was published (P54).

It then pulls the Gateway and Node images by the digests in that file and checks their version. It writes them into `pirc-images.env` and keeps the old file as `pirc-images.env.previous`. It recreates `gateway`, then `chat`, each alone, the same as `docker compose --env-file pirc-images.env up -d --no-deps <service>`. Each must keep running its new image for 30 seconds (`--settle`). If one does not, the updater puts the old images back and recreates both again. `compose rollback` returns to the images in `pirc-images.env.previous`.

Each update or rollback is a plan with its own ID, recorded step by step in the updater's journal, in the volume `pirc_updater`, which only the updater mounts. If the updater is stopped part-way, for example by a reboot, the next update or rollback finds the plan and finishes it first:

- **before anything was swapped**, the plan is aborted;
- **after the services came up**, it is done;
- **in between**, the old images and `pirc-images.env.previous` are put back.

That run then stops and says so; run the command again. `compose status` shows the last plan and its state. Keep the volume: `docker compose down -v` deletes it.

What it does not do yet (step 6):

- **No drain:** replies in progress, side-panel terminals and browsers end when their service restarts. Update when pirc is idle.
- **No backup:** back up first ([State and backups](#state-and-backups)). A Gateway or Node that has migrated its database refuses to start on an older version. A return to the old images after a migration then fails and says so. Restore the backup for that.
- **No coordination with remote nodes:** update them yourself ([Upgrades](upgrades.md)).
- It is never started by the Gateway or the App, and it has no listener. Running it is your consent to the update.

The updater holds the Docker socket, which with rootful Docker is root on the host (P46). It sees your install directory at the same path as on the host (`${PWD}` in `compose.yaml`), so run it from that directory; it refuses to work from anywhere else. With rootless Docker, set `DOCKER_SOCKET` to your socket. It writes only `pirc-images.env` (keeping its owner and mode), `pirc-images.env.previous` and its lock file `pirc-updater.lock` in the install directory, and changes only the services `gateway` and `chat` of this project, and only to images named `ghcr.io/mozufu/pirc-gateway` and `ghcr.io/mozufu/pirc-node`. It never changes its own image line: to update the updater, put the new `pirc-updater` digest from `pirc-release.json` into `pirc-images.env` yourself.

To update without the updater: do what it does. Put the new digests into `pirc-images.env` (keep the old file) and run `docker compose --env-file pirc-images.env up -d`. Data is kept across updates from 0.11.0 on ([Upgrades](upgrades.md)).
