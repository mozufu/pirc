# Secrets

What secrets a pirc deployment holds, where each one lives, and what must never happen to it. The threat model is a single operator on a private network; the goal here is to keep secrets out of world-readable places and away from the agents.

## Inventory

| Secret                                     | Held by          | Where                                                                                           | Who else sees it                                                                                                                                                   |
| ------------------------------------------ | ---------------- | ----------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Node tokens (`PIRC_NODE_TOKENS`)           | gateway          | gateway environment                                                                             | Each node has its own one (`PIRC_NODE_TOKEN`). Never a browser or an agent.                                                                                        |
| Node token (`PIRC_NODE_TOKEN`)             | node             | node environment / systemd credential                                                           | Stripped from agents' and shells' environments; a process running as the node account can still read the file, so keep it out of the sandbox's reads (`denyRead`). |
| Provider API keys                          | gateway          | `models.json` references (`apiKeyEnv`/`apiKeyFile`/`apiKeyCommand`) or `backends/settings.json` | Nobody: nodes get a catalog without keys or endpoints.                                                                                                             |
| Subscription OAuth tokens                  | gateway          | `$PIRC_STATE_DIR/backends/settings.json` (0600)                                                 | Nobody. Refreshed by the gateway.                                                                                                                                  |
| `EXA_API_KEY`                              | gateway          | gateway environment                                                                             | Nobody; searches run on the gateway.                                                                                                                               |
| VAPID private key                          | gateway          | `$PIRC_STATE_DIR/vapid.json` or environment                                                     | Nobody.                                                                                                                                                            |
| Proxy shared secret (`PIRC_PROXY_SECRET`)  | gateway, proxy   | gateway environment; the proxy's header snippet (NixOS: `$PIRC_STATE_DIR/proxy-secret`)         | The reverse proxy, which sends it as `x-pirc-proxy-secret`. Never a browser, a phone or an agent.                                                                  |
| Device tokens (`pirc_dev_…`)               | gateway (hash)   | `device_tokens` table, SHA-256 only                                                             | The phone, in its Keystore. Shown once at pairing.                                                                                                                 |
| Forward-auth session cookies               | proxy / Authelia | outside pirc                                                                                    | The browser.                                                                                                                                                       |
| Node ↔ agent inference token              | node             | random per start, passed to agents                                                              | Agents (it only lets them use the gateway's models as their own session).                                                                                          |
| Agent-facing credentials (`GITHUB_TOKEN`…) | node, by choice  | agent config `env`, or node environment named in `PIRC_AGENT_ENV_ALLOW`                         | **Agents.** Scope them narrowly; they are inside the sandbox's reach by design.                                                                                    |

## Generating

```sh
openssl rand -base64 36        # a node token or the proxy secret (48 chars, ≥ 32 required)
```

The gateway rejects node tokens shorter than 32 characters and duplicated tokens, and a `PIRC_PROXY_SECRET` shorter than 32 characters. The NixOS module generates the local node's token itself (`/var/lib/pirc/daemon/local-node-token`, 0600, owned by the gateway account) and merges it into `PIRC_NODE_TOKENS` at start.

## Secrets in files

Five secrets can also be given as a file: set `<NAME>_FILE` to the file's path instead of `<NAME>`. This is how Docker and Compose pass secrets (`/run/secrets/<name>`), and it keeps the value out of the process environment and `docker inspect`.

| Variable                 | File variable                 |
| ------------------------ | ----------------------------- |
| `PIRC_NODE_TOKENS`       | `PIRC_NODE_TOKENS_FILE`       |
| `PIRC_NODE_TOKEN`        | `PIRC_NODE_TOKEN_FILE`        |
| `PIRC_PROXY_SECRET`      | `PIRC_PROXY_SECRET_FILE`      |
| `PIRC_VAPID_PRIVATE_KEY` | `PIRC_VAPID_PRIVATE_KEY_FILE` |
| `EXA_API_KEY`            | `EXA_API_KEY_FILE`            |

- The file is read once, at start; line breaks at its end are removed, so `openssl rand -base64 36 > file` works. A relative path is resolved against the working directory.
- Setting both `<NAME>` and `<NAME>_FILE`, a missing or unreadable file, a file that is not UTF-8 text and a file larger than 64 KiB stop the start with the variable's name. An empty file counts as unset, as an empty variable does.
- Only these five names are read this way. Other variables that end in `_FILE` (`PIRC_MODELS_FILE`, `SSL_CERT_FILE`) keep their own meaning. Provider keys use `apiKeyFile` in `models.json`.
- The node and the gateway register each such file as private: the sandbox closes it to agents, terminals and commands wherever it is, as it closes `PIRC_STATE_DIR`.
- Rotating a file secret works like rotating the variable: change the file, then restart.

## Placement rules

- **Never in the Nix store**: not in `services.pirc.models` as a literal `apiKey`, not in `services.pirc.environment`, not in `agentConfig.env`, not in a workspace's `defaults`. Use `environmentFile` (systemd `KEY=value`), `apiKeyFile`, or `apiKeyCommand`.
- **Never in Git**: `.env`, `DEPLOY.md`-style host notes with tokens, `agent.env`. The repository's `.gitignore` covers `.env*` and `DEPLOY.md`; check yours.
- **Gateway secrets are the gateway account's**: on NixOS the gateway runs as `pirc-gateway` and the node as `pirc`, so an `apiKeyFile` must be readable by `pirc-gateway` (sops-nix: `owner = "pirc-gateway"`), and the node never receives the gateway's `environmentFile`.
- **Node secrets stay out of agents' reads**: the sandbox denies `PIRC_STATE_DIR`, the systemd credentials directory and every [secret file](#secrets-in-files) by default; so does `~/.local/pirc-node` (where the macOS layout keeps `agent.env`; never `PIRC_STATE_DIR`, see [Node configuration](node.md#state)). If the node's env file lives anywhere else, add that directory to `sandbox.filesystem.denyRead`.
- **Logs**: the gateway logs classification only for provider errors, never bodies or tokens. Do not raise the log level of a proxy so that it logs `Authorization` headers.

## Rotation

| Secret       | How                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| ------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Node token   | Change it on both sides, restart the gateway then the node. Sessions survive: they live on the node. A leaked node token allows using the gateway's models and acting as that node's sessions until rotated.                                                                                                                                                                                                                                                                                                  |
| Provider key | `models.json`: edit the referenced file/env and `SIGHUP` the gateway (or restart when using `apiKeyEnv`). Web backends: edit in **Settings → AI → Model providers and default model**; running sessions pick it up on their next request.                                                                                                                                                                                                                                                                     |
| Subscription | **Sign out** then **Sign in** again in the app. Signing out deletes the saved credentials; it does not revoke them upstream.                                                                                                                                                                                                                                                                                                                                                                                  |
| Proxy secret | Make a new value, put it in the gateway's `PIRC_PROXY_SECRET` and in the proxy's `x-pirc-proxy-secret` header, then restart the gateway and reload the proxy. A reload (`SIGHUP`) of the gateway does not re-read it. Until both sides match, every `/api/` request is `401`. On NixOS, delete `/var/lib/pirc/daemon/proxy-secret` and restart `pirc-proxy-secret`, `pirc` and `nginx`: the module makes a new one and rewrites the nginx snippet. See [Reverse proxy](reverse-proxy.md#proxy-shared-secret). |
| Device token | Revoke in **Settings → Devices**; open WebSockets close with `4401` at once, the terminals the device opened end and the control it held is released (on a node that is offline, when it reconnects; until then Settings → Devices names the node that has not answered, from `pendingRevocations` in `GET /api/devices`). Pair again.                                                                                                                                                                        |
| VAPID pair   | Delete `vapid.json` (or change the environment) and restart; every browser and phone must re-enable notifications.                                                                                                                                                                                                                                                                                                                                                                                            |
| Identity     | Removing a user from `PIRC_ALLOWED_USERS` on the gateway **and every node** cuts them off on the next request; also remove them from the proxy's auth.                                                                                                                                                                                                                                                                                                                                                        |
