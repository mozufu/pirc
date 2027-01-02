# Sandbox and browser (per node)

Both are node-side concerns: the node starts every agent inside an OS sandbox, and refuses to start one when it cannot; it also hands its agents a Chromium it owns. Neither involves the gateway.

## The native agent sandbox

Each `pirc-node agent` process (for either role) runs under the native sandbox: Seatbelt on macOS, bubblewrap on Linux, with a filtering HTTP/SOCKS5 network proxy on both. The filesystem algorithm was ported from srt 0.0.78 with additional protections. The Linux agent sandbox's seccomp filter only refuses vsock sockets (outside every network namespace: on WSL 2 the Windows host listens there) and io_uring (whose rings make sockets no filter sees), and kills 32-bit x86 programs, whose system calls it cannot check; Unix sockets are filtered by hiding their files (below). The separate PTC guest does use a seccomp allowlist and resource limits. Everything the agent starts (tools, `bash`, `ptc` scripts, hooks, teammates, subagents) is inside. A `ptc` script's interpreter process gets an empty environment and talks only to its agent. Side-panel terminals are inside only on the isolated-work path ([below](#side-panel-terminals)). The node closes every file descriptor it was started with besides stdin, stdout and stderr (a terminal's PTY left open by whatever launched it would otherwise reach the agent, and a command written to it runs outside the sandbox), and the in-sandbox bridge closes any other one again before it runs the agent.

### Side-panel terminals

The node opens a new side-panel terminal on one of two paths, which the request names (`executionPath`). A request that names neither is refused.

- **Isolated work** (`isolated_work`, what the app opens): the shell runs inside the native sandbox, with the session's policy and network list. The request carries a stable request id, so a retry never starts a second shell. Where the node's sandbox backend cannot run it, the terminal is refused; the node never starts an unsandboxed shell in its place.
- **Host management** (`host_management`): a login shell outside the sandbox, with the node account's rights. The node first answers with a review of exactly this terminal (workspace, directory, shell, size and a warning). The shell starts only after the user confirms that review, and each confirmed review starts one terminal. Detached jobs it starts can outlive the terminal.

Agents cannot reach the input or output of either kind.

### Standalone Work sees only its folder

Work in a project can read most of the host except credentials and pirc's own state. Standalone Work (a conversation without a project) is narrower. It can read and write its own folder, and what you add to the conversation with **Add a folder**, also when the agent asked for it. An added folder opens with the next message. Besides that it can read:

- **The system's programs and libraries**: `/bin`, `/sbin`, `/usr`, `/lib*`, `/opt`, `/etc`, `/nix`, `/gnu`, `/snap` and the like; on macOS `/System`, `/Library`, `/Applications` and `/private`. Of `/var` only what programs need (`cache`, `db`, `lib`, `run`, `tmp` and a few more), not the data of services. Folders on the node's `PATH` outside the home folder are open too.
- **Temporary folders**, such as `/tmp`.
- **These developer tools in the home folder**, where they exist. What you changed there yourself is not on the list: add the folder to the conversation.

| For              | Folders and files                                                                                                                                                                                |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Own programs     | `bin`, `.local/bin`, `.local/lib`, `.asdf`, `.local/share/mise`, `.linuxbrew`, `.nix-profile`, `.local/state/nix`                                                                                |
| Git              | `.gitconfig`, `.config/git/config`, `.config/git/ignore`, `.config/git/attributes`                                                                                                               |
| Rust             | `.cargo`, `.rustup`                                                                                                                                                                              |
| JavaScript       | `.bun`, `.deno`, `.fnm`, `.local/share/fnm`, `.local/share/pnpm`, `Library/pnpm`, `.npm`, `.nvm`, `.volta`                                                                                       |
| Python           | `.pyenv`, `.local/share/pipx`, `.local/share/uv`, `.cache/pip`, `.cache/uv`, `Library/Python`, `Library/Caches/pip`, `Library/Caches/uv`                                                         |
| Go               | `go`, `.cache/go-build`, `Library/Caches/go-build`                                                                                                                                               |
| Java and Android | `.gradle/caches`, `.gradle/jdks`, `.gradle/native`, `.gradle/wrapper`, `.m2/repository`, `.m2/wrapper`, `.sdkman`, `Android/Sdk`, `Library/Android/sdk`                                          |
| Others           | `.dotnet`, `.nuget/packages`, `.elan`, `.gem/ruby`, `.rbenv`, `.ghcup`, `.juliaup`, `.opam`, `.pub-cache/bin`, `.pub-cache/hosted`, `.pub-cache/global_packages`, and the browsers of Playwright |
| Agents           | `.agents/skills`, and the installed Claude Code with its settings and skills, but not its records of other conversations                                                                         |

Credentials inside these folders stay closed (`.cargo/credentials.toml` for example), and settings that often hold a password (Gradle's, Maven's and NuGet's) are left out. A tool folder that is a link to another disk is followed. Everything else is closed: the rest of the home folder, other people's, removable disks, and the folders of other standalone Work. `allowRead` in the `sandbox` settings of the node opens more, for all of them; `allowedPaths` of a project does not apply, as there is no project. A file you attach is readable.

`git`, `python3`, `node` and `cargo` are tested this way on Linux and macOS. The list is `TOOLS` in `crates/pirc-node/src/sandbox/own_folder.rs`.

### Host dependencies

Neither role ships srt, Node or socat. What the host must provide:

| Platform            | Needs                                                                                                                                                                                                                   |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Nix package / NixOS | The node wrapper supplies bubblewrap on Linux; no JS runtime.                                                                                                                                                           |
| Other Linux         | `bubblewrap` from the distribution and unprivileged user namespaces. Ubuntu 23.10 and later restrict them with AppArmor: install [a profile for bubblewrap](#ubuntu-2310-and-later-an-apparmor-profile-for-bubblewrap). |
| macOS               | Nothing: Seatbelt (`sandbox-exec`) is part of macOS.                                                                                                                                                                    |

The sandbox is mandatory and cannot be turned off. The node probes the native backend at start-up (the log says `agent sandbox ready` or why not) and again before starting an agent while the last probe failed. When the native backend cannot sandbox on the host, **no agent starts**: sending a prompt fails with the reason. `PIRC_SANDBOX=off` makes the node refuse to start, and `"enabled"` in the `sandbox` settings is ignored with a warning.

| Variable           | Default        | Meaning                                                                      |
| ------------------ | -------------- | ---------------------------------------------------------------------------- |
| `PIRC_SANDBOX_SRT` | unset (native) | Development-only external srt-compatible stand-in; do not set in production. |

#### Ubuntu 23.10 and later: an AppArmor profile for bubblewrap

You need this only where AppArmor restricts unprivileged user namespaces, which Ubuntu 24.04 does by default (23.10 has it as an option). Check with `sysctl kernel.apparmor_restrict_unprivileged_userns`: `1` means restricted. Without a profile, bubblewrap cannot set up the sandbox for the node's account (an error about a uid map, namespaces or the loopback device), the node logs `agent sandbox unavailable, no agent can start`, and no agent starts. Debian and NixOS do not restrict them and need nothing.

Do not turn the restriction off for the whole system (`kernel.apparmor_restrict_unprivileged_userns=0`) to fix this. That lifts it for every program of every user. The profile below lifts it for bubblewrap only.

1. Find the bubblewrap the node uses: the first `bwrap` on the node's `PATH` (the node log says `agent sandbox ready: bubblewrap: <path>`). The profile must name the real program, with symbolic links resolved: `readlink -f "$(command -v bwrap)"`. On Ubuntu it is `/usr/bin/bwrap`.
2. Write `/etc/apparmor.d/pirc-bwrap-native`. This is the file [`docs/deploy/apparmor/pirc-bwrap-native`](apparmor/pirc-bwrap-native) of the repository, which CI loads under Ubuntu's restriction and runs the native sandbox tests with. Use another path in place of `/usr/bin/bwrap` if step 1 printed one:

   ```text
   # pirc: let bubblewrap, the program of the node's agent sandbox, create user
   # namespaces where AppArmor restricts them (Ubuntu 23.10 and later).
   # Install it as /etc/apparmor.d/pirc-bwrap-native. Use the path that
   # `readlink -f "$(command -v bwrap)"` prints on the node's PATH if it is not
   # /usr/bin/bwrap.
   abi <abi/4.0>,
   include <tunables/global>

   profile pirc-bwrap-native /usr/bin/bwrap flags=(unconfined) {
     userns,

     include if exists <local/pirc-bwrap-native>
   }
   ```

3. Load it: `sudo apparmor_parser -r /etc/apparmor.d/pirc-bwrap-native`. It is loaded again at each boot.
4. Check it: `sudo grep pirc-bwrap-native /sys/kernel/security/apparmor/profiles` prints `pirc-bwrap-native (unconfined)`. Then run the bubblewrap test of the [Linux quick start](quickstart-linux.md#5-checks) (check 1) as the node's account: it prints `sandbox-ok`. Restart the node, and its log says `agent sandbox ready`.

**What it allows.** Anyone who can run that `bwrap` on the host, not only the node's account, can create user namespaces with it, and gets the rights inside them that bubblewrap asks for. That is the trade-off. It is narrower than the system-wide setting, which allows every program of every user, and it is the kind of profile Ubuntu itself ships for Flatpak. The profile does not confine bubblewrap or what it starts (`unconfined`); the agent sandbox is bubblewrap's own, as without AppArmor. It changes nothing for other programs. On a host where local accounts must not have user namespaces at all, do not install it; the native agent sandbox then cannot run there.

**Other bubblewrap profiles.** Ubuntu's `apparmor-profiles` package carries a `bwrap-userns-restrict` profile (not loaded by default on 24.04), meant for desktop programs: it removes capabilities from everything bubblewrap starts. Load only one of the two: both name the same program. pirc has not been tested with Ubuntu's.

**Chromium is separate.** The node starts Chromium beside the agent sandbox, never inside it, so the bubblewrap profile does not cover it and Chromium still needs its own where it is restricted ([below](#ubuntu-2310-and-later-an-apparmor-profile-for-chromium)).

### Same-account nodes and gateway

Updated nodes and gateways register their private paths in `~/.local/pirc-node/nodes/`. Each new agent or read-only panel command reads a fresh account-wide snapshot and hides the registered state, session stores, uploads, browser profiles, workspace-memory directories, database directories and node temporary parents. Configured path overrides are included. A session retains its own read exceptions; the builtin agent saves private state through the node as described below. Distinct node IDs and state directories are still required; this registry does not make shared stores safe.

The registry root is already a sensitive home path. Directories are private (0700), records/lock files are 0600, writes are atomic under an OS file lock, and unsafe links, ownership, permissions or malformed records refuse session startup. Registry components cannot be symlinks; an existing `.local` must be owned by the account and not writable by other accounts. File names use a hash of the daemon kind, ID and state path, so the same node ID in different installations cannot overwrite a record. Records contain paths, never tokens.

Records persist across stops and crashes because stopped nodes' data remains sensitive. Registered empty `pirc-n-*` parents also remain, avoiding shutdown-time deletion during another sandbox's mount planning; individual session temp contents are removed as usual. Remove obsolete records/empty parents only after stopping all account-owned pirc processes and sandboxes. Do not remove the registry during operation. Missing registered paths are handled by the backend's normal missing-path policy.

**Snapshot limit:** a sandbox already running when another daemon first registers a new path does not gain that deny. Upgrade/restart every same-account gateway and node, then restart their existing sessions. Older executables do not register themselves; until all are upgraded, use explicit `sandbox.filesystem.denyRead`/`denyWrite` for their state and temp directories or separate OS accounts. This does not isolate unrestricted same-account processes, approved unsandboxed commands, or arbitrary external credential files; protect environment files and out-of-state `models.json` yourself.

### What the policy is

- **Reads**: everywhere, except credential stores under the account's home (`~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.config/gh`, `~/.netrc`, `~/.config/sops`, keychains, browser profiles, …; the full list is `SENSITIVE_HOME_PATHS` in `crates/pirc-policy/src/lib.rs`) and registered pirc state belonging to this OS account (`PIRC_STATE_DIR`, minus the session's own directory and its workspace's memory ledger; the systemd credentials directory on NixOS).
- **Writes**: the workspace (or the chat's directory), the node config's `allowedPaths`, the session's temporary directory and `/tmp`. Host build caches (`~/.cache`, `~/.npm`, `~/.cargo/registry`, `~/go/pkg/mod`, `~/.gradle/caches`, …) are read-only even inside a broad writable home. Cache environment variables point to session-private temporary paths; cold caches may require downloads. `.pirc/`, existing repositories' `.git/hooks` and `.git/config`, and shell start-up files stay read-only. A workspace with no `.git` may run `git init`; new repository guards take effect on the next session start.
- **Network**: only through the sandbox's proxy, to `DEFAULT_ALLOWED_DOMAINS` (GitHub, GitLab, Codeberg, npm, PyPI, crates.io, Go proxy, Nix caches, Maven, RubyGems, …) plus what you add. A host the task needs and the list lacks makes the agent call `sandbox_allow_domains`; the **node** asks you in the session, and an approved host stays allowed for that session. A pot's own session and a pot's work get a narrower list and can never widen it; see [Pots and their work](#pots-and-their-work).
- **Escape hatch**: for a `nix build`, a system change, or git over SSH that is not [set up for the sandbox](#git-and-the-github-cli), the agent calls `unsandboxed_bash`. The node asks you first, then runs the command as the node account, without the node's own secrets.

Both approvals are the node's own dialogs; nothing the agent prints counts as your answer. Teammates' and subagents' requests are relayed through their parent and say who is asking.

### Source fences and native proxy retirement

The native Linux/macOS filtering proxy belongs to its session. Accepted source
transition fences close registration and application I/O admission across the
Node commit, then retire HTTP, CONNECT and SOCKS connections. Peer sessions keep
their own proxies. Ordinary cleanup retires its own prepared proxy; a source
fence retires all that source's instances. Startup restores barriers from retained
fences, so a late prepare cannot revive them after reconnect or restart.

Stop waits for listener/connection task closure and already-admitted resolver
work. System `getaddrinfo` cannot be forcibly canceled by dropping its async
waiter. Missing closure evidence remains `network_stop_unconfirmed`, with source
execution blocked. A known rollback preserves the prior proxy; an uncertain
acceptance outcome is not permission to reopen it. Traffic already submitted to
the kernel or another service cannot be recalled.

This proof covers the native proxy only. External `PIRC_SANDBOX_SRT` wrappers
report unsupported; direct/Unix-socket/delegated paths and full process/descriptor
containment still need their own evidence. Native proxy counts alone never mean
`revocationConfirmed` or `targetInstalled`; public environment switching remains
disabled until all required resource and installation checks are complete.

### Private process channels and state

On Linux only the node and the builtin agent hold the channel between them. The agent's stdin and stdout are Unix socket pairs, which cannot be opened again through `/proc`. In the agent's sandbox the bridge is the init of the PID namespace (bubblewrap's `--as-pid-1`), is non-dumpable from its first action and gives up its own stdin and stdout once the agent runs. The agent's channels to team children and PTC guests are socket pairs too. So is the channel of a Claude Code conversation: its adapter and permission server are non-dumpable as the agent is, and the adapter talks to the program and the node over socket pairs.

The builtin agent and PTC guest set `PR_SET_DUMPABLE=0` before reading private configuration, and set no-new-privileges. Same-user tool processes without `CAP_SYS_PTRACE` cannot open the `/proc/<pid>/fd` entries of the agent or the bridge, inspect their memory, attach to them or take their descriptors with `pidfd_getfd`, whatever Yama's `ptrace_scope`. Tool processes can still debug one another as far as the host's `ptrace_scope` allows. This does not isolate signals between processes of the same UID or protect a custom agent executable that omits this hardening; such an executable keeps pipes.

The builtin agent's session directory (including transcripts, context snapshots and team metadata) and assigned workspace-memory ledger are read-only inside the sandbox. The node saves them through a separate, random per-run persistence capability sent only over the private configure pipe, never through tool environment variables or files. The capability cannot call inference APIs and is revoked when its runner exits. Writes are limited to that session tree and append-only access to its pre-opened ledger; paths traverse directory descriptors without following symlinks, and linked files are refused. Team children inherit the private capability through their configure pipes. Temporary command output remains untrusted tool data. Memory remains provenance-labelled untrusted content, not an authorization source.

Custom `PIRC_AGENT_COMMAND` runtimes remain responsible for their own process channels and state custody; the builtin configure/persistence protocol is selected by the `agent` entry argument. Development SRT stand-ins are not covered by the native backend's full guarantees. Restart existing sessions after updating.

The credential deny list now also covers package-manager credentials (`.npmrc`, `.yarnrc.yml`, pip/Bundler config), container auth, OpenCode auth, remote VS Code state, and Chrome for Testing profiles. Private package credentials require an intentional `allowRead` exception or an explicitly provisioned environment credential. On WSL, standard `/mnt/<drive>/Users` trees are hidden by default; an explicitly selected workspace there is reopened. Custom Windows mount locations need explicit `denyRead`. Reads outside protected paths remain permitted: this is not a filesystem read allowlist.

### Tuning it

In the node's `$PIRC_CONFIG_DIR/config.json` (never a project's `.pirc/config.json`):

```json
{
  "sandbox": {
    "network": {
      "defaultDomains": true,
      "allowedDomains": ["api.example.com", "*.internal.example.org", "127.0.0.1:8080"],
      "deniedDomains": [],
      "potAllowedDomains": [],
      "allowLocalBinding": true,
      "allowUnixSockets": []
    },
    "filesystem": {
      "denyRead": ["~/.local/pirc-node"],
      "allowRead": [],
      "allowWrite": [],
      "denyWrite": [],
      "allowGitConfig": false
    }
  }
}
```

- Domains: a host, a `*.` wildcard, `localhost`, or an IPv4 address, each with an optional `:port`. An entry without a port allows every port of that host. `deniedDomains` wins, also for pots.
- `potAllowedDomains`: hosts for pots and their work only ([Pots and their work](#pots-and-their-work)). `allowedDomains` never reaches them. The domains the owner adds in the app come on top of it.
- `allowLocalBinding` lets dev servers listen on localhost.
- `allowUnixSockets`: extra sockets the agent may reach, e.g. an `ssh-agent` or a container engine. On macOS the agent can connect only to these (and the node's own). On Linux seccomp cannot filter sockets by path, so the native (bubblewrap) backend hides them instead: every Unix socket bound on the host when the session starts (as listed in `/proc/net/unix`; a node that cannot read it refuses to start sessions) is hidden except the node's inference socket, the Nix daemon's (`/nix/var/nix/daemon-socket/socket`, open by default so builds work) and the ones listed here, which stay reachable even inside a hidden directory such as `/tmp/ssh-*`. The sockets that hand out the host (Docker, containerd, Podman, libvirt, LXD/Incus, the D-Bus system bus, systemd, the user's bus, gpg and keyring agents, `SSH_AUTH_SOCK`; `LINUX_HOST_SOCKETS` in `crates/pirc-policy/src/session.rs`) are hidden by name too, unless listed here. On WSL the interop directory `/run/WSL` is hidden whole, sockets bound after the session started included: through one, running a Windows `.exe` starts it on Windows, outside the sandbox. Any other socket bound after the session started, bound in another network namespace (a container's) or by a relative path stays reachable. A socket that disappears in the moment between planning a session and starting it fails that start, or leaves an empty file in its place under `/tmp`. The development `PIRC_SANDBOX_SRT` backend still allows every socket. The Nix daemon fetches what a client asks for past the proxy: in `auto` mode such commands go through the classifier, in `full-access` nothing stops them. Do not put the node account in the `docker` group: a socket it can reach that the sandbox misses is a way out.
- `denyRead` **must** include the directory holding the node's environment file (the one with `PIRC_NODE_TOKEN`) whenever that file is outside `PIRC_STATE_DIR`. On NixOS the token arrives as a systemd credential and the module handles it.
- `allowRead` re-opens a denied path; `denyWrite` closes a writable one. `allowGitConfig` lets `git remote add` write `.git/config` (and with it hooks paths), off by default.
- An invalid `sandbox` object leaves the defaults in force and shows a warning in every session.
- Credential stores and the node's own state stay unwritable even inside a writable path (a workspace holding `PIRC_STATE_DIR`, `~` in `allowedPaths`). A workspace that contains, or sits inside, the node's state or a credential store cannot be added.

### Pots and their work

A pot reads outside content, and its work does what the pot says. Their sandboxes therefore get a narrower network than other sessions, and the agent's `sandbox_allow_domains` is refused there without asking you, as `sandbox_add_folder` is.

- **What the proxy can tell apart.** It sees only the host and the port of a connection. It does not decrypt HTTPS, so it cannot see the server name a client sends inside a tunnel: behind a kept host served by a shared content network, a client can reach another site of that network. It forwards plain HTTP requests whatever their method or path. A host that serves both downloads and uploads cannot be split. An entry without a port also lets git over SSH through on Linux (`github.com:22`).
- **A pot's work** gets `POT_WORK_ALLOWED_DOMAINS` (`crates/pirc-policy/src/session.rs`), each host only on port 443: `github.com`, `codeload.github.com`, `raw.githubusercontent.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `registry.npmjs.org`, `registry.yarnpkg.com`, `npm.jsr.io`, `bun.sh`, `pypi.org`, `files.pythonhosted.org`, `index.crates.io`, `static.crates.io`, `static.rust-lang.org`, the four `nixos.org` hosts of the default list, `repo.maven.apache.org`, `repo1.maven.org`, `plugins.gradle.org`, `services.gradle.org` and `dl.google.com`.
- **Left out for pot work:**
  - API and upload hosts: every other `*.github.com` host (`api`, `uploads`, `gist`) and `ghcr.io`.
  - Hosts that take writes through an API on the same host: `gitlab.com`, `codeberg.org`, `crates.io`, `rubygems.org` with `index.rubygems.org`, and `*.cachix.org`.
  - `jsr.io`: work installs JSR packages through `npm.jsr.io`, and where JSR takes uploads was not checked.
  - `proxy.golang.org` and `sum.golang.org`. When asked for a module it does not know, the Go module proxy fetches it from the module path's own host, so a request for an invented path carries data to any host.
  - Git over SSH and plain HTTP: every entry is limited to port 443.
- **A pot's own session** gets none of the default hosts, only `potAllowedDomains` and the owner's domains. A pot reads pages through its gated page tools, not through its shell.
- **Your additions:** `potAllowedDomains` applies to both kinds of session; `defaultDomains: false` leaves out the pot list too, not your additions. For Go, Ruby, GitLab or a cache that pot work needs, add the host there or [in the app](#domains-the-owner-adds-in-the-app), and accept what it lets a session send.
- **When it applies.** The sandbox of a pot's session, or of a session the node records as a pot's work, starts with the narrower list. A session that becomes a pot's work while its agent runs is narrowed then: its approved hosts are withdrawn, and every connection the proxy holds for it is closed. This happens on the first instruction from a pot, and when the Gateway tells a reconnecting node which of its sessions are pot work. If the sandbox cannot take the narrower list, the agent is stopped. A recovery continuation of a pot's work is a pot's work too. An isolated-work terminal you open in such a session gets the same list; one that was already open keeps the list it started with until it is closed. A host-management terminal is outside the sandbox and has no list. The development `PIRC_SANDBOX_SRT` backend takes the narrower list for new connections only.

#### Domains the owner adds in the app

**Settings → Pots → Domains commands may reach** holds one list for all of the owner's pots and their work. It needs no change on the nodes and no restart of them. It does not touch the sessions you start yourself (`allowedDomains` is for those), and it is not the outbound list of a pot (**Addresses it may read**), which is about the pages `web_read` may open.

- **Entries** are public domain names: `example.com`, or `*.example.com` for the names under it (not `example.com` itself), reached on port 443 only. IP addresses, `localhost` and local names, single labels, `*.com`, typed ports and whole URLs are refused; the app offers the host of a pasted URL. A name is kept in lower case without a trailing dot, an internationalized one in its `xn--` form. A built-in host of pot work can be listed too: a pot's own commands, which reach none of them by themselves, then reach it, and so does pot work on a node with `defaultDomains: false`. At most 100 entries. A domain added here can also receive what a session sends to it.
- **Removing** takes effect at once: the Gateway tells every connected node, which narrows the list of each running agent and isolated terminal and closes the connections their proxies hold. An agent whose sandbox cannot take the narrower list is stopped. A host that the node's `config.json` also lists stays, and so does a host that is built in for the work.
- **Adding** takes effect the next time an agent or a terminal starts.
- **Nodes.** A node keeps the last list it was told in `PIRC_STATE_DIR` (`pot-command-domains.json`, one list per owner; a session gets its own owner's), so a restart without the Gateway neither loses nor widens it, and a file it cannot read means no added domains. A node that is offline takes the current list when it reconnects and keeps the one it has until then. A node running an older version does not use the list. The app names the nodes that may not have it. A Gateway older than the list sends nothing, so after a Gateway downgrade a node keeps the last list it was told; to clear it, delete `pot-command-domains.json` from the node's `PIRC_STATE_DIR` and restart the node.
- **Names that lead into a local network.** A name may not resolve to loopback, link-local, cloud metadata or the node's own addresses, but it may resolve to another address of a private network, so a name in the list leads into your local network if its DNS says so.
- **The node's configuration still counts.** `potAllowedDomains` adds hosts on that node and `deniedDomains` refuses them, whatever the list in the app says. The Gateway does not know a node's configuration, so the app does not show it.
- Only the signed-in owner changes the list. No pot tool, agent operation or node can, and `sandbox_allow_domains` stays refused.

### Claude Code conversations

A [Claude Code conversation](../guides/claude-code.md) runs the installed program inside the same sandbox as an agent of that folder, so its own tools are confined as pirc's are. Such a conversation, and no other session, also gets:

- **read** of Claude Code's sign-in file (`~/.claude/.credentials.json`, or the one under `CLAUDE_CONFIG_DIR`). It stays write-denied, and a `denyRead` of yours or of the folder's grant that covers it still wins. Claude Code's own settings are told to refuse its file tools that path;
- **write** of this folder's transcript directory under `~/.claude/projects/`, so that a conversation can resume;
- the network host `api.anthropic.com:443`. A cloud provider or a gateway of your own (`CLAUDE_CODE_USE_BEDROCK`, `ANTHROPIC_BASE_URL`, …) needs its hosts in `allowedDomains`.

The program and the sign-in share one sandbox with the commands it runs: a command in such a conversation can read what Claude Code can read. Do not use it in a folder whose content you would not give your sign-in to. Claude Code's other writes under `~/.claude` are refused, the sign-in file included, so a sign-in renewed during a conversation cannot be saved there: if runs start failing with a sign-in error, run `claude` on the node once, outside pirc.

### Antigravity conversations

An [Antigravity conversation](../guides/antigravity.md) runs the installed program
inside the same sandbox as an agent of that folder, on Linux and macOS. Such a
conversation, and no other session, also gets:

- **read and write** of the program's own home, `antigravity/home` in the node's state
  directory, which is closed to every other session. It holds the sign-in, the
  program's settings and its sessions;
- the network hosts `oauth2.googleapis.com`, `cloudcode-pa.googleapis.com`,
  `daily-cloudcode-pa.googleapis.com` and `generativelanguage.googleapis.com`, each
  on port 443 only. If a run fails because another host is refused, add it to
  `allowedDomains`.

And it is closed to more than an agent's sandbox, whatever `allowRead`, `allowWrite`
or `allowUnixSockets` say:

- the system keyring: on Linux there is no session bus, `/run/user` and
  `~/.local/share/keyrings` are unreadable; on macOS `~/Library/Keychains` is
  unreadable and the security server cannot be looked up;
- your own `~/.gemini`;
- `.agents` and `.agent` of the working folder and of its parents
  ([project settings](../guides/antigravity.md#project-settings)).

The program and the sign-in share one sandbox with the commands it runs: a command in
such a conversation can read and change what Antigravity can. Do not use it in a
folder whose content you would not give your sign-in to. Before each message pirc
writes the program's settings, hooks and MCP configuration there anew.

### Git and the GitHub CLI

Without setup, this is what works inside the sandbox:

| What                              | Result         | Why                                                                                                                                                                                                                             |
| --------------------------------- | -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| git over HTTPS, public repository | Works          | Goes through the sandbox's proxy; `github.com` is in the default domains.                                                                                                                                                       |
| git over HTTPS, private or push   | No credentials | `~/.git-credentials`, `~/.netrc` and the keychain are unreadable, and `GH_TOKEN`/`GITHUB_TOKEN` are not passed on ([Node](node.md#agent-process)).                                                                              |
| `gh`                              | Does not start | `~/.config/gh` is unreadable. If you provide a token and writable config directory, its TLS check may still hit the sandbox's blocked macOS trust service (`x509: OSStatus -26276`).                                            |
| git over SSH                      | Fails          | `~/.ssh` is unreadable. On macOS, the sandbox's own `GIT_SSH_COMMAND` (`nc -X 5`) cannot send the credentials its proxy requires: `This proxy requires authentication, and this client did not offer an authentication method`. |

So the agent falls back to `unsandboxed_bash`, and you approve every push. Two setups make it work inside the sandbox: [HTTPS with a token](#https-with-a-token) (recommended) or [SSH with a dedicated key](#ssh-with-a-dedicated-key). Both are `env` entries in the node's `$PIRC_CONFIG_DIR/config.json`, which the agent adds to `bash` and `background_task` (also when called from a `ptc` script), hooks and teammates (not to `unsandboxed_bash`, which runs with the node account's own setup). They apply from the next agent start. Values are literal strings: `~` is not expanded there, except where the SSH command line below expands it itself.

Either way the agent holds the credential: reads are open, so it can read it, and it can use it for everything the credential allows on an allowed host. Use the narrowest credential: a fine-grained personal access token, or deploy keys, limited to the repositories the agent works on.

The examples below originated with srt 0.0.78. Native sandbox coverage includes Linux and macOS; Linux git-over-SSH uses the node's authenticated `sandbox-bridge connect` helper, not socat. macOS retains the `nc -X 5` authentication limitation.

#### HTTPS with a token

```json
{
  "sandbox": { "filesystem": { "allowWrite": ["~/.local/share/pirc-sandbox/gh"] } },
  "env": {
    "GH_TOKEN": "github_pat_…",
    "GH_CONFIG_DIR": "/Users/you/.local/share/pirc-sandbox/gh",
    "SSL_CERT_FILE": "/path/to/updated-ca-bundle.pem",
    "GIT_CONFIG_COUNT": "3",
    "GIT_CONFIG_KEY_0": "credential.helper",
    "GIT_CONFIG_VALUE_0": "",
    "GIT_CONFIG_KEY_1": "credential.https://github.com.helper",
    "GIT_CONFIG_VALUE_1": "!gh auth git-credential",
    "GIT_CONFIG_KEY_2": "url.https://github.com/.insteadOf",
    "GIT_CONFIG_VALUE_2": "git@github.com:"
  }
}
```

- `GH_TOKEN`: `gh` uses it instead of `~/.config/gh/hosts.yml`. For a fine-grained token: Contents read/write to push, Pull requests read/write for `gh pr`, Metadata read. To keep it out of `config.json`, put it in the node's environment instead and name it in `PIRC_AGENT_ENV_ALLOW=GH_TOKEN` ([Node](node.md#agent-process)).
- `GH_CONFIG_DIR`: the absolute path (with your home in place of `/Users/you`) of a directory the sandbox may write, outside `~/.config/gh`. It may be empty; create it once (`mkdir -p ~/.local/share/pirc-sandbox/gh`).
- `SSL_CERT_FILE` (for `gh` where its Go system-root loader honors it): point this to a maintained, current CA bundle that the sandbox can read. For example, use your package manager's CA bundle and verify its actual path and update level; do not assume macOS's `/etc/ssl/cert.pem` has current distrust updates. Go clients can choose different trust paths, so this variable does not force every Go program or other TLS client to bypass its platform verifier. See the [TLS deployment note](upgrades.md#tls-trust-update-october-2026).
- `GIT_CONFIG_*`: git configuration from the environment, so your `~/.gitconfig` (read-only in the sandbox, and shared with you) stays unchanged.
  - Key 0 clears inherited credential helpers. For example, Nix's git enables `osxkeychain`, which cannot reach the keychain and prints `failed to store: -60008`.
  - Key 1 gives git the same token through `gh`.
  - Key 2 rewrites SSH-style GitHub remotes to HTTPS, so existing clones push without `git remote set-url`; that command needs `.git/config`, which is read-only by default.
  - `GIT_CONFIG_COUNT` must equal the number of keys.

Check from a session: `gh auth status`, then `git ls-remote` on a private repository.

#### SSH with a dedicated key

As the node account, outside the sandbox (a host-management side-panel terminal works), with a pirc checkout at hand:

```sh
mkdir -p ~/.local/pirc-ssh ~/.local/share/pirc-sandbox/ssh
chmod 700 ~/.local/pirc-ssh
ssh-keygen -t ed25519 -N '' -C pirc-agent -f ~/.local/pirc-ssh/id_ed25519
cp scripts/sandbox-ssh-proxy.py ~/.local/pirc-ssh/
```

Add `~/.local/pirc-ssh/id_ed25519.pub` to each repository as a deploy key with write access. GitHub accepts a key as a deploy key on one repository only; for several repositories, use a separate machine account. Then:

```json
{
  "sandbox": { "filesystem": { "allowWrite": ["~/.local/share/pirc-sandbox/ssh"] } },
  "env": {
    "GIT_SSH_COMMAND": "ssh -F /dev/null -o ControlMaster=no -o ControlPath=none -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=~/.local/share/pirc-sandbox/ssh/known_hosts -i ~/.local/pirc-ssh/id_ed25519 -o ProxyCommand='python3 ~/.local/pirc-ssh/sandbox-ssh-proxy.py %h %p'"
  }
}
```

- This replaces the `GIT_SSH_COMMAND` the sandbox sets. `ssh` itself only gets these options through git; run it the same way if you need it directly.
- `-F /dev/null`: `~/.ssh/config` is unreadable, so every option is given here. Connection sharing stays off, as the sandbox sets it, because its socket could not be created.
- `UserKnownHostsFile` must be writable; `accept-new` records GitHub's host key on first use. To pin it beforehand, write GitHub's published keys there.
- [`scripts/sandbox-ssh-proxy.py`](../../scripts/sandbox-ssh-proxy.py) does what the sandbox's `nc -X 5` was meant to do, with the per-session credentials the sandbox puts in `$ALL_PROXY`. The proxy still applies the domain allowlist: `github.com` without a port allows port 22, while hosts outside the list are refused. The script relies on those details of the sandbox proxy, so check it again after a pirc upgrade changes them.
- An `ssh-agent` instead of a key file: add its socket to `sandbox.network.allowUnixSockets`, put `SSH_AUTH_SOCK` in `env`, and drop `-i` and `IdentitiesOnly`. Agents can then use every key loaded in it. Not tested.
- Linux: the native `GIT_SSH_COMMAND` authenticates with `pirc-node sandbox-bridge connect`, but `~/.ssh` is still unreadable, so the same setup applies. Not tested.
- `gh` still needs the token setup; to use SSH for git and `gh` for the API, keep `GH_TOKEN`, `GH_CONFIG_DIR` and the maintained-bundle `SSL_CERT_FILE` setting from it and leave out `GIT_CONFIG_*`.

### What it does not cover

On Linux, a host-side atomic replacement of a protected file (for example `git config` rewriting `.git/config`, or an editor saving `.env`) can detach its protection in a running sandbox. Stop affected agents before making such replacements and start fresh sandboxes afterwards. This is an accepted limitation, not prevented by the agent-side rename protections. See [S10 and other accepted limits](../architecture/security-decisions.md#s10-host-replacement-of-linux-protected-paths).

`web_fetch`, the `browser_*` tools and `web_search` run in the node's browser or on the gateway, outside the sandbox. A hostile node account or host is out of scope; the sandbox limits an agent, it does not make the machine safe from the person who configured it.

## The agents' browser

A node gives its agents Chromium through its native CDP pipe driver. Each Chromium has its own profile under `$PIRC_STATE_DIR/browser/` (`PIRC_BROWSER_PROFILES_DIR`):

- **Workspaces:** one persistent profile, and one Chromium, per workspace. A login made once serves every session you open in that workspace.
- **Pots:** a pot's sessions never use a workspace's profile. That covers the pot's own session and every work session a pot opens, also in a real workspace. Each of these sessions has its own Chromium on a temporary profile, a fresh directory under `pots.d/`. It lasts while that Chromium runs, so a multi-step task, a login you make during a `browser_handoff` and a form in progress survive within it. When the browser closes (idle timeout, the session ends, or the node stops), the node deletes the directory once Chromium has exited. A pot's browser starts signed out each time. When the node starts, it removes any `pots.d/` directory that no running browser uses. A pot cannot use another pot's cookies or logins.
- **Keep browser logins:** a setting in the pot's settings, off by default. When it is on, all of that pot's sessions share one persistent profile for the pot (under `pots.kept.d/`), so its logins survive between runs. The profile stays until you delete the pot or turn the setting off; then the node closes the pot's browser and deletes it. The setting counts as sensitive access in the pot's capability combination. Turn it on only for a pot that needs a login to do its work, and sign in with an account you can afford to lose to that pot.

A new profile is empty: the node copies no cookies, passwords or keychain entries into it. It holds logins only when someone signs in inside it, for example during a `browser_handoff`. Earlier versions gave all pots one shared profile, `pots/` under the profiles directory. The node no longer uses it, and does not delete it, because it can still hold logins. If you do not need them, stop the node and delete it.

In a built-in agent's work conversation, [Panels → Browser](../guides/browser.md) shows a live screencast, lets you take over, and records videos to `<workspace>/.pirc/recordings/`. The Compose node image sets `PIRC_BROWSER_EXECUTABLE=/usr/lib/chromium/chromium` and omits ffmpeg, so it cannot record.

### Where Chromium runs, per platform

| Platform | Where Chromium runs                                        | Chromium's own renderer sandbox                                          |
| -------- | ---------------------------------------------------------- | ------------------------------------------------------------------------ |
| Linux    | As the node account, beside the agents' bubblewrap sandbox | On. Renderers run in a nested PID namespace, with extra seccomp filters. |
| macOS    | As the node account, beside the agents' Seatbelt sandbox   | On. Renderers run under Chromium's own Seatbelt profile.                 |
| WSL 2    | As on Linux                                                | On, as on Linux. Not tested in CI.                                       |

Chromium is never inside the agent sandbox. Agents use it through the node's browser tools. Chromium opens no debugging port; the node drives it through a pipe.

The node starts Chromium with its renderer sandbox on, and never retries a failed start without it. If Chromium cannot start its sandbox, the browser is unavailable: agents get "Could not start the browser", and on Linux the node log names the likely cause. Fix the host, or disable the browser with `PIRC_BROWSER=false`. Do not loosen a system-wide security setting for it.

- **Linux:** Chromium's sandbox needs unprivileged user namespaces, or Chromium's setuid sandbox helper. Some distributions limit user namespaces per program. On Ubuntu 23.10 and later, AppArmor does this, and a Chromium without its own AppArmor profile (for example an unpacked Chrome for Testing) cannot start there. Give that Chromium an AppArmor profile ([below](#ubuntu-2310-and-later-an-apparmor-profile-for-chromium)). Do not turn the restriction off for the whole system. Chromium also refuses its sandbox when it runs as root, so run the node as an ordinary account. Two Linux checks passed with these switches on 2026-12-02: a native Ubuntu 22.04 CI job (unprivileged, `NoNewPrivileges`), and the NixOS module's `pkgs.chromium` under the real node service (`nix/browser-sandbox-test.nix`). Re-run both after each change to the switches.
- **macOS:** if Chromium cannot start, use a supported Chrome or Chromium app.

#### Minimum Chromium version

Each release's node carries the oldest Chromium it starts (`CHROMIUM_MINIMUM` in `crates/pirc-node/src/browser/chromium_version.rs`, listed as `chromiumMinimum` in `pirc-release.json`; it is 131.0.6778.0 in this release). The owner raises it when a Chromium fix matters. Before the node starts a browser it runs `<chromium> --version` once (again only when the executable file changes) and compares the four numbers one by one. Nothing else is run before that check, and no browser is started to find the version.

- **Too old:** the node does not start that Chromium. Agents' browser tools and `web_read` page reads fail with "Could not start the browser: …" naming the version found and the minimum. Update Chromium, or set `PIRC_BROWSER_EXECUTABLE` to a newer one.
- **Version cannot be read** (the program prints nothing like `Chromium 131.0.6778.85`, fails, or does not answer in 5 seconds, as a wrapper that does not pass `--version` on): treated as too old, because nothing shows the minimum is met. The reason says what was read. Point `PIRC_BROWSER_EXECUTABLE` at the Chromium binary itself. The read is repeated after a minute.
- **Everything else keeps working.** The node stays connected and runs agents, terminals and files as before. `web_read` has no way to read a page without Chromium, so its page reads, which start their own fresh browser from the same executable, are held back by the same check with the same reason; `web_search` starts no browser and is not affected.
- **About shows it.** **Settings → About and updates** lists each node's Chromium version, and for a node whose Chromium is too old or unread, that its browser tools are off. The node reports it when it connects and again when it changes: it looks at the Chromium file every hour and after each browser launch check, and the status follows an install or upgrade within the hour (at once when a browser tool or page read runs first), without a reconnect. The look is a `stat` of the executable; `--version` runs again only when the file changed, so the re-check starts nothing more than the launch check does. A node that knows no Chromium, or whose Chromium is gone, looks for one again at that check and before a launch, so one installed later or at a new path needs no restart; `PIRC_BROWSER_EXECUTABLE` always wins. A Chromium behind a wrapper that keeps its own file unchanged across an upgrade (a snap launcher, for example) is not noticed until the node restarts, by the launch check and the report alike.

The check reads the browser's own `--version`. Brave prints its own version number there, so use Chrome or Chromium for the browser tools.

#### Ubuntu 23.10 and later: an AppArmor profile for Chromium

You need this only where AppArmor restricts unprivileged user namespaces. Check with `sysctl kernel.apparmor_restrict_unprivileged_userns`: `1` means restricted. Ubuntu ships profiles of this kind for several browsers, so look in `/etc/apparmor.d/` first. Other distributions, and NixOS, do not need it.

1. Find the Chromium the node starts. It is `PIRC_BROWSER_EXECUTABLE` when that is set. Otherwise it is the first of `chromium`, `chromium-browser`, `google-chrome-stable`, `google-chrome` and `microsoft-edge` on the node's `PATH`. The profile must name the real program, with symbolic links resolved: `readlink -f "$(command -v chromium)"`, for example. If that file is a shell script that starts another program (as `google-chrome` is), name the program it starts.
2. Write `/etc/apparmor.d/pirc-chromium`, with that absolute path in place of `/opt/chrome-for-testing/chrome`:

   ```text
   abi <abi/4.0>,
   include <tunables/global>

   profile pirc-chromium /opt/chrome-for-testing/chrome flags=(unconfined) {
     userns,

     include if exists <local/pirc-chromium>
   }
   ```

3. Load it: `sudo apparmor_parser -r /etc/apparmor.d/pirc-chromium`. It is loaded again at each boot.
4. Check it: `sudo grep pirc-chromium /sys/kernel/security/apparmor/profiles` prints `pirc-chromium (unconfined)`. Then let an agent open a page. While it is open, `ps -eo label,args | grep -- --type=renderer` shows `pirc-chromium` for the renderers.

The profile lets only that program create user namespaces. It does not confine Chromium further (`unconfined`). Update the path when Chromium moves, for example to a new Chrome for Testing directory, and load the profile again.

**What the renderer sandbox protects.** Pages run in renderer processes. A page that exploits a bug in a renderer (for example in JavaScript or HTML handling) stays in that process. From there it cannot open the node account's files or start programs. To get further, it needs a second bug, in Chromium's browser process or in the operating system.

**What it does not protect.**

- Chromium's browser process is not in a sandbox. It runs with the node account's rights, outside the agent sandbox. A bug that takes over the browser process has those rights.
- The network. Chromium connects with the node account's network access. The renderer sandbox does not limit where Chromium connects. Private-host filtering (below) is a request filter, not OS network confinement ([S18](../architecture/security-decisions.md#s18-browser-filtering-is-not-network-confinement)).
- The profile. Its cookies and logins are open to the browser process, to a page that takes over the browser process, and to every program that runs as the node account.
- Other sessions of a workspace. They share the workspace's profile, and so its logins. A pot's sessions are not among them.

Run the node under a dedicated account that holds nothing else.

### Downloads, profiles and private hosts

- **Downloads are denied** in every profile (CDP `Browser.setDownloadBehavior` with `deny`). Chromium saves nothing that a page offers for download. Recordings are written by the node, not by Chromium.
- **Profiles** are directories that only the node account can open (mode `0700`). The agent sandbox hides the profiles directory from agents.
- **Private-host filtering** is set per node and applies to every profile. It is described below.

### Trade-offs to accept

- Chromium runs outside the agent sandbox, with the node account's rights and network access. Only its renderers are in a sandbox.
- Private-host filtering is not network confinement (S18).
- A workspace's profile is shared by every session you open in that workspace. A login you make in a workspace's browser is usable by every agent that works in that workspace. Work sessions a pot opens there do not use it.
- Where Chromium cannot start its sandbox, the browser is unavailable until the host is fixed. There is no fallback without the sandbox.
- Each pot that browses runs its own Chromium, so many browsing pots use more memory than one shared browser did.
- The old shared pots profile stays on disk until you delete it by hand, because it can still hold logins. A pot's temporary profile is deleted when its Chromium has exited. If a Chromium does not exit in time, the node logs this and keeps the directory until the node next starts. With Keep browser logins on, a pot's profile, with its logins, stays on disk until you delete the pot or turn the setting off.
- Linux CI covers Ubuntu 22.04 and the NixOS service. Other distributions and WSL 2 are not tested.

### Settings

| Variable                    | Default                                                     | Meaning                                                                                    |
| --------------------------- | ----------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| `PIRC_BROWSER`              | `true`                                                      | Enable the browser (unavailable when none is found).                                       |
| `PIRC_BROWSER_EXECUTABLE`   | `chromium`/`google-chrome`… on `PATH`, else `/Applications` | Chromium or Chrome executable.                                                             |
| `PIRC_FFMPEG`               | `ffmpeg`                                                    | ffmpeg with libvpx, for recordings.                                                        |
| `PIRC_BROWSER_VIEWPORT`     | `1280x800`                                                  | Viewport.                                                                                  |
| `PIRC_BROWSER_IDLE_MS`      | 30 min                                                      | Idle time before a session's tabs close (a pot's temporary profile goes with its browser). |
| `PIRC_BROWSER_PROFILES_DIR` | `$PIRC_STATE_DIR/browser`                                   | Profile location.                                                                          |

| `PIRC_BROWSER_ALLOW_PRIVATE` | — | Private/local hosts the browser may reach anyway: host names, `*.suffix`, IPs, CIDR ranges, or `*` for all. |
| `PIRC_BROWSER_BLOCK_HOSTS` | — | The gateway's public host names (e.g. its `PIRC_ALLOWED_HOSTS`), refused like the `PIRC_DAEMON_URL` host. |

- Install Chromium (or Chrome) and ffmpeg on the node. The NixOS module does this through `services.pirc.browser.{enable,package,ffmpeg}` (defaults `pkgs.chromium`, `pkgs.ffmpeg-headless`).
- Pages use the node account's network access and the profile's logins. Before navigation and for HTTP requests intercepted by CDP `Fetch`, including redirect hops, the host guard refuses loopback, RFC 1918, carrier-grade NAT (`100.64.0.0/10`), link-local (including `169.254.169.254` cloud metadata), IPv6 unique-local/link-local, multicast or reserved addresses, `localhost`/`.local`/`.internal`/`.home.arpa` names, and the gateway host (from `PIRC_DAEMON_URL`, plus `PIRC_BROWSER_BLOCK_HOSTS`: set it to the gateway's public host names when the node connects through a different address). Allow exceptions with `PIRC_BROWSER_ALLOW_PRIVATE` (e.g. `localhost,192.168.1.0/24` for a dev server or NAS); the gateway host stays blocked even with `*` unless named explicitly.
- **This is not a public-host-only network boundary.** WebSockets are checked by a page-world mock that hostile JavaScript can bypass; worker WebSockets are unguarded. Preconnect, WebRTC STUN/TURN and WebTransport are outside `Fetch` interception, and Chromium's independent DNS resolution leaves a rebinding gap. Service-worker registration is blocked only by a bypassable script; workers that run still have their intercepted HTTP requests guarded, with a browser-session backstop covering shared workers. See [accepted browser limitations (S18)](../architecture/security-decisions.md#s18-browser-filtering-is-not-network-confinement).
- **Never log into the pirc web UI inside an agent's browser** (for example during a `browser_handoff`): the profile keeps the cookies, and a later agent could drive the UI with them.
- Taking over from the side panel requires holding session control.
- `features.browser.enabled: false` in the agent config hides the tools without disabling the node's browser; `PIRC_BROWSER=false` disables both.
- Headless Linux hosts need the usual Chromium runtime libraries; under the NixOS module's `PrivateDevices=true` hardening, Chromium runs without GPU, which is fine for headless use.
