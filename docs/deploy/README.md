# Deploying pirc

[All documentation](../README.md) · [User guides](../guides/README.md)

These pages describe how to run pirc outside a development checkout. On a Linux host, start with the [Linux quick start](quickstart-linux.md): one path from a blank host to your first pot, with every setting and check in one place. The other pages each cover one concern; use them as reference.

| Page                                          | Covers                                                                                                            |
| --------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| [Linux quick start](quickstart-linux.md)      | Start here: a blank Debian 12 or Ubuntu 24.04 host to the first pot, with every setting and check in one place    |
| [Topology](topology.md)                       | The processes, who talks to whom, what runs where, and which layouts are supported                                |
| [Gateway](gateway.md)                         | `pirc-gateway`: every environment variable, the state directory, model backends, signals                          |
| [Node](node.md)                               | `pirc-node` / `pirc-node chat`: every environment variable, the agent config directory, workspaces, the chat node |
| [Sandbox and browser](sandbox-and-browser.md) | The per-agent native OS sandbox and the agents' Chromium, per node                                                |
| [Reverse proxy](reverse-proxy.md)             | Forward auth, the routes that bypass it, static web serving, nginx and Traefik examples                           |
| [Secrets](secrets.md)                         | Which secrets exist, where each one lives, how to generate and rotate them                                        |
| [NixOS](nixos.md)                             | The `services.pirc` module: options, accounts, remote nodes, upgrading                                            |
| [Docker Compose](docker.md)                   | The Gateway, the chat node and the Web app on Docker Compose, for a Linux host                                    |
| [macOS app](macos-app.md)                     | The client on a Mac: verify the download, first start, pairing, updates and removal                               |
| [macOS node](macos-node.md)                   | A launchd node on a Mac, with or without Nix                                                                      |
| [Upgrades](upgrades.md)                       | The 0.11.0 fresh start, upgrade order and the node protocol, downgrade, the TLS trust update                      |
| [Backup and recovery](backup-and-recovery.md) | What to back up per process, restore, crash semantics, manual database surgery                                    |
| [Troubleshooting](troubleshooting.md)         | Symptoms, their causes and the commands that confirm them                                                         |

## Requirements

- The two native executables: `pirc-gateway` and `pirc-node` (chat: `pirc-node chat`). `cargo build --locked --release -p pirc-gateway -p pirc-node` produces them in `target/release/`; Nix packages are `.#pirc-gateway` and `.#pirc-node`. The release archives hold them too, in `bin/`: `pirc-v<version>-linux-x86_64.tar.gz` and `pirc-v<version>-linux-arm64.tar.gz` (built on Debian 12, so they need glibc 2.36 or newer: Debian 12, Ubuntu 24.04 or newer) and `pirc-v<version>-darwin-arm64.tar.gz`. No Bun/Node runtime, srt or Playwright package is shipped. Install git, Linux bubblewrap, Chromium/Chrome and optional ffmpeg. 0.11.0 starts on new state: see the [fresh start](upgrades.md#pirc-0110-fresh-start-from-010x-or-earlier). The Gateway and every node must run the same [node protocol](upgrades.md#upgrade-order-and-the-node-protocol).
- A static web server for the Web client; the gateway does **not** serve it. The bundle is the Flutter Web build of `apps/app`: `share/pirc/web` in the release archives and in the gateway's Nix package (the old Svelte client was deleted; a leftover copy of it is refused by this Gateway with `426`). See [Web bundle](reverse-proxy.md#web-bundle).
- A reverse proxy that performs forward authentication (Authelia or compatible) and terminates TLS.
- A model backend reachable **from the gateway**: a subscription login made in the web UI, or an API-key endpoint from the web UI or `models.json`.
- A private network (VPN, tailnet, LAN). pirc is a single-user tool; see the threat model in the [top-level README](../../README.md#security-model).

### One user

Every identity in `PIRC_ALLOWED_USERS` is treated as **the same person**, for example your phone's and your laptop's logins. pirc keeps sessions, memory and schedules per identity, but it does not isolate them from one another: there are no workspace owners, quotas or per-user limits. Any allowed identity can trust a workspace's project config, link, configure and schedule in any workspace, and every chat's assistant lists every directory workspace. Do not list people you would not give your shell to; give a second person their own gateway and nodes. (Decided 2026-10-16; security audit L5 and I4.)

## Minimum checklist

Before treating a deployment as done:

1. The gateway listens on loopback (or a private interface) and only the proxy reaches it. `PIRC_TRUSTED_PROXIES` names the proxy's exact peer address.
2. `PIRC_ALLOWED_USERS`, `PIRC_ALLOWED_ORIGINS` and `PIRC_ALLOWED_HOSTS` are exact values, not wildcards.
3. Every node has its own random token of at least 32 characters, and the proxy never applies forward auth to `/node/connect` while also stripping the identity header there.
4. No secret is in a world-readable place (Nix store, a committed file, a process listing). See [Secrets](secrets.md).
5. A forged identity header from a non-proxy address is refused (`curl` from another host with `x-pirc-user` set → 401/403).
6. `GET /api/nodes` through the proxy lists every node you expect, online.
7. A session in each workspace can run a trivial prompt (it cannot without a working sandbox; the node log says `agent sandbox ready`).
8. A backup of both state directories has been restored once on a scratch machine ([Backup and recovery](backup-and-recovery.md)).
