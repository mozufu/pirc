# Gateway configuration

`pirc-gateway` reads its configuration from environment variables only (`crates/pirc-config/src/`, `loadDaemonConfig`). There is no config file besides `models.json`. `.env` files are **not** loaded automatically; inject the environment through your service manager (systemd `EnvironmentFile`, launchd `EnvironmentVariables`, OpenRC `export`).

The gateway refuses to start when a required value is missing or when it sees a node-only variable (`PIRC_WORKSPACES`, `PIRC_NODE_ID`).

## Listening and state

| Variable             | Required | Default                 | Meaning                                                                                                                  |
| -------------------- | -------- | ----------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| `PIRC_HOST`          | no       | `127.0.0.1`             | Listen address. Keep it on loopback or a private interface only the proxy reaches.                                       |
| `PIRC_PORT`          | no       | `8787`                  | Listen port.                                                                                                             |
| `PIRC_STATE_DIR`     | no       | `./.state`              | State directory (created `0700`). Set it explicitly in production.                                                       |
| `PIRC_DATABASE_PATH` | no       | `$STATE/gateway.sqlite` | SQLite file.                                                                                                             |
| `PIRC_UPLOADS_DIR`   | no       | `$STATE/uploads`        | Created but uploads are stored on nodes; leave the default.                                                              |
| `PIRC_LOG_DIR`       | no       | unset                   | Also write the log to `gateway.jsonl` here, rotated ([Logs](../development/gateway-and-node.md#logs)). An absolute path. |

## Browser authentication

The gateway trusts an identity header only when the TCP peer is a listed proxy. Every value is an exact match; there are no wildcards or CIDR ranges.

| Variable                     | Required | Default       | Meaning                                                                                                                                                                                                                                                                                                                                                                             |
| ---------------------------- | -------- | ------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PIRC_TRUSTED_PROXIES`       | yes      | —             | Comma-separated exact peer addresses allowed to set the identity header, e.g. `127.0.0.1,::1`. Ranges (`127.0.0.0/8`) and host names are refused at startup. An IPv4-mapped IPv6 address (`::ffff:127.0.0.1`, how a dual-stack listener such as `PIRC_HOST=::` sees an IPv4 peer) is treated as the IPv4 address, in the setting and for the peer; `::1` stays a different address. |
| `PIRC_IDENTITY_HEADER`       | no       | `x-pirc-user` | Header the proxy fills with the authenticated user (compared case-insensitively).                                                                                                                                                                                                                                                                                                   |
| `PIRC_ALLOWED_USERS`         | yes      | —             | Comma-separated identities allowed in, all of them [one person](README.md#one-user). Nodes check it again.                                                                                                                                                                                                                                                                          |
| `PIRC_ALLOWED_ORIGINS`       | yes      | —             | Exact `Origin` values, e.g. `https://pirc.example.ts.net`. Required on mutating requests and WebSocket upgrades.                                                                                                                                                                                                                                                                    |
| `PIRC_ALLOWED_HOSTS`         | yes      | —             | Exact `Host` values (include the port if browsers send one).                                                                                                                                                                                                                                                                                                                        |
| `PIRC_PROXY_SECRET`          | yes      | —             | Shared secret (≥ 32 characters) the proxy must send as `x-pirc-proxy-secret`; see below. Keep it in a secret file. `PIRC_PROXY_SECRET_REQUIRED=false` waives it, for development without a proxy only.                                                                                                                                                                              |
| `PIRC_CLIENT_ADDRESS_HEADER` | no       | —             | Header in which the proxy states the client's address on the pairing routes. Name it only when the proxy replaces that header, since the Gateway believes it ([Client address](reverse-proxy.md#client-address)).                                                                                                                                                                   |

Set `PIRC_CLIENT_ADDRESS_HEADER` with any proxy configuration that does not already come with it (the NixOS module sets it). Without it the Gateway cannot tell where a pairing request comes from, so all of them share 20 open places, and a new request may have to wait up to ten minutes for one.

A browser WebSocket upgrade (the events, hints, terminal and browser-view sockets) must carry an allowed `Origin`: one without it is refused with HTTP 403, like one that is not listed. Browsers always send it, so the proxy must pass `Origin` through unchanged. Connections with a device token (which may omit `Origin`, but must not send a disallowed one) and node connections to `/node/connect` are not affected.

### Proxy shared secret

The peer-address check alone cannot tell the proxy from any other process on the same host: with `PIRC_TRUSTED_PROXIES=127.0.0.1`, anything that can connect to the gateway port from loopback (an agent's shell on a co-located node, a stray script) could set `Host` and `x-pirc-user` and act as any allowed user. Set `PIRC_PROXY_SECRET` and have the proxy add `x-pirc-proxy-secret: <secret>` to every `/api/` request (overwriting whatever a client sent). Requests from a trusted address without the matching header are then refused as if they came from an untrusted address. The comparison is constant-time. The gateway refuses to start without it. Only for development with no proxy in front, `PIRC_PROXY_SECRET_REQUIRED=false` keeps the address-only check (with a startup warning).

The NixOS module generates the secret and wires nginx automatically (`services.pirc.nginx.proxySecret`, on by default). For other proxies see [Reverse proxy](reverse-proxy.md#proxy-shared-secret). Independently of the secret, do not run a node on the gateway host unless its agents are network-sandboxed: they could otherwise reach the gateway port directly.

Phones use device tokens instead of forward auth; the proxy must route those requests past forward auth and strip the identity header (see [Reverse proxy](reverse-proxy.md#device-tokens)).

| Variable                      | Default | Meaning                                                                                                                           |
| ----------------------------- | ------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `PIRC_DEVICE_TOKEN_IDLE_DAYS` | `7`     | A device token dies after this many days without use; any request with it counts as use, including the app's background requests. |
| `PIRC_DEVICE_TOKEN_MAX_DAYS`  | `30`    | A device token dies this many days after pairing regardless of use. Must be ≥ idle days.                                          |

## Nodes

| Variable           | Required | Meaning                                                                                                                                                |
| ------------------ | -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `PIRC_NODE_TOKENS` | yes      | JSON object `{ "<nodeId>": "<secret>" }`. Each secret is at least 32 characters and unique. Node IDs match `[a-zA-Z0-9_-]{1,100}`. At least one entry. |

Generate secrets with `openssl rand -base64 36`. The NixOS module generates the local node's token itself and merges yours in ([NixOS](nixos.md#remote-nodes)).

## Model backends

The gateway runs every model request; nodes never see keys or endpoints. Backends come from two places, both on the gateway:

1. **Settings → AI → Model providers and default model**: subscription logins (GitHub Copilot, [ChatGPT](../guides/model-backends.md#sign-in-with-chatgpt)) and API-key or keyless custom endpoints. Stored in `$PIRC_STATE_DIR/backends/settings.json` (0600), no restart needed.
2. **`models.json`** (`PIRC_MODELS_FILE`, default `$PIRC_CONFIG_DIR/models.json`, i.e. `~/.config/.pirc/models.json`): file-managed providers, read-only in the web UI.

```json
{
  "providers": {
    "openai": {
      "api": "openai-responses",
      "baseUrl": "https://api.openai.com/v1",
      "apiKeyEnv": "OPENAI_API_KEY",
      "models": [
        {
          "id": "gpt-6.1-sol",
          "reasoning": true,
          "contextWindow": 272000,
          "input": ["text", "image"]
        }
      ]
    },
    "anthropic": {
      "api": "anthropic-messages",
      "baseUrl": "https://api.anthropic.com",
      "apiKeyFile": "/run/secrets/anthropic-key",
      "models": [{ "id": "claude-sonnet-5-6", "reasoning": true, "contextWindow": 1000000 }]
    }
  },
  "defaultModel": { "provider": "openai", "id": "gpt-6.1-sol", "thinking": "medium" }
}
```

- `api` is one of `openai-completions`, `openai-responses`, `anthropic-messages`, `openai-codex-responses`, or the legacy alias `openai-chat`.
- Reference keys with `apiKeyEnv` (a variable in the gateway's environment), `apiKeyFile` (readable by the gateway's account) or `apiKeyCommand` (an argv array run on the gateway, with the gateway's environment minus pirc's own secrets: `PIRC_*` tokens, keys and secrets and `EXA_API_KEY` are removed). A literal `apiKey` works but puts the secret in the file.
- Optional per provider: `headers`, `compat`, `piProvider`; per model: `name`, `maxTokens` (default 32000; one that is not below the context window becomes 32000 or a quarter of the window, whichever is less), `reasoning`, `input`, `thinkingLevelMap`, `compat`, `cost`. Unknown top-level keys are rejected.
- `cost` is the model's price in US dollars per million tokens, used by the usage page and pot budgets in place of the built-in catalog's: `input`, `output`, `cacheRead` and `cacheWrite`, all four. A price that rises with the prompt's length also has `tiers`, in order: each repeats the four rates and adds `inputTokensAbove`, and applies to the whole request once the prompt, cached tokens included, is longer than that. Anything else in `cost` is rejected. For example, `"cost": { "input": 2, "output": 10, "cacheRead": 0.1, "cacheWrite": 2.5, "tiers": [{ "inputTokensAbove": 272000, "input": 4, "output": 15, "cacheRead": 0.2, "cacheWrite": 5 }] }`.
- A file provider wins over a web backend with the same ID; a web-set default model wins over the file's.
- The file is validated at startup (invalid → the gateway does not start) and reloaded on `SIGHUP` (invalid → logged and ignored, the previous file stays in force). Running sessions use the new settings on their next request.

`PIRC_CONFIG_DIR` also holds gateway-owned [workspace modes](../guides/modes.md)
in `modes/<id>.md`. The gateway seeds a missing directory with the Chat/Work
default files, loads valid files at startup and on SIGHUP, and distributes the
catalog to nodes. Existing directories are authoritative, even when empty;
invalid files are warned about and omitted rather than restored. For a
read-only provisioned config, supply the modes directory and its files before
startup. `pirc-gateway modes --print-defaults` prints the shipped files without
starting the daemon.

## Agent preferences

`GET /api/agent-preferences` returns the language of replies, each user's
own and kept in the Gateway's database, and `compactionPercent`, one value
for all users in `$PIRC_STATE_DIR/agent-preferences.json`. `PUT` changes any
of them; omitted fields keep their values. Choices other than the defaults go
to nodes with the model catalog, for new agent starts.
See the [API reference](../development/gateway-and-node.md) for values and
feature versions.

## Assistant, schedules and notifications

| Variable                                          | Default              | Meaning                                                                                                                                                                                                                                                                                                                        |
| ------------------------------------------------- | -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `PIRC_MEMORY_USER_CHARS`                          | `2000`               | Character budget of the assistant's USER entries per user.                                                                                                                                                                                                                                                                     |
| `PIRC_MEMORY_NOTE_CHARS`                          | `8000`               | Character budget of the assistant's MEMORY notes per user.                                                                                                                                                                                                                                                                     |
| `PIRC_PROPOSAL_TTL_MS`                            | `3600000` (1 h)      | How long a schedule or calendar proposal waits for your confirmation before it lapses.                                                                                                                                                                                                                                         |
| `PIRC_TIMEZONE`                                   | the system's         | IANA zone used when an agent creates a schedule without naming one. Invalid → the gateway does not start.                                                                                                                                                                                                                      |
| `EXA_API_KEY`                                     | unset                | Enables the agents' `web_search` tool (runs on the gateway). Without it the tool reports it is off.                                                                                                                                                                                                                            |
| `PIRC_VAPID_PUBLIC_KEY`, `PIRC_VAPID_PRIVATE_KEY` | generated            | Web Push signing pair. Set both or neither; without them a pair is created once in `$STATE/vapid.json`. Changing it invalidates every push subscription.                                                                                                                                                                       |
| `PIRC_VAPID_SUBJECT`                              | first allowed origin | `mailto:` or `https:` contact push services see ([Web Push](#web-push)).                                                                                                                                                                                                                                                       |
| `PIRC_PUSH_ALLOW_HTTP`                            | `false`              | Accept plain-http push endpoints (an ntfy/UnifiedPush distributor on the LAN).                                                                                                                                                                                                                                                 |
| `PIRC_ENVIRONMENT_SWITCHING`                      | `false`              | Let users confirm moving a conversation to another workspace on the same Node (revocation must be confirmed or explicitly acknowledged). A switch under way can still be ended when off.                                                                                                                                       |
| `PIRC_TRANSITION_AUTHORITY_SECONDS`               | unset                | How long a confirmed workspace switch may continue without any device holding control. Unset or 0 keeps this operation authority off.                                                                                                                                                                                          |
| `PIRC_UPDATES_GITHUB_BASE`                        | unset                | Tests only: read release information from a local stand-in at `http://127.0.0.1:<port>` or `http://[::1]:<port>` instead of GitHub. Anything else → the gateway does not start.                                                                                                                                                |
| `PIRC_UPDATER_SOCKET`                             | unset                | The update coordinator's control socket, an absolute path ([Docker Compose](docker.md#the-control-socket) sets it; for a native install see [Upgrades](upgrades.md#native-installs-the-updater)). Unset, `GET /api/updates/plan` says `available: false` and updates are manual. A relative path → the gateway does not start. |
| `PIRC_WEB_IMAGE`                                  | unset                | Set by [Docker Compose](docker.md#in-the-app) alone, from `pirc-images.env`: the install serves the Web app with its `web` service, so a security fix for the Web app shortens the waiting period as in the updater. Any non-empty value counts.                                                                               |

### Web Push

A browser turns push on for itself in **Settings → Notifications** of the Web client, which needs https (or localhost). On iPhone and iPad it works only in the app added to the Home Screen (iOS 16.4 or later). There is nothing to set on the Gateway, but it must be able to send:

- **Where it connects.** The Gateway sends each notification straight to the push service of the browser that subscribed, over HTTPS, through the [outbound proxy](#outbound-proxy) when one is set. The browser chooses the service, and it is a third party: Google (`fcm.googleapis.com`, Chrome), Mozilla (`updates.push.services.mozilla.com`, Firefox), Apple (`*.push.apple.com`, Safari) and Microsoft (`*.notify.windows.com`, Edge). pirc runs no relay of its own.
- **What the service sees.** The message is encrypted for the one browser, so the service cannot read it; it does see the subscription's address, the time and the size. **Settings → Notifications** lists every place notifications go.
- **The contact.** `PIRC_VAPID_SUBJECT` must be a `mailto:` or `https:` address, by default the first allowed origin. Apple refuses a localhost address: set a real one if your first origin is localhost.
- **Keys.** Keep `$STATE/vapid.json` with your backups. A new pair ends every browser's subscription, and each has to turn notifications on again.
- **When it ends.** Signing out, another account signing in, and **This is a shared computer** end a browser's subscription; push cannot be turned on while that option is on. The browser's side ends when the app next notices: a sign-out at the proxy is noticed only when the app is opened or comes back to the front.

## Update checks

The Gateway checks GitHub for new pirc releases and security advisories and shows what it found in **Settings → About and updates** and on `GET /api/updates`. It only reads and reports: nothing is downloaded or installed (see [Upgrades](upgrades.md) for the manual steps). Nodes make no such requests.

- **When.** At start, unless a check ran in the last 12 hours (the time of the last attempt is kept in the state database), and then 12 hours after the last attempt while **Check automatically** is on. A check that failed is tried again after one hour. The setting is on by default.
- **Where it connects.** Over HTTPS (port 443) to `raw.githubusercontent.com` (the release index), `api.github.com` (one request per newer version) and `github.com` (that version's `pirc-release.json`). A download may redirect to `objects.githubusercontent.com` or `release-assets.githubusercontent.com`. The Gateway follows at most three redirects, only to those five hosts over HTTPS, and treats any other target as unreachable. It goes through the [outbound proxy](#outbound-proxy) when one is set.
- **What it sends.** Plain, unauthenticated GET requests with the fixed user agent `pirc-update-check`, an `Accept` header and GitHub's API version header; no referrer, cookies or token. Nothing about your installation (versions, nodes, host names, users) is in them.
- **Turning it off.** Switch **Check automatically** off in **Settings → About and updates**, or send `PATCH /api/updates/settings` with `{ "revision": <current>, "checkForUpdates": false }`. The setting is kept in the state database and changed by any allowed user or paired device; there is no environment variable for it. Off stops the 12-hour timer, so the Gateway then makes no requests on its own.
- **Check now.** **Check now** (`POST /api/updates/check`, at most once a minute) always reads GitHub once, also while **Check automatically** is off. It records the result but does not restart the timer: with the setting off, `nextCheckAt` stays `null` and no further check follows until you switch it on again.
- **Restricted networks.** Allow the hosts above for the Gateway, or turn the checks off. A blocked check is recorded as `unreachable` (each request times out after 30 seconds) and the Gateway keeps working; the About page then shows that it could not check, and the last good result is marked stale after 7 days.

## Outbound proxy

Every connection the gateway makes to the internet follows one rule: model calls, provider logins and the provider probe, web search, Web Push and update checks. Plain `http://` requests use `HTTP_PROXY`, `https://` requests use `HTTPS_PROXY` (lower-case names work too, upper-case wins), and `ALL_PROXY` stands in for whichever of the two is unset. Empty values count as unset. A value without a scheme (`proxy.example:3128`) means `http://`; only `http://` and `https://` proxies are supported. `NO_PROXY` lists hosts that are contacted directly (comma-separated names, domain suffixes, IP addresses and CIDR ranges). Loopback (`localhost`, `127.0.0.0/8`, `::1`) is never proxied, whatever the variables say. Update checks use the same proxy and still follow redirects only to GitHub's own hosts.

A proxy variable that is not an `http://` or `https://` URL stops the gateway from starting, with a message naming the variable (never its value, which may hold credentials); it is never ignored. Set the variables in the gateway's service environment like the rest of its configuration.

Nodes are not covered: a node opens its own link to `PIRC_DAEMON_URL` directly, never through a proxy, and everything it starts has its `*_PROXY` variables removed ([node environment](node.md#agent-process)).

## Limits

| Variable                     | Default     | Meaning                                                                                                                                                                                                         |
| ---------------------------- | ----------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PIRC_EVENT_BUFFER_SIZE`     | `1000`      | Events kept in memory per session for cursor replay, at most 8 MiB of them; older cursors get `reset`.                                                                                                          |
| `PIRC_WS_MAX_BUFFERED_BYTES` | `1048576`   | Per-WebSocket backpressure limit before a slow client is dropped.                                                                                                                                               |
| `PIRC_UPLOAD_MAX_BYTES`      | `10485760`  | Upload limit; cannot exceed 11 MiB (the node link's frame limit). JSON request bodies are limited to 4 MiB whatever this is.                                                                                    |
| `PIRC_FILE_MAX_BYTES`        | `104857600` | Largest file of a Work conversation; cannot exceed 100 MiB. What is over the upload limit travels in pieces of 1 MiB. Until the host has the files of a first message, they also need room in `PIRC_STATE_DIR`. |

## Signals and lifecycle

- `SIGHUP`: reload `models.json`.
- `SIGTERM`: graceful shutdown. On the next start, unfinished runs become `interrupted`, pending interactions `stale`, leases are dropped and commands whose acknowledgement was lost become `outcome_unknown` (never retried automatically).
- Logs are JSON lines on stderr, one object per line: `{"level":30,"time":<ms>,"msg":"…"}` (30 info, 40 warn, 50 error), with ids such as `request`, `session` and `command` when they apply. The node writes the same format. They never hold conversation text, provider bodies or tokens ([Logs](../development/gateway-and-node.md#logs)). `PIRC_LOG_DIR` also writes them to files, and `pirc-updater` then writes `updater.jsonl` there.

## Health check

Both checks need an authenticated identity. From a trusted proxy address,
use the configured host and identity. Health is exempt from the client version
check; the node list requires the current API version in `X-Pirc-Client`:

```sh
curl -s -H 'Host: pirc.example.ts.net' -H 'x-pirc-user: alice@example.com' http://127.0.0.1:8787/api/health
# {"ok":true,"version":2,"nodes":1}
curl -s -H 'Host: pirc.example.ts.net' -H 'x-pirc-user: alice@example.com' -H 'X-Pirc-Client: probe/2' http://127.0.0.1:8787/api/nodes
```

This works only because `127.0.0.1` is in `PIRC_TRUSTED_PROXIES` (add `-H "x-pirc-proxy-secret: $(cat <secret-file>)"`); it is the reason the gateway must not be reachable from anywhere else. Through the proxy, the same requests must return `401`/`403` when you add an `x-pirc-user` header yourself: the proxy must overwrite it.
