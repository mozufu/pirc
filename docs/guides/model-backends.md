# Model backends

[User guides](README.md) · [All documentation](../README.md)

- **Models (gateway)**: model backends and their credentials live only on the gateway, which also **runs every model request**. Agents stay on their nodes and send requests over the node link (via a private, token-protected Unix socket from agent to node); the gateway resolves the backend, calls the model, and streams the reply back. Nodes and agents receive only a secret-free model catalog: no API key, OAuth token, endpoint URL or header. Because credentials are resolved per request, a changed key, a token refresh, a new login or a logout reaches running sessions on their next request; a settings change cancels requests in flight (except [reply detail](#reply-detail-chatgptcodex), which the next request picks up). Backends come from two sources:
  - **Settings → AI → Model providers and default model** (`$PIRC_STATE_DIR/backends/settings.json`, mode 0600, written atomically): subscription logins from the [pi-ai](https://github.com/earendil-works/pi/tree/main/packages/ai) version pirc's logins are ported from (`@mariozechner/pi-ai@0.73.1`: **GitHub Copilot** and **ChatGPT Plus/Pro (Codex)**; for Claude see [Claude](#claude)), API-key or keyless custom endpoints (`openai-completions`, `openai-responses`, `anthropic-messages`, legacy `openai-chat`), and the default model. See [Subscription logins](./model-backends.md#subscription-logins).
  - **`models.json`** (`PIRC_MODELS_FILE`, default `$PIRC_CONFIG_DIR/models.json`, i.e. `~/.config/.pirc/models.json`): `providers` and `defaultModel`, read-only in the web UI. Reference API keys with `apiKeyEnv`, `apiKeyFile`, or `apiKeyCommand` (resolved on the gateway). A file backend wins over a web backend with the same ID; the web default model wins over the file default. Send the gateway `SIGHUP` to reload the file. An invalid file is fatal at startup, and on reload it is logged and ignored.

  Endpoints must be reachable from the gateway (a model server that only listens on a node's `localhost` is not). Nodes have no provider settings of their own; `providers` and `defaultModel` in a node's `config.json` are ignored with a warning.

  To add a provider in the app, choose **Add a provider** and a preset. The **Base URL** starts as the preset's; change it for Ollama or LM Studio on another machine, or for a proxy in front of a service. The address is the one the Gateway connects to, so for a Gateway in Docker `localhost` is the Gateway's own container, not your computer. A proxy keeps the preset's API and must speak it, and the API key is sent to the address shown. **Find models** lists what the address serves. **Save** adds the chosen ones, at most 200 of them from one provider: all are chosen when 200 or fewer were found, only the preset's default model when there were more (none if the address does not list it). An endpoint that needs another API than its preset's, or more than 200 models, goes in `models.json`.

  To change which models a provider offers later, open its menu and choose **Edit models**. It lists what the address serves, using the saved API key, with the saved models chosen and listed first. A saved model the address no longer lists stays chosen, and says so, until you clear it. When the address cannot be listed, you can still remove saved models. Models that stay keep their saved settings and order, new ones follow them, and **Save** changes nothing else about the provider. If you remove the default model or the reader model, the app says so before it saves. To change the key, choose **Replace the API key**; an empty key is not accepted. `models.json` providers and accounts have no such menu.

## Built-in provider model lists

The model metadata was refreshed on **2026-12-23** from the published,
integrity-checked `@earendil-works/pi-ai@1.11.0` data files. OpenCode Zen and
Go use their separately pinned official live metadata. All existing provider IDs
are retained; only chat models using a transport pirc implements are included.
This metadata refresh does **not** replace the pinned OAuth/login implementation
or certify account access to every model. Existing configured models and defaults
are preserved. To adopt a new model, open the provider's menu and choose
**Edit models**.

Models that this release dropped but that their providers still serve stay in the
list; `scripts/catalog/retained.json` records why, model by model group. A model
a provider has retired is gone from the list. A session or a default model that
still names it keeps that name and is refused as unavailable until you choose
another; only the fallbacks you configured yourself (a pot's fallback models, or
a role's model patterns) take over.

The app shows such a model as **Unavailable** while its provider is served. When
nothing of the provider is served, because its account is signed out or the
provider is no longer set up, it shows **Not connected**. Until the model list
has been read, it says neither.

The catalog also carries each model's public price, for the usage page and pot
budgets. Some providers charge more for a long prompt: once the prompt, cached
tokens included, passes the threshold, the whole request is priced at the higher
rates. A budget sets aside the highest price a request can reach and settles at
the rate that applied.

A `cost` on a model in `models.json` is used in place of the catalog's and is
checked. An invalid one stops the Gateway at startup, and a reload keeps the
previous providers ([model prices](../deploy/gateway.md#model-backends)).

### Saved providers and the built-in list

A provider added from a preset follows the built-in list of the Gateway that
runs it. The Gateway applies the list each time it reads the saved settings and
leaves `settings.json` as it is, so an update needs no action and a rollback
reads the file as before.

- A model the list knows takes its current thinking levels, request
  compatibility and headers, and, on the preset's official endpoint, its API and
  base URL.
- Its context window, output limit and input types come from the list only where
  all three saved values are the ones an app wrote when it had none: 200,000,
  32,000 and text. Reasoning is then turned on if the list says the model
  reasons. An output limit of more than half the context window becomes 32,000
  or a quarter of the window, whichever is less. If any of the three differs,
  all of them are kept, including values the list itself gave when the provider
  was added.
- The key, endpoint, API, model selection and order, and names are kept. No model
  is added, and a model the list no longer has keeps its saved settings.
- **Edit models** keeps what was saved of the models that stay, not the values
  the list gave them when read, so a later list still applies to them.
- A thinking level that a model no longer offers is sent as the nearest one it
  has.

A provider whose preset an older app dropped when it replaced the key is taken
for that preset again when its ID is the preset's, its API and base URL are
exactly the preset's and its models hold nothing but their IDs and those
defaults. `models.json` providers are used exactly as written.

| Provider catalog        | Models |
| ----------------------- | -----: |
| `anthropic`             |     18 |
| `cerebras`              |      3 |
| `cloudflare-ai-gateway` |     50 |
| `cloudflare-workers-ai` |     14 |
| `deepseek`              |      2 |
| `fireworks`             |     73 |
| `github-copilot`        |     30 |
| `groq`                  |      7 |
| `huggingface`           |     97 |
| `kimi-coding`           |      6 |
| `minimax`               |      7 |
| `minimax-cn`            |      7 |
| `moonshotai`            |      6 |
| `moonshotai-cn`         |      6 |
| `openai`                |     39 |
| `openai-codex`          |     11 |
| `opencode`              |     83 |
| `opencode-go`           |     32 |
| `openrouter`            |    452 |
| `vercel-ai-gateway`     |    339 |
| `xai`                   |      4 |
| `xiaomi`                |      4 |
| `xiaomi-token-plan-ams` |      3 |
| `xiaomi-token-plan-cn`  |      3 |
| `xiaomi-token-plan-sgp` |      3 |
| `zai`                   |      3 |

Ollama and LM Studio expose models installed on the user's server, so their
presets discover that server rather than shipping a fixed model list. Custom
endpoints keep the models/API/base URL the user configured.

Known models on the official OpenRouter and Fireworks endpoints also retain their
per-model API routing (Chat Completions or Anthropic Messages). Custom proxies are
never redirected to an official service.

Maintainers can regenerate the data with:

```sh
bun scripts/model-catalog.ts --refresh-providers --refresh-opencode
bun scripts/model-catalog.ts --check
```

The refresh downloads public package data without installing or executing package
code; pirc has no dependency on the package. It re-fetches the version pinned in
`scripts/catalog/providers.json`. To move the pin, run
`python3 scripts/refresh-provider-catalog.py <version>` and then
`bun scripts/model-catalog.ts`; `scripts/catalog/README.md` says how to decide
what stays. Review `scripts/catalog/providers.json`, `scripts/catalog/retained.json`,
`scripts/catalog/opencode.json` and the generated Rust catalog together;
unsupported APIs are recorded in the pins.

## OpenCode Zen and Go

**Settings → AI → Model providers and default model** includes separate **OpenCode Zen** and **OpenCode Go** presets. The gateway ships a dated catalog and lists models from OpenCode's official endpoint when you choose **Find models** or **Edit models**. Updating the gateway refreshes the built-in choices for both Web and Android, and the settings of the [saved models](#saved-providers-and-the-built-in-list); existing saved model selections are retained. Choose **Edit models** in the provider's menu to add the new models you want to use.

On the preset's official endpoint, known models use their cataloged Chat Completions, Responses or Anthropic Messages API automatically. The legacy official `/zen/v1` and `/zen/go/v1` base URLs use current routes too. A custom proxy base URL keeps the API and endpoint you configured; it must support those selected models itself.

The built-in list includes live model IDs with verified OpenCode metadata and a supported wire API. Models needing Google's or Mistral's native API, and IDs lacking OpenCode metadata, are omitted. Input capabilities are limited to the text and image formats pirc supports. Catalog presence does not establish account access; real model calls are not exercised by automated tests.

## Subscription logins

Open **Settings → AI → Model providers and default model** and, under **Accounts**, choose **Sign in**. The gateway runs the login flow (ported from pi-ai) as a time-limited task (10 minutes) and shows its steps in the browser: the authorization link and instructions, device codes, questions (such as a GitHub Enterprise domain), and progress. Nothing needs a CLI on a node.

- **ChatGPT/Codex** uses a fixed `localhost` redirect URL. When your browser is not on the gateway machine, the final redirect page fails to load; copy that complete `http://localhost:…` URL from the address bar and paste it into the login card. It must carry the state from this login. Do not expose a callback port.
- **GitHub Copilot** uses a device code. pi-ai's login also **enables the policy for every GitHub Copilot model it knows** on your account, so the UI requires explicit consent first. Some models may still need enabling in Copilot itself.
- Tokens are refreshed on the gateway shortly before they expire, once for concurrent requests. **Log out** deletes the gateway's saved credentials and blocks new requests; it does not revoke the account upstream or recall content already sent.
- pi-ai's model catalog is not proof that your plan includes a model, and a built-in login is not a statement about each service's terms for third-party clients: check them yourself. Real logins and paid calls are not part of the automated tests.

## Reply detail (ChatGPT/Codex)

A signed-in **ChatGPT Plus/Pro (Codex)** account has a **Reply detail** setting under **Accounts**: **Low** (the default), **Medium** or **High**. The gateway sends it as the Responses `text.verbosity` of every request that uses the account, from Work, Chat, pots and subagents, and for `/recap`. The next request uses a new value, without a restart.

Internal requests whose output has a fixed shape and size always ask for low: session titles, the approval classifier, a pot's external content reader, and compaction and memory records.

The value is kept with the account in `settings.json` and removed when you log out. After a rollback to a gateway without this setting, the account and every provider still load; that gateway replies at low detail and forgets the value when it next renews the account's token. API-key providers, including OpenAI's own API, do not send this field.

## Claude

Use Claude with an API key from the Claude Console. pirc has no Claude subscription sign-in, because Anthropic does not permit third-party applications to offer one, and it refuses a subscription token (`sk-ant-oat…`) given as an API key, wherever it is configured.

If you signed in with a Claude subscription in an earlier version, the first start of this version erases the saved sign-in and says so in the Gateway's log. The default model, pots, schedules and conversations that used it say that the model is no longer available: choose another in the model picker, in the pot's settings or under **Default model**. Nothing is moved to another model by itself. An older version installed afterwards shows Claude as signed out, unless a backup taken before the update is restored with it: the updater does that when an update fails, and its snapshots keep the old sign-in until newer ones replace them.

Implementation references: [observational memory](../architecture/observational-memory.md) and [model backends and authentication](../architecture/backend-auth.md).
