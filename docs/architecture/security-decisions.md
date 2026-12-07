# Security decisions and limitations

This is a current boundary/decision reference, not an audit certificate or a list of historical vulnerabilities. Operational setup is in [Sandbox and browser](../deploy/sandbox-and-browser.md), [deployment](../deploy/README.md) and [secrets](../deploy/secrets.md). The Rust implementation, not old TypeScript audit paths, defines enforcement.

## Trust boundary

The supported deployment is **one person**, possibly using several allowed identities, not hostile multi-tenancy. Workspaces have no separate owner: allowed identities can manage workspace settings, trust, links and schedules. Sessions and assistant records still have ownership checks. Listing all directory workspaces in assistant context is intentional. Push endpoints have HTTPS/no-userinfo/no-redirect checks but no private-address filter, per-user subscription cap or test throttle; authenticated HTTP APIs have size limits, not a general request-rate limiter. These are accepted single-user trade-offs, not safe defaults for unrelated users sharing a gateway.

Agents must start inside the native OS sandbox; unavailable confinement fails closed. Auto-mode classification and file-tool checks are additional, advisory layers, not substitutes for the OS boundary. `full-access` changes confirmations, not the mandatory sandbox, deny-list or write lease. Project hooks, environment, allowed paths and default model require the user's content-hash trust. Repository role files may replace node roles wholesale; their source/override is exposed rather than restricted to narrowing permissions.

