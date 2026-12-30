# pirc

![pirc 0.11.0-alpha.2: slimes, a cat, a star and a ghost in the snow under fireworks, beside the pirc mark](docs/images/pirc-0.11.0-alpha.2.webp)

A private, self-hosted workspace for persistent coding-agent sessions and named agents ("pots"). The servers are two native Rust executables, `pirc-gateway` and `pirc-node`. The clients reach the gateway through a forward-authenticated reverse proxy.

> [!WARNING]
> **The next release, pirc 0.11.0, is a breaking rewrite and is not finished.** The rewrite started on 2026-11-24. Until it is released:
>
> - `main` can fail to build or run, and CI can be red between steps.
> - The 0.11.0 cutover does not migrate state from 0.10.x or earlier and does not support old clients. Updates starting from 0.11.0 will keep state.
> - Parts of this repository still describe or contain the old product. The old parts are deleted milestone by milestone.
>
> For a working version, use the last stable release, [`v0.10.0`](CHANGELOG.md#0100---2026-10-25). To try or test the rewrite, use the pre-release [`v0.11.0-alpha.2`](#pirc-0110-alpha2) rather than the tip of `main`, so that a failure points at one known state. The current state and the next steps are in [Open work](plans/README.md) and the [roadmap status table](plans/roadmap.md#status).

## pirc 0.11.0-alpha.2

The second alpha of 0.11.0, for trying the rewrite on your own machines. It has the four tabs, pots and groups, Work sessions, the calendar and updates from the app. It is mostly corrections, area by area. New since `0.11.0-alpha.1`:

- **A new message box.** Pictures and files show as previews, a tap opens a picture on the whole screen, and Send and Stop are one button.
- **Steer or queue.** While a run works, hold **Send** and drag up to choose whether the agent sees the message at once or after its work.
- **Stop ends everything a run started**, and a run that was cut keeps what it had written.
- **Nothing gets lost.** First messages, questions of pots, answers that were cut off and drafts stay until you decide about them.
- **Conversations that stay current** after a lost connection, and long ones that open faster.
- **Updates across several hosts** that finish or go back after an interruption and name each host's state.
- **More of the app in your language**, with better support for input methods, large text and screen readers.

The [changelog](CHANGELOG.md#0110-alpha2---2026-12-30) lists everything.

| To install                                | Use                                                                                                                            |
| ----------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| Servers with Docker on Linux              | [Docker Compose](docs/deploy/docker.md#install), from a checkout of the tag `v0.11.0-alpha.2`                                  |
| Servers without Docker                    | [Linux quick start](docs/deploy/quickstart-linux.md), [macOS node](docs/deploy/macos-node.md) or [NixOS](docs/deploy/nixos.md) |
| Android 10 or later, 64-bit ARM           | `pirc-0.11.0-alpha.2-beta.apk` from the [release](https://github.com/mozufu/pirc/releases/tag/v0.11.0-alpha.2)                 |
| Mac with Apple silicon, macOS 13 or later | `pirc-app-v0.11.0-alpha.2-macos-arm64.zip` from the same release; read [pirc for macOS](docs/deploy/macos-app.md) first        |

Before you install it:

- It is a pre-release: back up first, and expect to start fresh at 0.11.0, which does not take over the state of a pre-release. From `0.11.0-alpha.1`, read the [upgrade notes](CHANGELOG.md#0110-alpha2---2026-12-30) first: every node takes part in this update.
- Antigravity and the new ChatGPT sign-in have not been tried with a real account yet.
- The Mac app is not signed or notarized by Apple.

## What pirc 0.11.0 keeps and what it changes

pirc 0.11.0 keeps these parts:

- the topology: one **gateway**, a **chat node**, and one or more **coding nodes**;
- the built-in agent, its tools, and the native OS sandbox;
- the [security model](#security-model) and its deployment safeguards.

pirc 0.11.0 changes the product that the user sees:

- **One Flutter client for Android, Web and macOS** ([`apps/app`](apps/app/README.md)). It follows design direction E ([design handoff](docs/design/README.md)). It replaced the old Flutter Android client at the M8 cutover. Its Web build is what the release archives and the Nix package ship as the web bundle; the old Svelte web app was deleted on 2026-12-10.
- **Named pots replace the assistant chat.** Each pot is a persistent agent with its own personality, memory, permissions, models and budget. See [pots.md](plans/pots.md).
- **Four tabs.** The Chat tab holds pots and groups of pots. The Work tab holds coding sessions, grouped by project. Activity and Calendar are the other two tabs.
- **New flows only.** First-send is the only way to create a session. The database schemas start from a new baseline in 0.11.0; later schema changes ship forward migrations.
- **Usage ledger.** pirc records token use and cost for each model request, and pots spend from their own budgets. See [usage.md](plans/usage.md).

## How it works

- The **gateway** is the server that clients talk to. It handles authentication, the session index, routing, and model requests. It never runs agents or tools. See [Model backends](docs/guides/model-backends.md).
- The **chat node** (`pirc-node chat`) hosts the pots.
- A **coding node** (`pirc-node`) runs on each machine that has workspaces. It connects out to the gateway. It runs one agent subprocess for each session (JSONL RPC on stdin and stdout), and the shells of the side panel.

On one machine, run the gateway and a node next to each other. For more than one device, each device runs a node, and all nodes connect to one central gateway over a private VPN. See the [gateway and node reference](docs/development/gateway-and-node.md).

## Repository layout

| Path                                              | Contents                                                                   |
| ------------------------------------------------- | -------------------------------------------------------------------------- |
| [`crates/`](crates)                               | Rust gateway, node, agent, model providers, protocol and conformance suite |
| [`apps/app/`](apps/app/README.md)                 | The new Flutter client (Android, Web, macOS)                               |
| [`packages/`](packages)                           | Dart packages of the new client: transport, UI and native rendering        |
| [`plans/`](plans/README.md)                       | Direction, decisions, roadmap and open work for the rewrite                |
| [`docs/`](docs/README.md)                         | Guides, architecture, deployment and design                                |
| [`nix/`](nix/README.md), [`flake.nix`](flake.nix) | Nix packages, development shell and NixOS module                           |

## Security model

### Threat model

pirc is a **single-user, self-hosted tool for a trusted private network**, such as your own VPN or LAN. The operator, the gateway, the paired nodes and their operating-system accounts belong to one trust domain. One user can have many nodes, devices and concurrent sessions.

- Model backend settings and credentials are settings of the whole deployment. pirc is not a multi-tenant service. User allowlists and session ownership do not isolate users who do not trust each other, and pirc has no separate administrator role.
- The protection boundary does not include a compromised gateway or node host, a malicious process that runs as the same OS account, or a hostile node operator. Agents always run in an OS sandbox. The sandbox limits what an agent can read, write and reach, but it does not make a hostile node or account safe. Credentials that are stored only on the gateway are still visible to processes that can read the same files or environment. For this reason, the NixOS module runs the gateway as its own account.
- When nodes and a gateway run as the same account, they register their private directories, so that new sandboxes hide the state of the other daemons. Restart existing sandboxes after new paths are registered. See [same-account isolation](docs/deploy/sandbox-and-browser.md#same-account-nodes-and-gateway).
- Repository content, web pages, model output, provider errors and browser input are untrusted data. A trusted network does not make that content permission to run commands or change settings.
- The security goals are to prevent unintended exposure, unauthorized access, cross-site requests and accidental disclosure of credentials. Authentication, request validation, careful handling of secrets, and limits on resources still apply on a private network. A multi-user or public deployment needs a new review of the threat model.

### Deployment safeguards

The gateway must run behind a trusted reverse proxy that uses an Authelia-style forward-auth flow. The private-network assumption does not turn off these safeguards:

- The gateway accepts identity headers only from proxy IP addresses that are explicitly configured.
- The gateway checks the authenticated user, `Host` and `Origin` against exact allowlists.
- No production default trusts all requests or allows unauthenticated access.
- Each node authenticates to the gateway with its own secret. Nodes only connect out; they listen on no port.
- Native apps authenticate with device tokens. A device token still needs the trusted proxy and an allowed `Host`. Device tokens expire, and you can revoke them; revoke the token of a lost phone at once. Managing devices or model backends also needs a short-lived management grant that you approve in the authenticated web UI. See [device tokens](docs/development/gateway-and-node.md#device-tokens).
- Workspaces are allowlisted. Each agent runs in a native OS sandbox: bubblewrap on Linux, and Seatbelt on macOS, with a filtering proxy. A node on which the sandbox cannot work starts no agents. See [Agent sandbox](docs/guides/agent.md#agent-sandbox).
- The side panel can open interactive shells in a workspace. Shells run as the node's account, like the agent's tools, and need session control. Set `PIRC_TERMINALS=false` on the node to turn them off.
- The agent's browser uses the network access of the node's account and keeps a persistent login profile for each workspace. Taking control of it needs session control. Set `PIRC_BROWSER=false` on the node to turn it off. See [Browser](docs/guides/browser.md).
- Keep the gateway on loopback or on a private interface that only the trusted proxy can reach. Do not expose it through Tailscale Funnel or the public Internet.

## Requirements

- Runtime: `git`; bubblewrap (`bwrap`) on Linux or the system `sandbox-exec` on macOS; Chromium or Chrome, and optionally ffmpeg, for browser features. The servers need no Bun, Node, Deno or V8 runtime.
- A model backend, configured on the gateway: a subscription login (GitHub Copilot, ChatGPT), an API key or custom endpoint, or `models.json`. See [Model backends](docs/guides/model-backends.md).
- A trusted forward-auth reverse proxy.
- Development: Rust **1.98.1** with `clippy` and `rustfmt` (pinned in `rust-toolchain.toml`), and [Bun](https://bun.sh) 1.2 or later for tooling. The Flutter client also needs Flutter and Dart; for Android, the Android SDK and JDK 17. `nix develop` provides the matching versions.

## Development

The servers:

```sh
bun install
# Export the configuration from .env.example. Rust does not load .env files.
# Fill every security allowlist. The gateway, chat node and coding node use separate environments.
bun run dev        # gateway
bun run dev:chat   # chat node, with its own node ID, token and state directory
bun run dev:node   # coding node, with PIRC_DAEMON_URL=ws://127.0.0.1:8787
```

The new Flutter client is in [`apps/app`](apps/app/README.md). Its structure, transport and test rules are in [client.md](plans/client.md). Run Flutter and Dart inside `nix develop`.

Release builds of the servers:

```sh
cargo build --locked --release -p pirc-gateway -p pirc-node
./target/release/pirc-gateway    # client API and routing
./target/release/pirc-node chat  # pots
./target/release/pirc-node       # coding agents and shells on this machine
```

SQLite is bundled. The node embeds QuickJS for programmatic tool calling; this is not a general-purpose JavaScript runtime. OAuth logins run in the gateway process.

## Validation

```sh
bun run check
```

`bun run check` checks product versions, generated assets, formatting, Rust lint and tests, the strict TypeScript check of the tooling in `scripts/` (`bun run typecheck`), and release builds. It ends with the conformance suite (`crates/pirc-conformance`). This suite starts the built `pirc-gateway` and `pirc-node` and compares their HTTP and WebSocket behavior with committed snapshots. The snapshots are from Linux, so the suite is skipped on other platforms. `bun run check:base` is everything before the release build. CI runs it in one job, and the release build, its size budget and the conformance suite in another. After an intended change, run `bun run conformance:record` and review the snapshot diff before you commit it.

During the rewrite, each step runs only fast, targeted checks. Full acceptance runs happen when the owner asks for them. See the [working rules](plans/README.md#working-rules).

Tests with real models are separate, because they need credentials and cost money. The automated suite runs the real agent against a scripted fake OpenAI/Anthropic SSE server.

### Machine resources

Tests use debug builds; the release profile (fat LTO, one codegen unit) is only for packaging. Measured on an Apple Silicon Mac with 10 cores:

| What                                                                   | Disk   | Peak memory | Time                    |
| ---------------------------------------------------------------------- | ------ | ----------- | ----------------------- |
| `cargo test -p pirc-gateway --bin pirc-gateway --no-run`, clean        | 3.4 GB | 2.7 GB      | 66 s                    |
| the same with `-j 1`                                                   | 3.4 GB | 2.5 GB      | 180 s                   |
| the same with `CARGO_PROFILE_DEV_DEBUG=0`                              | 2.0 GB | 2.4 GB      | 54 s                    |
| running the Gateway tests (808)                                        |        | 0.25 GB     | 6 s; 24 s with 1 thread |
| `cargo clippy --workspace --all-targets` plus `cargo test --workspace` | 16 GB  | 3.2 GB      | 354 s for the tests     |

- The memory peak of a build is the one `rustc` that compiles the `pirc-gateway` tests. `-j 1` does not lower it, so a machine with less than 3 GB of free memory needs swap, or prebuilt test binaries from a bigger machine.
- Of the 16 GB, `target/debug/incremental` is 6.4 GB. Deleting it is safe, and `CARGO_INCREMENTAL=0` stops it from growing.
- If `/tmp` or the home disk is small, or the repository is on a slow disk, put the build elsewhere: `export CARGO_TARGET_DIR=/path/with/space/pirc-target`. Everything above is under that directory; `cargo clean` removes it.
- On a small machine, build with `cargo build -j 1`, run `cargo test -- --test-threads=1`, and test one crate (`-p pirc-gateway`) or one filter (`cargo test -p pirc-gateway --bin pirc-gateway pots::tests::gate`) at a time.
- The repository's `.cargo/config.toml` builds the bundled SQLite without its global allocation counter (`SQLITE_DEFAULT_MEMSTATUS=0`). With the counter, every parse and allocation of the parallel tests waits for one mutex: the Gateway tests took 426 s (2503 s of CPU time inside the kernel) instead of 6 s. If tests are slow with a high system time, check that `LIBSQLITE3_FLAGS` is not set to something else in your shell.

## Nix and deployment

[`flake.nix`](flake.nix) and [`nix/`](nix/README.md) provide packages, a development shell and a NixOS module:

```sh
nix develop
nix build .#pirc-gateway
nix build .#pirc-node
```

The NixOS module runs the gateway and, by default, a local node, as two unprivileged service accounts. It can generate an nginx virtual host that uses an Authelia-compatible `auth_request` endpoint. Model providers, agent configuration, secrets, TLS certificates, workspace permissions and host names are explicit inputs, not unsafe defaults.

To install on a Linux host (Debian 12 or Ubuntu 24.04), follow the [Linux quick start](docs/deploy/quickstart-linux.md). The Mac app is a release asset that Apple has not signed or notarized: [pirc for macOS](docs/deploy/macos-app.md) says how to verify it, open it and update it. The [deployment guides](docs/deploy/README.md) cover topology, configuration, the reverse proxy, the NixOS module, macOS launchd nodes, secrets, backups and troubleshooting. To move from 0.10.x or earlier to 0.11.0, back up your state, then start with new state, pair the devices again and log in to the providers again. The packaged web bundle is the Flutter Web build of `apps/app`. The [Web bundle](docs/deploy/reverse-proxy.md#web-bundle) section describes what it contains and how to serve it.

## Documentation

- [Open work](plans/README.md): direction, decisions and the [roadmap](plans/roadmap.md) of the rewrite
- [Documentation index](docs/README.md): [user guides](docs/guides/README.md), [architecture](docs/architecture/README.md), [behavioral contracts](docs/architecture/contracts.md), [deployment](docs/deploy/README.md)
- [Design handoff (direction E)](docs/design/README.md)
- [Changelog](CHANGELOG.md) and [release policy](docs/development/releasing.md)
- [Historical records](docs/development/historical-records.md): plans and designs from before the rewrite

Each milestone updates the pages its changes touch. Some guides may still describe releases before 0.11.0; M14 checks every page against the release.

## License

pirc is licensed under the [GNU Affero General Public License v3](LICENSE).

## Acknowledgements

pirc started as a web client for [Pi](https://github.com/earendil-works/pi). It now runs its own agent loop, tools, sessions and protocol. Its native provider implementations are ports of Pi's [pi-ai](https://github.com/earendil-works/pi/tree/main/packages/ai). The pinned pi-ai package is used only during development, to generate the embedded model catalog. Several built-in features (todo, background tasks, agent teams) are ports of Pi extensions, and session titles follow the title generator of oh-my-pi.
