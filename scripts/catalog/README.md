# Model catalog pins

`scripts/model-catalog.ts` generates `crates/pirc-providers/catalog.json` from the files here. It needs no package and no network.

| File                   | Content                                                                                                                                                          |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `providers.json`       | Model data of the `@earendil-works/pi-ai` version named in the file, with the integrity of its tarball.                                                          |
| `retained.json`        | Models that a later release dropped and pirc still offers (below).                                                                                               |
| `opencode.json`        | OpenCode's live model list (below).                                                                                                                              |
| `opencode-compat.json` | Request compatibility data for OpenCode models, carried over from `@mariozechner/pi-ai` 0.73.1, which the Rust transports port. It does not change on a refresh. |

`python3 scripts/refresh-provider-catalog.py` re-fetches the pinned version of `providers.json`; give a version to move the pin. The package is read as data only.

## Moving the pin

A release can ask more of the transports than the data says: compare the new `api`, `compat` and `thinkingLevelMap` values with what `crates/pirc-llm` handles before committing it. The generator adds `supportsDeveloperRole: false` to Chat Completions entries outside OpenAI's own API, because the release sends that role to OpenAI only without saying so in its data.

The refresh prints every model that the new release dropped and `retained.json` does not keep. Keep a model while its provider still serves it according to the provider's own pages, or while pirc refers to it; drop it when the provider has retired it or nothing shows it is served. When the evidence conflicts, keep it.

## Default models

`defaults.json` names one model of every provider, with the date it was chosen; the owner decides it. The generator lists that model first in its provider and leaves the others in their order. A conversation, pot or app form with no chosen model takes the first model of the first provider, so this is the model used when the owner has chosen no default model. Discovery for a preset also puts it first, ahead of the endpoint's own list, which is otherwise in name order. The list a user wrote in `models.json`, or a backend saved earlier, keeps its own order.

The generator fails when a provider has no entry, an entry has no provider, or the model is no longer in the catalog. After moving a pin, look at newer models as well: nothing changes a default by itself.

## Retained models

Each group in `retained.json` names one provider, the reason its models stay, the pages that show it (`{id}` stands for a model's ID), the date they were read and the release the entries were copied from, unchanged. The generator lists them after the provider's pinned models, and a model that returns upstream replaces its retained entry. Remove an entry when the provider retires the model.

## OpenCode catalog snapshot

`opencode.json` is pinned separately because OpenCode's live catalog changes between pi-ai package releases. It records the refresh date, SHA-256 hashes of three public source documents, the converted models, and every omitted live model ID with its reason.

Sources:

- [models.dev metadata](https://models.dev/api.json): model names, limits, input capabilities and SDK/API selection from its OpenCode provider entries.
- [OpenCode Zen model IDs](https://opencode.ai/inference/v1/models).
- [OpenCode Go model IDs](https://opencode.ai/inference/go/v1/models).
- [Official API endpoints](https://opencode.ai/v2/docs/console/models/) and [Go endpoints](https://opencode.ai/v2/docs/console/go/).

Refresh explicitly from the repository root:

```sh
bun scripts/model-catalog.ts --refresh-opencode
bun scripts/model-catalog.ts --check
bun test scripts/test/model-catalog.test.ts
cargo test --locked -p pirc-providers
```

Normal generation and CI checks are offline. Review changed models, protocols and omissions, update the catalog-count test and the OpenCode entries of the backend conformance snapshot, and run the Linux conformance gate before release. The snapshot refresh does not change other providers or the pinned OAuth catalogs.

Only live IDs with OpenCode metadata enter the catalog. A Go ID missing from its models.dev entry can use Zen's same-ID metadata; its inference route remains on Go. The converter rejects unknown endpoint origins/paths and invalid limits. Unsupported native wire APIs and missing metadata are listed in `omitted`, without guessing limits or silently routing them through Chat Completions. Unsupported PDF, video and audio inputs are not advertised.

The gateway normalizes Anthropic base URLs because its adapter appends `/v1/messages`. The request compatibility and thinking maps in `opencode-compat.json` are applied only to same-ID, same-API models. Protocol changes drop old API-specific flags. New `reasoning_content` interleaving metadata is preserved. Real provider authentication, plan availability and paid inference remain manual acceptance checks.

The live list names no thinking settings. OpenCode takes an Anthropic, OpenAI, DeepSeek or Xiaomi request in the maker's own format, so a model that the pinned `anthropic`, `openai`, `deepseek` or `xiaomi` catalog lists under the same ID and `api` takes that entry's `thinkingLevelMap` (in place of the carried-over map) and the `forceAdaptiveThinking` and `thinkingFormat` flags; no other flag, price or limit. Nothing has to be listed for a new model. A model its maker's catalog does not have keeps the carried-over data, and so do other makers' models: whether OpenCode takes their format is not established.

Two measurements on OpenCode Go, on 2026-12-24, decide the last two makers:

- `mimo-v2.6-pro` thought when a request had no `thinking` field, and did not with `thinking: {"type": "disabled"}`, Xiaomi's own form. So Xiaomi is a maker. Only this entry was measured; the others follow it. Xiaomi documents no `reasoning_effort` for Chat Completions, and the DeepSeek form pirc sends carries `high` there, as it did before and does on Xiaomi's own API.
- `grok-4.7` ran a request without `reasoning` at high effort and `reasoning: {"effort": "none"}` at low. xAI's entry has `off: null`, which would send no field and so think at high with thinking off. xAI is therefore not a maker, and the carried-over data stays. A backend saved from a preset takes the current settings of the models it lists, without a save.

`thinking.json` holds the two exceptions, each with its reason, pages and the date they were read. An alias names OpenCode models that are a maker's model under another ID. An override adds a level that the pin hides and the maker documents; the pin itself is not edited. The generator fails when the model an entry points at is gone, or when the pin has come to name an overridden level.
