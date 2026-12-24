/**
 * The model catalog the Rust gateway embeds (crates/pirc-providers/catalog.json),
 * generated from the committed pins in scripts/catalog/ (see its README.md);
 * no package is installed or run for it.
 *
 * Only providers whose every model uses a wire API the gateway implements are
 * kept (the others could be neither presets nor OAuth catalogs). `cost` (US
 * dollars per million tokens, with its prompt-length `tiers`) is kept for the
 * usage ledger. Models the pinned release dropped but that are still served are
 * merged in from retained.json, and each provider's default model
 * (defaults.json) is listed first. OpenCode uses a separate pinned
 * live-catalog snapshot; --refresh-opencode explicitly refreshes it, and
 * --refresh-providers re-fetches the pinned pi-ai data. Base URLs moved since
 * the pinned release are rewritten through BASE_URL_MOVES.
 *
 *   bun scripts/model-catalog.ts          write the snapshot
 *   bun scripts/model-catalog.ts --check  fail when the snapshot is stale
 */
import { readFileSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { refreshOpenCodeCatalog } from './opencode-catalog.ts';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const output = path.join(root, 'crates/pirc-providers/catalog.json');
const pinPath = (name: string) => path.join(root, 'scripts/catalog', name);
const openCodePath = pinPath('opencode.json');
const readPin = (file: string) => JSON.parse(readFileSync(file, 'utf8'));

export const SUPPORTED_APIS: ReadonlySet<string> = new Set([
  'anthropic-messages',
  'openai-completions',
  'openai-responses',
  'openai-codex-responses',
]);

type CatalogModel = Record<string, unknown> & { api: string };

/** `provider -> api -> [old, new]` base URL moves applied to the snapshot. */
export const BASE_URL_MOVES: Readonly<
  Record<string, Readonly<Record<string, readonly [string, string]>>>
> = {
  // OpenCode moved Zen/Go from `/zen/...` to per-API `/inference/...` paths.
  'opencode-go': {
    'openai-completions': [
      'https://opencode.ai/zen/go/v1',
      'https://opencode.ai/inference/go/openai/v1',
    ],
    'anthropic-messages': [
      'https://opencode.ai/zen/go',
      'https://opencode.ai/inference/go/anthropic',
    ],
  },
};

function moveBaseUrl(provider: string, model: Record<string, unknown>): Record<string, unknown> {
  const move = BASE_URL_MOVES[provider]?.[String(model.api)];
  return move && model.baseUrl === move[0] ? { ...model, baseUrl: move[1] } : model;
}

/**
 * Providers whose price page puts a prompt that *reaches* a tier's limit in that
 * tier, where the pinned data's `inputTokensAbove` means strictly longer.
 */
const INCLUSIVE_TIERS: ReadonlySet<string> = new Set(['xai']);

function rates(value: unknown): Record<string, number> | undefined {
  if (!value || typeof value !== 'object') return undefined;
  const source = value as Record<string, unknown>;
  const keys = ['input', 'output', 'cacheRead', 'cacheWrite'];
  if (!keys.every((key) => typeof source[key] === 'number' && source[key] >= 0)) return undefined;
  return Object.fromEntries(keys.map((key) => [key, source[key] as number]));
}

/** One prompt-length tier; a malformed one fails the generation. */
function tier(provider: string, value: unknown) {
  const above = (value as { inputTokensAbove?: unknown } | null)?.inputTokensAbove;
  const prices = rates(value);
  if (!prices || typeof above !== 'number' || !Number.isInteger(above) || above <= 0) {
    throw new Error(`Invalid price tier for ${provider}`);
  }
  // A round limit is the page's "from"; an upstream correction would not be round.
  const inclusive = INCLUSIVE_TIERS.has(provider) && above % 1000 === 0;
  return { inputTokensAbove: inclusive ? above - 1 : above, ...prices };
}

/** A catalog price, or nothing when the source has none. */
function price(provider: string, cost: unknown): { cost: Record<string, unknown> } | undefined {
  const base = rates(cost);
  if (!base) return undefined;
  const source = (cost as { tiers?: unknown }).tiers ?? [];
  if (!Array.isArray(source)) throw new Error(`Invalid price tiers for ${provider}`);
  const tiers = source
    .map((value) => tier(provider, value))
    .sort((a, b) => a.inputTokensAbove - b.inputTokensAbove);
  if (new Set(tiers.map((entry) => entry.inputTokensAbove)).size !== tiers.length) {
    throw new Error(`Two price tiers share a limit for ${provider}`);
  }
  return { cost: { ...base, ...(tiers.length ? { tiers } : {}) } };
}

/**
 * The pinned release sends the `developer` role to OpenAI's own API only, and
 * its data no longer says so model by model. The Rust transport asks every
 * other endpoint for that role unless the entry says it does not take it.
 */
export function withInstructionRole(model: CatalogModel): CatalogModel {
  const compat = (model.compat ?? {}) as Record<string, unknown>;
  if (
    model.api !== 'openai-completions' ||
    model.provider === 'openai' ||
    String(model.baseUrl).includes('api.openai.com') ||
    compat.supportsDeveloperRole !== undefined
  )
    return model;
  return { ...model, compat: { ...compat, supportsDeveloperRole: false } };
}

/** A group of models that the pinned release dropped and pirc still offers. */
export interface RetainedGroup {
  provider: string;
  reason: string;
  evidence: string[];
  checked: string;
  source: string;
  models: CatalogModel[];
}

/**
 * `upstream` followed by the retained models of `provider` that it lacks: a
 * model that comes back upstream replaces its retained entry.
 */
export function withRetained(
  provider: string,
  upstream: CatalogModel[],
  groups: readonly RetainedGroup[],
): CatalogModel[] {
  const present = new Set(upstream.map((model) => model.id));
  const kept = groups
    .filter((group) => group.provider === provider)
    .flatMap((group) => group.models)
    .filter((model) => !present.has(model.id));
  return [...upstream, ...kept];
}

/** Fails on a retained entry that says too little or could not be served. */
export function checkRetained(
  groups: readonly RetainedGroup[],
  providers: readonly string[],
): void {
  const seen = new Set<string>();
  for (const group of groups) {
    const at = `retained.json, ${group.provider}`;
    if (!providers.includes(group.provider)) throw new Error(`${at}: not a pinned provider`);
    if (!group.reason || !group.evidence?.length || !group.source)
      throw new Error(`${at}: a reason, evidence and source are required`);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(group.checked ?? ''))
      throw new Error(`${at}: the date it was checked is required`);
    for (const model of group.models) {
      const name = `${group.provider}/${String(model.id)}`;
      if (model.provider !== group.provider || !SUPPORTED_APIS.has(model.api))
        throw new Error(`${at}: ${name} belongs to another provider or has no transport`);
      if (seen.has(name)) throw new Error(`${at}: ${name} is listed twice`);
      seen.add(name);
    }
  }
}

