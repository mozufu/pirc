# Troubleshooting

Symptoms first, then the cause and the command that confirms it. Log locations: gateway and node write JSON lines to stderr (`journalctl -u pirc -u pirc-node`, or the launchd `agent.log`/`agent.err`), and to files when `PIRC_LOG_DIR` is set ([Reading the logs](#reading-the-logs)).

## Reading the logs

The fields and events are listed under [Logs](../development/gateway-and-node.md#logs). The examples read the files in `PIRC_LOG_DIR`; the same lines come from `journalctl -o cat` or `docker compose logs --no-log-prefix`. `fromjson?` skips any line that is not JSON.

One request, by the value of its `X-Pirc-Request-Id` response header, on the Gateway and the node:

```sh
grep -h '"request":"a1b2c3d4e5f6"' "$PIRC_LOG_DIR"/gateway.jsonl* "$PIRC_LOG_DIR"/node.jsonl*
```

One command, from its acceptance to the end of its run:

```sh
cat "$PIRC_LOG_DIR"/*.jsonl* |
  jq -Rsc '[split("\n")[] | fromjson? | select(.command == "<command id>")] | sort_by(.time)[]'
```

One session. The Gateway calls it `session`; the node calls it `nodeSession`, and the Gateway's command lines show both:

```sh
grep -h '"session":"<session id>"' "$PIRC_LOG_DIR"/gateway.jsonl* | grep -m1 nodeSession

cat "$PIRC_LOG_DIR"/*.jsonl* |
  jq -Rsc '[split("\n")[] | fromjson?
    | select(.session == "<session id>" or .nodeSession == "<node session id>")]
    | sort_by(.time)[]'
```

When the Gateway and the node are on different hosts, run the command on each. Only the warnings and errors of the last hour:

```sh
cat "$PIRC_LOG_DIR"/*.jsonl |
  jq -Rc 'fromjson? | select(.level >= 40 and .time > (now - 3600) * 1000)'
```

## Start-up

| Symptom                                                                     | Cause and fix                                                                                                           |
| --------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------- |
| `PIRC_TRUSTED_PROXIES / PIRC_ALLOWED_* must explicitly name at least one …` | A required allowlist is empty. There is no permissive default; set it ([Gateway](gateway.md)).                          |
| `The gateway requires PIRC_NODE_TOKENS to accept at least one node`         | `PIRC_NODE_TOKENS` is missing or `{}`. On NixOS this means the local node is disabled and no remote node is configured. |
| `Node tokens must be unique` / a token shorter than 32 characters           | Regenerate with `openssl rand -base64 36`.                                                                              |
| Gateway rejects `PIRC_WORKSPACES`                                           | Node variables in the gateway's environment. Split the gateway and node environments.                                   |
| `Node transport requires wss:// off loopback`                               | `PIRC_DAEMON_URL` is `ws://` to a remote host. Use `wss://` through the proxy.                                          |
| `PIRC_WORKSPACES must be empty on the chat node`                            | `pirc-node chat` with workspaces. Move the repositories to another node.                                                |
| `PIRC_DEVICE_TOKEN_IDLE_DAYS cannot exceed PIRC_DEVICE_TOKEN_MAX_DAYS`      | Fix the two values.                                                                                                     |
| `PIRC_TIMEZONE: unknown time zone` / `PIRC_VAPID_SUBJECT must be …`         | Use an IANA zone; a `mailto:` or `https:` subject.                                                                      |
| The gateway exits on an invalid `models.json`                               | The file is validated at start (unknown keys, bad `api`, unresolvable key reference). Fix it; a later reload only logs. |
| NixOS: `pirc.service` fails reading `apiKeyFile`                            | The file is owned by `pirc`, not `pirc-gateway`. Set the secret's owner ([NixOS](nixos.md)).                            |

## Nodes and the link

| Symptom                                                                   | Cause and fix                                                                                                                                               |
| ------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Node log: `daemon rejected this node protocol version`; close code `4426` | Gateway and node builds differ in `NODE_PROTOCOL_VERSION`. Upgrade both ([Upgrades](upgrades.md)).                                                          |
| Node log: `node_identity_in_use`                                          | Another machine is connected with this `PIRC_NODE_ID`. Stop pirc on the old machine, or give this one its own id and token.                                 |
| Node log: `the gateway refused this node's credentials`                   | The gateway answered the handshake `401`: `PIRC_NODE_ID`/`PIRC_NODE_TOKEN` match no `PIRC_NODE_TOKENS` entry. Compare both sides; mind trailing whitespace. |
| Node gets an HTTP page / redirect instead of a WebSocket                  | The proxy applies forward auth to `/node/connect`. Add the bypass route ([Reverse proxy](reverse-proxy.md)).                                                |
| Node connects and drops every ~minute                                     | A proxy read timeout on the WebSocket. Raise it (`proxy_read_timeout 1h` in nginx).                                                                         |
| `GET /api/nodes` lacks a node; sessions answer `503 node_offline`         | The node is down, asleep, or on a stale token (`?includeOffline=1` shows it `online: false`). Check its process and log; asleep is offline.                 |
| Agent says `Gateway inference is unavailable`                             | The node lost its link mid-request. Model calls go through the gateway; they resume once the node reconnects.                                               |
| Workspace add fails: `Workspace must stay within the node home directory` | Web-added paths must resolve inside the node account's home. Use `PIRC_WORKSPACES` (or `services.pirc.workspaces`) for other paths.                         |
| NixOS: workspace under `/home` "does not exist"                           | `ProtectHome=true` hides `/home` from the services. Use `/srv` or override the hardening.                                                                   |

## Authentication

| Symptom                                                               | Cause and fix                                                                                                                                                                                                     |
| --------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `401 unauthenticated: Request did not arrive from a trusted proxy`    | The gateway saw a peer address not in `PIRC_TRUSTED_PROXIES` (e.g. the proxy connects over IPv6 `::1` and only `127.0.0.1` is listed; or a Docker network address).                                               |
| `401 … Trusted identity header is missing`                            | The proxy passed forward auth but did not set `PIRC_IDENTITY_HEADER`; check the `auth_request_set`/`authResponseHeaders` mapping (Authelia returns `Remote-User`).                                                |
| `403` for a logged-in user                                            | The identity is not in `PIRC_ALLOWED_USERS` (gateway) — or, for a session route, not in that **node's** `PIRC_ALLOWED_USERS`.                                                                                     |
| Browser: WebSocket or `POST` refused, `Origin`/`Host` error           | `PIRC_ALLOWED_ORIGINS`/`PIRC_ALLOWED_HOSTS` do not exactly match what the browser sends (scheme, port). The proxy must pass `Host` and `Origin` through unchanged.                                                |
| Phone gets the login page                                             | The proxy applies forward auth to `Authorization: Bearer pirc_dev_…` requests. Add the device-token router/branch.                                                                                                |
| Phone gets `401` although paired                                      | The token expired (idle/max days), was revoked, or the proxy forwards the identity header along with the bearer (the gateway refuses both together). The app unpairs on `401`; pair again after fixing the proxy. |
| Phone gets `403` on Settings → AI → Model providers and default model | Expected: device tokens cannot manage devices or backends.                                                                                                                                                        |

## Pairing and onboarding

| Symptom                                                                        | Cause and fix                                                                                                                                                                                                                                                                                                                                  |
| ------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| The welcome appears again, or someone wants to see it again                    | The welcome shows once per install on the first native launch. Later launches, unpairing and re-pairing go straight to pairing. There is no in-app reset: clear app data or reinstall to reset the local marker.                                                                                                                               |
| **Scan QR code** is missing                                                    | This platform or build has no scanner (desktop, or a build without it). Type the Gateway address, which the Web app shows under **Settings → Devices → Pair a phone**.                                                                                                                                                                         |
| QR code is refused as not a Gateway address                                    | The code is not the one the Web app shows. Scan the code under **Settings → Devices → Pair a phone**, or type the address shown beside it. A one-time pairing link from 0.11.0-alpha.1 or older no longer works.                                                                                                                               |
| Pairing says the Gateway could not be reached, or that pairing failed          | The device must reach the Gateway address over TLS, and the proxy must send the two [pairing routes](reverse-proxy.md#pairing-routes) to the Gateway without forward auth. A login page or a 404 there fails the request.                                                                                                                      |
| Stuck on **Paired** or **Paired. Connecting…**, never **Paired and connected** | Success waits for the saved device token and a real online connection, not a timer. Check that the phone reaches the Gateway on the private network, that `PIRC_ALLOWED_HOSTS` and `PIRC_ALLOWED_ORIGINS` match, and that the proxy routes device tokens ([Authentication](#authentication), [Device tokens](reverse-proxy.md#device-tokens)). |
| A help link does not open in a browser                                         | The Help sheet opens the public GitHub docs; without a browser it shows the address and a copy action. No Gateway route is involved. Use these pages directly: [Device tokens](reverse-proxy.md#device-tokens), [Troubleshooting](troubleshooting.md), [Linux quick start](quickstart-linux.md).                                               |
| Empty Chat does not show **Create first pot**                                  | The empty state appears only after a real successful list load with no pots, groups or active search or filter. Offline or stale data, loading, failures and filtered lists keep their normal state. Use **New pot or group** once the list is ready.                                                                                          |

## Agents

| Symptom                                                                                  | Cause and fix                                                                                                                                                                                                                                                                                                                                                                                                                           |
| ---------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Prompts fail with **Agents on this node must run in the sandbox**                        | The native sandbox probe failed (Linux: bubblewrap missing, or user namespaces refused; on Ubuntu 23.10 and later install the [AppArmor profile for bubblewrap](sandbox-and-browser.md#ubuntu-2310-and-later-an-apparmor-profile-for-bubblewrap) rather than turning `kernel.apparmor_restrict_unprivileged_userns` off; check the unit's hardening). The message and the node log name the reason ([Sandbox](sandbox-and-browser.md)). |
| Every command (even switching models) fails with `runner_unavailable: Runner exited (1)` | The agent died on start. Its stderr goes only to the web as `runner_stderr` events (browser DevTools, `/api/events`), not to the node log. `EROFS … session.jsonl` means `PIRC_STATE_DIR` is inside `~/.local/pirc-node` or another built-in protected path: move it ([Node configuration](node.md#state)).                                                                                                                             |
| `Sandbox settings ignored: …` warning                                                    | The `sandbox` object in `config.json` is invalid (unknown key, bad domain pattern). Defaults are in force until fixed.                                                                                                                                                                                                                                                                                                                  |
| `… is being written by session …; wait until its run finishes` (`workspace_busy`)        | Another session holds the write lease on an overlapping workspace. Wait, stop that run, or use another worktree.                                                                                                                                                                                                                                                                                                                        |
| `HTTP 429 … model_cooldown`                                                              | The provider's quota, not pirc. Check with the provider directly; configure `fallbackModels` for background agents.                                                                                                                                                                                                                                                                                                                     |
| No models listed / "no default model"                                                    | No backend on the gateway: add one in **Settings → AI → Model providers and default model** or `models.json`. Nodes have no provider settings; `providers` in a node `config.json` is ignored with a warning.                                                                                                                                                                                                                           |
| Browser tools missing or `No Chromium found on this node`                                | Install Chromium/Chrome and set `PIRC_BROWSER_EXECUTABLE`; `PIRC_FFMPEG` for recordings.                                                                                                                                                                                                                                                                                                                                                |
| `Could not start the browser` naming a Chromium version (browser tools or `web_read`)    | This node's Chromium is older than the release's minimum or does not print its version for `--version`. Update it, or point `PIRC_BROWSER_EXECUTABLE` at a newer binary ([details](sandbox-and-browser.md#minimum-chromium-version)).                                                                                                                                                                                                   |
| `web_search` says it is not configured                                                   | `EXA_API_KEY` is not in the gateway's environment.                                                                                                                                                                                                                                                                                                                                                                                      |
| A schedule shows a _missed_ run                                                          | The gateway was down or the node offline at fire time. Missed runs wait for **Allow and run now**; nothing runs by itself.                                                                                                                                                                                                                                                                                                              |
| A `bash` tool hangs then fails at 120 s                                                  | `limits.bashTimeoutMs`; use `background_task` for long jobs.                                                                                                                                                                                                                                                                                                                                                                            |

## Web client

| Symptom                                   | Cause and fix                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| ----------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| The page still shows the previous version | The static server sent cacheable headers for `index.html`/`sw.js`, or the new build's service worker is waiting: it takes over only when the user presses **Reload** in the app or closes every tab of the old build (the browser's own reload does not). Serve them `no-cache`; press **Reload** in the app (on the update banner or About) or close all tabs and open it again, or unregister `/sw.js` in DevTools.                                                                            |
| "reset" / snapshot refetch loops          | The client's cursor is from another runner epoch (a node or gateway restarted). One refetch is normal; loops suggest two gateways behind one proxy.                                                                                                                                                                                                                                                                                                                                              |
| Notifications never arrive                | Push needs https (or localhost); on iPhone and iPad only the app added to the Home Screen gets it. On the Web, **Settings → Notifications** says why push is off or has to be turned on again (blocked permission, a shared computer, a changed key), and **Send a test** checks delivery. The Gateway needs outbound HTTPS to the browser's [push service](gateway.md#web-push). A LAN distributor on http needs `PIRC_PUSH_ALLOW_HTTP=true`; changing the VAPID key invalidated subscriptions. |

## Diagnostics from the app

The app keeps a short record of what happened on the device: at most 2,000 events, about 1 MB and 7 days. It holds the app starting and returning, connection changes, requests that failed or took over 5 seconds, commands and how they ended, losses of the live connection, and the type and top stack frames of app errors. It holds no messages, drafts, file names or contents, server or exception messages, addresses, account names or tokens.

**Settings → About and updates → Export diagnostics** saves it as one `pirc-diagnostics-<date>-<time>.jsonl` file: a header line with the app, platform and Gateway versions, then one event per line. Nothing is sent anywhere. Android asks where to save it; the Web app and macOS hand it to the share sheet or download it.

Every request carries an `X-Pirc-Request-Id` header, which the Gateway returns in its response. An error message in the app shows it as **ID**, and the export has it as `requestId`, so you can find the same request in the Gateway's log. Event times are UTC milliseconds.

The record is removed with **Clear**, on unpairing or signing out, and when the account or Gateway changes. An app update keeps it. With **This is a shared computer** on the Web it is never written to the browser's storage and is gone when the page closes.