Panel terminals are enabled by default (`PIRC_TERMINALS=0` disables them), and the node opens each on the path its request names ([Side-panel terminals](../deploy/sandbox-and-browser.md#side-panel-terminals)). An isolated-work terminal runs in the native sandbox and is refused where the backend cannot run it. A host-management terminal is a login shell outside the sandbox, with the node account's rights, started only after the user confirms the node's review of that exact terminal. Approved `unsandboxed_bash` also runs outside the sandbox. The Git panel is different: it runs git in `Sandbox::prepare_readonly`, with the session's read policy, only temporary writes and no network; repository filters must not run unconstrained on the host.

The optional reverse-proxy shared secret must be configured if other processes can reach the trusted proxy-facing listener; trusted source IP alone does not identify the proxy process. User-configured model backend URLs may use HTTP for LAN/tailnet services. Generic host names retained in examples are not secrets. None of these choices authorizes exposure to untrusted users or networks.

## Rendered content from messages, tools and files

Text from agents, tools and workspace files is shown, but it is not the app. The Web client applies these rules (the Android app has its own gate for the same first rule):

- **Remote images and media load only on the user's click.** Nothing in such content makes a request by itself: the sanitiser removes every attribute that would fetch a remote source (images and `srcset`, `picture`, `video` and `audio` sources and posters, `input type=image`, SVG `image`/`use`/`feImage`, `url()` in styles, link preloads, `ping`, refresh, legacy `background`/`lowsrc`/`dynsrc`) and a placeholder shows the alternative text and the source address with a button. The button opens the address in a **new tab**, straight from the user's device, without a referrer or opener. There is no image proxy in the Gateway. `data:` images still display.
- **An address is not trusted for its shape.** A relative or same-origin URL in content is gated like any other. Images the app itself shows (attachments, file previews) are loaded by the app from identifiers it holds, not from addresses written in content.
- **Content stays in its box.** Rendered content cannot paint over, cover or intercept the controls around it (fixed or absolute positioning, oversized or transformed boxes, `z-index`); the content box clips and isolates it. Diagrams are shown as images, which are separate documents: their styles cannot reach the page and they load nothing of their own. Raw CSS from a diagram (`themeCSS`) is not accepted.
- **The page has a Content-Security-Policy** (a `<meta>` element written into `index.html` by the build) that allows its own scripts and styles and images only from itself or inline, as a second line behind the sanitiser; the static server adds `frame-ancestors 'none'`, `X-Frame-Options`, `Referrer-Policy: no-referrer` and `X-Content-Type-Options: nosniff` ([reverse proxy](../deploy/reverse-proxy.md#security-response-headers)). `form-action` is not set: forms in messages may submit to other sites by design.
- **Pages learn about new releases.** Each build gives `sw.js` its own bytes so that an open page is offered the update, and a request the Gateway refuses as out of date shows a reload prompt.

Browser checks for these rules are in `apps/web/tool/browser/` (see the web [README](../../apps/web/README.md#browser-checks)).

## S10: host replacement of Linux protected paths

**High risk, accepted by the user on 2026-10-12; not fixed.** Linux can detach another mount namespace's bind mount when the host unlinks or atomically replaces the protected file. A running sandbox may then see the replacement through its writable parent without the original read/write restriction.

Examples include host `git config`/`git push -u` replacing `.git/config`, checkout/pull replacing tracked protected configuration, and an editor's atomic save of `.env` or shell startup files. The agent could read a replacement secret or alter git configuration that executes code on a subsequent host git command. Ancestor pinning prevents agent-side renames; it does not prevent this host-side replacement.

Mitigations considered but not implemented:

- Watch for replacements and terminate the session: leaves a race and interrupts ordinary host git/editor workflows.
- Audit program-running git configuration after the session: detects only part of the problem and does not prevent it.

Avoid replacing protected paths from the host while agents run. If replacement is needed, stop affected agents first and start new sandboxes afterwards. Implementation: `crates/pirc-node/src/sandbox/linux/plan.rs`.

## S18: browser filtering is not network confinement

**High risk, accepted by the user on 2026-10-12; network confinement is not fixed.** Chromium runs outside the agent sandbox, as the node account. Linux and macOS start it with Chromium's own renderer sandbox on, and a failed start is never retried without it (Linux after the native Linux CI probe and the NixOS node-service check passed on 2026-12-02). The renderer sandbox does not isolate the browser's main process from the node account, and it does not turn the node's URL/host guard into an OS network boundary. Pots get one profile each; sessions of a workspace share its profile. See [Sandbox and browser](../deploy/sandbox-and-browser.md#where-chromium-runs-per-platform).

The native CDP `Fetch` guard checks navigations, redirect hops and intercepted HTTP requests, including service/shared-worker requests through worker guards and a browser-session backstop. Service-worker registration is blocked by an injected script, but a page can bypass that script; workers that run still receive HTTP guarding. It is incorrect to claim that workers are disabled absolutely or that all browser connections are checked.

Remaining gaps:

- WebSockets use a page-world mock that hostile page JavaScript can bypass; dedicated/shared/service-worker sockets have no equivalent guard. Local services that fail to validate WebSocket Origin can be reachable for reads and writes.
- Preconnect, WebRTC STUN/TURN and WebTransport are outside `Fetch` interception. WebTransport's gap is documented in the implementation, not established here by a runtime test.
- Chromium resolves DNS independently of the guard, leaving DNS-rebinding exposure.

A node-local proxy guarding every browser connection was considered but not implemented; merely hardening the page mock would not cover workers. Keep the node account minimal, do not log into the pirc UI in its persistent agent-browser profiles, and do not treat `PIRC_BROWSER_ALLOW_PRIVATE`/`BLOCK_HOSTS` as a comprehensive network firewall. Implementation: `crates/pirc-node/src/browser/engine/network.rs`, `browser/hosts.rs` and `browser/engine/launch.rs`.

## Pots: the gate on tool calls

A pot's own session, and every work session a pot opened or instructed, asks the Gateway before each tool call that is not a plain read (`gate.tool`; see [`NODE_PROTOCOL_VERSION`](../../crates/pirc-protocol/src/lib.rs)). The tool runs only if the Gateway answers that it is allowed. A refusal, a card that waits for the user, no answer, or an answer the agent cannot read stops the call. The Gateway decides from its own records whose session asks and at which trust level, by the pot's preset. What the agent sends about a call can only make the decision stricter. Other sessions do not ask.

An instruction a pot sends into work is claimed the same way before it runs (`gate.instruction`). The Gateway admits it with the pot's revision; the work's agent asks again at the last point before the instruction enters its history or a model request, also when it waited in a queue behind a running turn. The Gateway decides again from its records: the work is not taken over, the pot is active and unchanged since admission, and its reach, location, write access and work models still allow it. Only `claimed` lets the instruction run; a refusal, no answer or an answer the agent cannot read drops it, and the session notes that it was not run. Each instruction can be claimed once.

- **Shell output is outside content.** Every `bash`, `unsandboxed_bash` or background-task call makes the pot's context external, or the work's trust external. Commands print whatever the programs and files they read contain, and pirc cannot tell that text from the user's.
- **Work from a pot starts at the pot's level.** Work a pot opened or instructed from an external context is external from the start and uses the pot's preset. The Node keeps the session as a pot's work from the first instruction on, also after a restart. In external work, the user is asked before a shell command that pushes, uploads, publishes, opens a remote shell or deletes files, and before `unsandboxed_bash`, unless the preset lets irreversible calls run. These commands are found by their text, also inside `sh -c`. A script file that does the same is not found; the network allowlist below bounds what it can reach. An approval for 30 minutes is bound to the destination the command names (a git remote, a host). When the command names none, the approval is for one call only. Agents that a team session started ask through the session that started them, also when it became a pot's work after they started. When a node connects, the Gateway tells it each pot work it hosts, so a work the node kept no record of is gated before its next instruction.
- **Work stays under the gate when its pot is deleted.** Deleting a pot leaves the work it opened open for the user. Each such work that still has a session keeps a record without a pot: its trust as recorded, which only goes down, and the Strict preset. The Gateway decides its tool calls from that record, so external work still asks before an irreversible, outbound or reversible call, and clean work runs. A call that reads outside content still lowers the record's trust. Its approval cards belong to the user's view of the work and name the deleted pot (`potName`, as `Butler (deleted)`). The work's own answers go to the work session only. When a node connects, the Gateway tells it these works too. Deleting the work's session ends the record, with its cards and grants. Archiving a pot keeps the pot and its works as they were.
- **Pages a pot reads itself.** A pot's `web_fetch` and `browser_*` calls always need the user's approval, also under the Trusted preset, and each states its reason. The approval is for one call, or for 30 minutes for the same site and reason. A site is a scheme, host and port. When a page redirects to another site, the node stops and does not read the page; the request to the other site was already sent. A call that names no site, such as one on the current tab, is allowed once only. These calls use the pot's kept browser profile and the sites that are logged in there when the pot keeps browser logins, and otherwise a temporary profile that starts with no logins and is deleted afterwards. After one is allowed, the pot's context is external.
- **A narrower network.** `bash` is reversible, so where the preset lets reversible calls run, it runs without a card. What a script sends is then bounded only by the sandbox's domain allowlist. The default allowlist includes hosts that take uploads and API writes (`*.github.com` includes `api`, `uploads` and `gist`). A pot's work therefore gets a narrower list, and a pot's own session gets none of the default hosts. The lists, what they leave out and why are in [Sandbox and browser](../deploy/sandbox-and-browser.md#pots-and-their-work).
  - **All pot work, clean or external.** The node learns a work's trust only when an instruction arrives or when the Gateway tells a reconnecting node. The Gateway makes a work external at any gated call during a run, and the node does not hear of it. A list kept wide for clean work would stay wide after the work became external.
  - **What the proxy can enforce.** The proxy sees only the host and port of a connection. It does not decrypt HTTPS, and it does not filter plain HTTP by method or path. Each pot entry is limited to port 443, which also closes git over SSH.
  - **No widening.** `sandbox_allow_domains` is refused in these sessions, not asked about: an approval card would let page text talk the user into widening the network of the session that read it. The owner's `allowedDomains` do not apply to pots; only the separate `potAllowedDomains` does, and `deniedDomains` apply to all. When a session becomes a pot's work while its agent runs, its list is narrowed, its approved hosts are withdrawn, and every connection the proxy holds for it is closed.
  - **Writes that remain possible.** `github.com` (git's smart HTTP serves fetch and push), `registry.npmjs.org` and `registry.yarnpkg.com` (npm publish) and `plugins.gradle.org` (plugin publishing) take writes on the same host as the downloads that work needs. On these hosts, a write with a token stays possible. The token can be one the content itself supplies (for an account of the attacker), or one the session holds, such as a token the node configuration's `env` gives every session. The shell rules ask the user before the command text `git push` or `npm publish` runs in external work. A script, or a request built by hand, is not found; nothing else bounds such a write.
  - **Other ways out that the list does not close.**
    - A GET request to a kept host carries data in its address to that host's operator.
    - The proxy checks the host a tunnel is opened to, not the TLS server name the client sends inside it. Behind a kept host served by a shared content network, a client can name another site of that network and reach it.
    - On Linux, the Nix daemon's socket stays reachable, and the daemon fetches what a build asks for past the proxy.
    - Sockets in the owner's `allowUnixSockets` stay reachable.
    - On macOS, `allowLocalBinding` opens every `localhost` port.
    - `unsandboxed_bash` and the page tools run outside the sandbox after the user's approval.
    - An isolated-work terminal that was open before the session became a pot's work keeps its wider list until it is closed. A host-management terminal has no list.
    - The development `PIRC_SANDBOX_SRT` backend keeps the connections it already has open when it narrows.
- **Fail closed.** When the Gateway restarts, every pot with a run in flight and every pot's work becomes external. When a node's link drops, every pot work on that node becomes external. When the node reports that a gated call ended and the Gateway never allowed that call, the work or the pot's context becomes external, and the pot's activity shows it. A gated call that ended with an error is not checked.
- **Limits.** Tools without an effect class (for example tools from an MCP server) are refused in these sessions. Arguments longer than 32 KB are not sent with the question: such a call runs only where the preset lets it run, or under a grant, never through a card.

## Other accepted limits

- **Filesystem planning:** Linux binds resolve paths at startup. Retargeted symlinks between planning and mounting, or pre-existing hard links in otherwise writable locations, can defeat path-based assumptions. The session's own agent cannot create a cross-mount hard link to an already protected file, but another actor may prepare one. Missing protected paths use placeholders visible on the host; nested repository scanning has a depth limit of three.
- **Unix sockets:** Linux hides sockets found at planning time (with explicit exceptions), not every later connection. New sockets, sockets from another network namespace, relative-path sockets and later SSH-agent directories can remain reachable. The inference socket, explicit `allowUnixSockets` and the Nix daemon are exceptions; per-session proxy sockets require their token. WSL's interop directory is hidden whole. The current Linux seccomp filter blocks vsock/io_uring paths; it is not a Unix-socket path allowlist.
- **Nix and caches:** the Nix daemon is reachable by default and can fetch beyond the proxy; auto mode classifies requests, while full access does not. The shared writable host-cache decision was reopened on 2026-10-20: host caches are now read-only and cache environment variables use session-private temporary paths. This does not sanitize caches poisoned before the upgrade. Do not give the node account unnecessary host privileges such as Docker-group membership.
- **macOS:** `allowLocalBinding` permits access to loopback ports, not just an individual development server. Other sessions' proxies still require authentication. Native QuickJS guests have fd/resource restrictions on macOS, but not Linux's seccomp allowlist.
- **Private state under broad writable roots:** allowing a broad root such as home weakens protection of files created later beneath private directories; the builtin session directory and assigned ledger are now write-denied and persisted by the node, but other files first created beneath broad private roots after planning can remain exposed. Avoid unnecessarily broad `allowedPaths`.
- **Development stand-in:** `PIRC_SANDBOX_SRT` is not the production native backend and retains different confinement gaps. Do not use it as evidence for native security guarantees or as a production replacement.
- **Memory and authorization:** provenance labels and secret redaction are best effort; forgetting does not erase retained transcripts or frozen snapshots and cannot detect paraphrases. Repository identity may follow git-directory references to another readable repository; it joins only same-user records and grants no authorization. See [assistant memory](assistant-memory.md).
- **Schedule operations:** create/update/delete proposals require the user's approval; pause/resume remain direct by decision. No accepted decision allows a node token or agent text to approve a human-only operation.

## 2026-10-20 sandbox report follow-up

Same-account daemons register private directories before use, and each new sandbox reads that registry. Existing sandboxes are snapshots; newly registered paths require restarting sessions. Linux agent and PTC processes disable dumpability to protect their private pipes from same-UID tools. Builtin state persistence uses a scoped node-side writer and a per-run capability, while custom agent executables remain responsible for an equivalent boundary. Host caches are read-only; additional credential paths and standard WSL Windows-user mounts are hidden. Native Git guards cover existing repositories without creating a phantom `.git` for a new repository. See [sandbox deployment](../deploy/sandbox-and-browser.md).

Validation uses synthetic stores/caches only. Local macOS native tests do not establish Linux/WSL enforcement; Linux CI includes the same-account, process-pipe, state-custody and real-agent regressions. The broader mount-detach and browser-network decisions above remain unchanged. Updating does not remove previously poisoned caches or existing memory entries.

## Evidence and historical decisions

Accepted risks remain accepted unless the user explicitly reopens them. This reference does not authorize mitigation work, live deployment, credential use, paid evaluations or deletion of state.

The Rust cutover's remaining full PTC/task-time comparisons and complete real-provider wire-API/subscription smoke matrix were explicitly waived on 2026-10-14. A waiver is not a passing evaluation. Later scoped smoke checks do not establish that whole matrix. Any new paid comparison needs an agreed baseline, protocol, account scope and budget.

Historical findings, rationale, compatibility differences and dated validation are recoverable from Git:

```sh
git show af7074fc51742e79c8f0c76a9aaf64f80b414f7e:docs/history/security-audit.md
git show af7074fc51742e79c8f0c76a9aaf64f80b414f7e:docs/history/rust-rewrite.md
```

Those records include superseded findings and old implementation paths. Historical passes, fake-provider tests and fake-CDP tests are not evidence of current exploit resistance, live-provider behavior or real-browser coverage. For current validation commands and platform scope, use [development workflow](../../README.md#development).