/** Where an entry in thinking.json comes from. */
interface Grounds {
  reason: string;
  evidence: string[];
  checked: string;
}

/** Levels that a maker's pinned entry hides and its documentation describes. */
export interface ThinkingOverride extends Grounds {
  provider: string;
  id: string;
  thinkingLevelMap: Record<string, string>;
}

/** OpenCode models that are a maker's model `id` under another ID. */
export interface ThinkingAlias extends Grounds {
  maker: string;
  id: string;
  models: string[];
}

export interface ThinkingData {
  overrides: ThinkingOverride[];
  aliases: ThinkingAlias[];
}

/**
 * `models` with the overrides of `provider` applied to their thinking maps. It
 * fails when the entry is gone, or when the pin has come to name a level that
 * an override also names: the override must then be looked at again.
 */
export function withThinkingOverrides(
  provider: string,
  models: CatalogModel[],
  overrides: readonly ThinkingOverride[],
): CatalogModel[] {
  let result = models;
  for (const override of overrides.filter((entry) => entry.provider === provider)) {
    const at = `thinking.json, ${provider}/${override.id}`;
    const found = result.find((model) => model.id === override.id);
    if (!found) throw new Error(`${at}: no such model to override`);
    const map = (found.thinkingLevelMap ?? {}) as Record<string, string | null>;
    for (const level of Object.keys(override.thinkingLevelMap)) {
      if (typeof map[level] === 'string')
        throw new Error(`${at}: the pin names ${level} now; check the override and drop it`);
    }
    const thinkingLevelMap = { ...map, ...override.thinkingLevelMap };
    result = result.map((model) => (model === found ? { ...found, thinkingLevelMap } : model));
  }
  return result;
}

/** Fails on an entry without its grounds, or one that points at nothing. */
export function checkThinking(
  thinking: ThinkingData,
  providers: readonly string[],
  models: (provider: string) => CatalogModel[],
): void {
  for (const entry of [...thinking.overrides, ...thinking.aliases]) {
    const at = `thinking.json, ${entry.id}`;
    if (
      !entry.reason ||
      !entry.evidence?.length ||
      !/^\d{4}-\d{2}-\d{2}$/.test(entry.checked ?? '')
    )
      throw new Error(`${at}: a reason, evidence and the date it was checked are required`);
  }
  for (const { provider } of thinking.overrides) {
    if (!providers.includes(provider))
      throw new Error(`thinking.json: ${provider} is not a pinned provider`);
  }
  for (const { maker, id } of thinking.aliases) {
    if (!models(maker).some((model) => model.id === id))
      throw new Error(`thinking.json: the alias target ${maker}/${id} is gone`);
  }
}

/**
 * The makers whose own request format OpenCode takes. An OpenCode model that a
 * maker's pinned catalog lists under the same ID and API takes the maker's
 * thinking settings, so a new model needs no list here.
 */
const THINKING_MAKERS = ['anthropic', 'openai', 'deepseek', 'xiaomi'] as const;

/** The `compat` flags that say how thinking is asked for. */
const THINKING_FLAGS = ['forceAdaptiveThinking', 'thinkingFormat'] as const;

/**
 * `model` with its maker's thinking settings: the `thinkingLevelMap` in place
 * of the carried-over one, a map that the maker lacks included, and the
 * thinking flags of `compat`. Nothing else of the maker's entry is taken.
 */
function withMakerThinking(
  model: Record<string, unknown>,
  models: (provider: string) => CatalogModel[],
  aliases: readonly ThinkingAlias[],
): Record<string, unknown> {
  const alias = aliases.find((entry) => entry.models.includes(String(model.id)));
  const id = alias?.id ?? model.id;
  const makers = alias ? [alias.maker] : THINKING_MAKERS;
  const source = makers
    .flatMap((maker) => models(maker))
    .find((own) => own.id === id && own.api === model.api);
  if (!source) return model;
  const result = { ...model };
  if (source.thinkingLevelMap) result.thinkingLevelMap = source.thinkingLevelMap;
  else delete result.thinkingLevelMap;
  const compat = (source.compat ?? {}) as Record<string, unknown>;
  const flags = THINKING_FLAGS.filter((key) => compat[key]).map((key) => [key, compat[key]]);
  if (flags.length) result.compat = { ...(model.compat as object), ...Object.fromEntries(flags) };
  return result;
}

/** Each provider's default model (defaults.json). */
export interface Defaults {
  checked: string;
  models: Record<string, string>;
}

/**
 * The catalog with every provider's default model first and the others in
 * their order: whoever has no chosen model takes the first one. It fails when
 * a provider has no default, a default has no provider, or the model is gone,
 * so that new pins cannot change a default unnoticed.
 */
export function withDefaultsFirst<T extends Record<string, unknown>>(
  catalog: Record<string, T[]>,
  defaults: Defaults,
): Record<string, T[]> {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(defaults.checked ?? ''))
    throw new Error('defaults.json: the date it was checked is required');
  for (const provider of Object.keys(defaults.models)) {
    if (!catalog[provider]) throw new Error(`defaults.json: ${provider} is not in the catalog`);
  }
  return Object.fromEntries(
    Object.entries(catalog).map(([provider, models]) => {
      const id = defaults.models[provider];
      if (!id) throw new Error(`defaults.json: ${provider} has no default model`);
      const found = models.find((model) => model.id === id);
      if (!found) throw new Error(`defaults.json: ${provider}/${id} is not in the catalog`);
      return [provider, [found, ...models.filter((model) => model !== found)]];
    }),
  );
}

export function snapshot(
  version: string,
  providers: readonly string[],
  models: (provider: string) => CatalogModel[],
  openCode: Record<string, CatalogModel[]> = readPin(openCodePath).providers,
  thinking: ThinkingData = { overrides: [], aliases: [] },
  defaults?: Defaults,
): string {
  checkThinking(thinking, providers, models);
  const own = (provider: string) =>
    withThinkingOverrides(provider, models(provider), thinking.overrides);
  const kept: Record<string, Record<string, unknown>[]> = {};
  for (const provider of [...new Set([...providers, ...Object.keys(openCode)])].sort()) {
    const entries = openCode[provider] ?? own(provider);
    const legacy = new Map(models(provider).map((model) => [String(model.id), model]));
    if (!entries.length || !entries.every((model) => SUPPORTED_APIS.has(model.api))) continue;
    kept[provider] = entries.map(({ cost, ...rest }) => {
      const model: Record<string, unknown> = { ...rest, ...(price(provider, cost) ?? {}) };
      const old = legacy.get(String(model.id));
      if (old && openCode[provider] && old.api === model.api) {
        // Retain pi-ai's tested wire compatibility, without retaining stale limits.
        for (const key of ['compat', 'headers', 'thinkingLevelMap']) {
          if (old[key])
            model[key] =
              key === 'compat' ? { ...(old[key] as object), ...(model[key] as object) } : old[key];
        }
      }
      return moveBaseUrl(
        provider,
        openCode[provider] ? withMakerThinking(model, own, thinking.aliases) : model,
      );
    });
  }
  const listed = defaults ? withDefaultsFirst(kept, defaults) : kept;
  return `${JSON.stringify({ piAi: version, providers: listed })}\n`;
}

if (import.meta.main) {
  if (process.argv.includes('--refresh-opencode')) {
    if (process.argv.includes('--check'))
      throw new Error('Refresh and --check are mutually exclusive');
    const { format, resolveConfig } = await import('prettier');
    const pin = await refreshOpenCodeCatalog();
    const formatted = await format(JSON.stringify(pin, null, 2), {
      ...(await resolveConfig(openCodePath)),
      filepath: openCodePath,
    });
    writeFileSync(openCodePath, formatted);
  }
  if (process.argv.includes('--refresh-providers')) {
    if (process.argv.includes('--check'))
      throw new Error('Refresh and --check are mutually exclusive');
    execFileSync('python3', [path.join(root, 'scripts/refresh-provider-catalog.py')], {
      stdio: 'inherit',
    });
  }
  const providerPin = readPin(pinPath('providers.json'));
  // OpenCode's models come from opencode.json; this only adds their compatibility data.
  const compatPin = readPin(pinPath('opencode-compat.json'));
  const retained = readPin(pinPath('retained.json')).groups as RetainedGroup[];
  const version = providerPin.version as string;
  checkRetained(retained, Object.keys(providerPin.providers));
  const text = snapshot(
    version,
    Object.keys(providerPin.providers),
    (provider) => {
      const pinned = providerPin.providers[provider] as CatalogModel[] | undefined;
      if (!pinned) return compatPin.providers[provider] ?? [];
      return withRetained(provider, pinned.map(withInstructionRole), retained);
    },
    readPin(openCodePath).providers,
    readPin(pinPath('thinking.json')) as ThinkingData,
    readPin(pinPath('defaults.json')) as Defaults,
  );
  if (process.argv.includes('--check')) {
    let current = '';
    try {
      current = readFileSync(output, 'utf8');
    } catch {
      /* reported below */
    }
    if (current !== text) {
      console.error(
        `${path.relative(root, output)} is stale; run bun scripts/model-catalog.ts (pi-ai ${version})`,
      );
      process.exit(1);
    }
  } else {
    writeFileSync(output, text);
    console.log(`${path.relative(root, output)}: pi-ai ${version}, ${text.length} bytes`);
  }
}
