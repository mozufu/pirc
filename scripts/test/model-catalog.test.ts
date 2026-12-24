import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { openCodeCatalog, pinnedOpenCodeCatalog } from '../opencode-catalog.ts';
import {
  checkRetained,
  snapshot,
  withDefaultsFirst,
  withInstructionRole,
  withRetained,
  withThinkingOverrides,
  type RetainedGroup,
  type ThinkingData,
} from '../model-catalog.ts';

type Metadata = Parameters<typeof openCodeCatalog>[0];
type SourceModel = Metadata[string]['models'][string];

/** The entry with `id`; fails the test when it is missing. */
function entry<T extends { id?: unknown }>(entries: T[], id: string): T {
  const found = entries.find((m) => m.id === id);
  assert(found, `missing entry ${id}`);
  return found;
}

const base = 'https://opencode.ai/inference/openai/v1';
const model = (npm: string, extra: Partial<SourceModel> = {}): SourceModel => ({
  name: 'Test model',
  reasoning: true,
  provider: { npm, api: npm === '@ai-sdk/anthropic' ? base.replace('openai', 'anthropic') : base },
  limit: { context: 1000000, output: 128000 },
  modalities: { input: ['text', 'image', 'pdf'] },
  ...extra,
});
function sources(): Metadata {
  return {
    opencode: {
      npm: '@ai-sdk/openai-compatible',
      api: base,
      models: {
        chat: model('@ai-sdk/openai-compatible', { interleaved: { field: 'reasoning_content' } }),
        responses: model('@ai-sdk/openai'),
        anthropic: model('@ai-sdk/anthropic'),
        google: model('@ai-sdk/google'),
      },
    },
    'opencode-go': {
      npm: '@ai-sdk/openai-compatible',
      api: base.replace('/inference/', '/inference/go/'),
      models: {},
    },
  };
}
const live = () =>
  Object.fromEntries(
    ['opencode', 'opencode-go'].map((p) => [
      p,
      {
        data: ['responses', 'chat', 'anthropic', 'google', 'unknown', 'chat'].map((id) => ({ id })),
      },
    ]),
  );

test('OpenCode keeps native protocols and normalizes Anthropic paths on the correct plan', () => {
  const { providers, omitted } = openCodeCatalog(sources(), live());
  for (const p of ['opencode', 'opencode-go']) {
    const [anthropic, chat, responses] = providers[p];
    const root =
      p === 'opencode' ? 'https://opencode.ai/inference' : 'https://opencode.ai/inference/go';
    assert.deepEqual(
      providers[p].map((m) => m.id),
      ['anthropic', 'chat', 'responses'],
    );
    assert.equal(anthropic.api, 'anthropic-messages');
    assert.equal(anthropic.baseUrl, `${root}/anthropic`);
    assert.equal(responses.api, 'openai-responses');
    assert.equal(chat.api, 'openai-completions');
    assert.equal(responses.baseUrl, `${root}/openai/v1`);
    assert.equal(chat.contextWindow, 1000000);
    assert.equal(chat.maxTokens, 128000);
    assert.deepEqual(chat.input, ['text', 'image']);
    assert.deepEqual(chat.compat, { requiresReasoningContentOnAssistantMessages: true });
    assert.deepEqual(
      omitted[p].map((m) => m.id),
      ['google', 'unknown'],
    );
  }
});

test('models absent from the official live list are not advertised', () => {
  const metadata = sources();
  metadata.opencode.models.removed = model('@ai-sdk/openai');
  const result = openCodeCatalog(metadata, live());
  assert(!result.providers.opencode.some((m) => m.id === 'removed'));
});

test('source endpoints and limits fail closed instead of guessing request metadata', () => {
  const changes: ((m: SourceModel) => void)[] = [
    (m) => {
      m.provider = { ...m.provider, api: 'https://other.example/v1' };
    },
    (m) => {
      m.limit.output = 0;
    },
    (m) => {
      m.limit.context = 1.5;
    },
    (m) => {
      m.modalities.input = ['audio'];
    },
  ];
  for (const change of changes) {
    const metadata = sources();
    change(metadata.opencode.models.chat);
    assert.throws(() => openCodeCatalog(metadata, live()));
  }
});

test('snapshot preserves same-API compatibility while replacing stale limits', () => {
  const previous = {
    id: 'chat',
    api: 'openai-completions',
    cost: {},
    contextWindow: 10,
    compat: { thinkingFormat: 'deepseek' },
    thinkingLevelMap: { high: 'high' },
  };
  const fresh = openCodeCatalog(sources(), live()).providers;
  const generated = snapshot(
    'test',
    ['other', 'opencode'],
    (p) => (p === 'other' ? [{ ...previous, id: 'other' }] : p === 'opencode' ? [previous] : []),
    fresh,
  );
  const result = JSON.parse(generated) as { providers: Record<string, Record<string, unknown>[]> };
  const chat = entry(result.providers.opencode, 'chat');
  assert.equal(chat.contextWindow, 1000000);
  assert.deepEqual(chat.compat, {
    thinkingFormat: 'deepseek',
    requiresReasoningContentOnAssistantMessages: true,
  });
  assert.deepEqual(chat.thinkingLevelMap, { high: 'high' });
  assert(!('cost' in chat));
  assert.equal(result.providers.other[0].contextWindow, 10);
  assert(!('thinkingLevelMap' in entry(fresh.opencode, 'chat')));
  assert.equal(
    snapshot(
      'test',
      ['other', 'opencode'],
      (p) => (p === 'other' ? [{ ...previous, id: 'other' }] : p === 'opencode' ? [previous] : []),
      fresh,
    ),
    generated,
  );
});

test('a protocol change does not carry old API-specific compatibility', () => {
  const fresh = openCodeCatalog(sources(), live()).providers;
  const result = JSON.parse(
    snapshot(
      'test',
      ['opencode'],
      () => [
        {
          id: 'anthropic',
          api: 'openai-completions',
          compat: { thinkingFormat: 'qwen' },
        },
      ],
      fresh,
    ),
  );
  assert(!('compat' in entry(result.providers.opencode, 'anthropic')));
});

test('pinning records source hashes and explicit unsupported omissions', () => {
  const data = {
    metadata: JSON.stringify(sources()),
    ...Object.fromEntries(Object.entries(live()).map(([p, d]) => [p, JSON.stringify(d)])),
  };
  const pin = pinnedOpenCodeCatalog(data, '2026-10-20');
  assert.equal(pin.sources.length, 3);
  assert(pin.sources.every((s) => /^[a-f0-9]{64}$/.test(s.sha256)));
  assert.equal(pin.updated, '2026-10-20');
  assert.equal(pin.omitted['opencode-go'].length, 2);
});

test('the committed catalog has new Go models with all three supported wire APIs', () => {
  const pin = JSON.parse(
    readFileSync(new URL('../catalog/opencode.json', import.meta.url), 'utf8'),
  ) as {
    providers: Record<string, { id: string; api: string }[]>;
    omitted: Record<string, { id: string }[]>;
  };
  const byId = new Map(pin.providers['opencode-go'].map((m) => [m.id, m]));
  assert.equal(byId.get('gpt-6-luna')?.api, 'openai-responses');
  assert.equal(byId.get('claude-haiku-5-5')?.api, 'anthropic-messages');
  assert.equal(byId.get('deepseek-v4.1-flash')?.api, 'openai-completions');
  assert(!byId.has('glm-5'));
  assert(!byId.has('gemini-4-argon'));
  assert(pin.omitted['opencode-go'].some((m) => m.id === 'gemini-4-argon'));
});

test('providers are listed in order, with OpenCode merged in', () => {
  const chat = [{ id: 'chat', api: 'openai-completions' }];
  const generated = JSON.parse(
    snapshot('test', ['zai', 'openai'], () => chat, { opencode: chat }),
  ) as { providers: Record<string, unknown> };
  assert.deepEqual(Object.keys(generated.providers), ['openai', 'opencode', 'zai']);
});

test('price tiers are kept in order, and a limit that is reached counts for xAI', () => {
  const rates = { input: 1, output: 2, cacheRead: 0.1, cacheWrite: 0 };
  const priced = (id: string, limits: number[]) => ({
    id,
    api: 'openai-completions',
    cost: { ...rates, tiers: limits.map((inputTokensAbove) => ({ inputTokensAbove, ...rates })) },
  });
  const models: Record<string, ReturnType<typeof priced>[]> = {
    openai: [priced('two', [512000, 272000]), priced('none', [])],
    xai: [priced('round', [200000]), priced('exact', [199999])],
  };
  const catalog = JSON.parse(
    snapshot('test', Object.keys(models), (provider) => models[provider] ?? [], {}),
  ) as { providers: Record<string, { cost: { tiers?: { inputTokensAbove: number }[] } }[]> };
  const limits = (provider: string) =>
    catalog.providers[provider].map((m) => m.cost.tiers?.map((t) => t.inputTokensAbove));
  assert.deepEqual(limits('openai'), [[272000, 512000], undefined]);
  assert.deepEqual(limits('xai'), [[199999], [199999]]);
});

test('a malformed price tier fails the generation', () => {
  const rates = { input: 1, output: 2, cacheRead: 0.1, cacheWrite: 0 };
  for (const tiers of [
    [{ inputTokensAbove: 0, ...rates }],
    [{ inputTokensAbove: 1000, input: 1 }],
    [
      { inputTokensAbove: 1000, ...rates },
      { inputTokensAbove: 1000, ...rates },
    ],
  ]) {
    const model = { id: 'm', api: 'openai-completions', cost: { ...rates, tiers } };
    assert.throws(() => snapshot('test', ['openai'], () => [model], {}));
  }
});

const group = (models: RetainedGroup['models']): RetainedGroup => ({
  provider: 'groq',
  reason: 'still served',
  evidence: ['https://example.com'],
  checked: '2026-12-23',
  source: 'release@1',
  models,
});
const served = (id: string, extra: Record<string, unknown> = {}) => ({
  id,
  provider: 'groq',
  api: 'openai-completions',
  ...extra,
});

test('retained models follow the pinned ones, and a returning model wins', () => {
  const upstream = [served('new'), served('back', { name: 'fresh' })];
  const retained = [group([served('old'), served('back', { name: 'stale' })])];
  const merged = withRetained('groq', upstream, retained);
  assert.deepEqual(
    merged.map((m) => [m.id, m.name]),
    [
      ['new', undefined],
      ['back', 'fresh'],
      ['old', undefined],
    ],
  );
  assert.deepEqual(withRetained('openai', upstream, retained), upstream);
});

test('a retained group without its grounds, or without a transport, fails', () => {
  const good = group([served('old')]);
  checkRetained([good], ['groq']);
  for (const bad of [
    { ...good, provider: 'nobody', models: [] },
    { ...good, reason: '' },
    { ...good, evidence: [] },
    { ...good, checked: 'recently' },
    group([served('old', { api: 'mistral-conversations' })]),
    group([served('old', { provider: 'openai' })]),
    group([served('old'), served('old')]),
  ]) {
    assert.throws(() => checkRetained([bad], ['groq']), JSON.stringify(bad));
  }
});

test('only OpenAI is asked for the developer role unless the data says otherwise', () => {
  const role = (model: Record<string, unknown>) =>
    (
      withInstructionRole({ api: 'openai-completions', ...model }).compat as
        | { supportsDeveloperRole?: boolean }
        | undefined
    )?.supportsDeveloperRole;
  const groq = { provider: 'groq', baseUrl: 'https://api.groq.com/openai/v1' };
  assert.equal(role(groq), false);
  assert.equal(role({ ...groq, compat: { supportsDeveloperRole: true } }), true);
  assert.equal(role({ ...groq, api: 'openai-responses' }), undefined);
  assert.equal(role({ provider: 'openai', baseUrl: 'https://api.openai.com/v1' }), undefined);
});

test('the committed catalog holds every retained model', () => {
  const read = <T>(file: string) =>
    JSON.parse(readFileSync(new URL(file, import.meta.url), 'utf8')) as T;
  const { groups } = read<{ groups: RetainedGroup[] }>('../catalog/retained.json');
  const catalog = read<{ providers: Record<string, { id: string }[]> }>(
    '../../crates/pirc-providers/catalog.json',
  ).providers;
  for (const { provider, models } of groups) {
    for (const model of models) entry(catalog[provider], String(model.id));
  }
});

test("an OpenCode model takes its maker's thinking settings by ID and API", () => {
  const settings = {
    thinkingLevelMap: { off: null },
    compat: { forceAdaptiveThinking: true, supportsStrictTools: true },
    contextWindow: 1,
    cost: { input: 1, output: 2, cacheRead: 0, cacheWrite: 0 },
  };
  const claude = { id: 'claude-next', api: 'anthropic-messages' };
  const gpt = { id: 'gpt-next', api: 'openai-responses' };
  const plain = { id: 'claude-plain', api: 'anthropic-messages' };
  const moved = { id: 'gpt-moved', api: 'openai-completions' };
  const other = { id: 'grok-next', api: 'openai-responses' };
  const unlisted = { id: 'gpt-only-here', api: 'openai-responses' };
  const carried = { thinkingLevelMap: { xhigh: 'max' } };
  const makers: Record<string, Record<string, unknown>[]> = {
    anthropic: [{ ...claude, ...settings }, plain],
    openai: [
      { ...gpt, thinkingLevelMap: { off: 'none' } },
      { ...moved, ...settings, api: 'openai-responses' },
    ],
    xai: [{ ...other, ...settings }],
  };
  const generated = JSON.parse(
    snapshot(
      'test',
      Object.keys(makers),
      (provider) =>
        provider === 'opencode'
          ? [claude, gpt, plain, moved, unlisted].map((m) => ({ ...m, ...carried }))
          : ((makers[provider] ?? []) as { api: string }[]),
      { opencode: [claude, gpt, plain, moved, other, unlisted] },
    ),
  ) as { providers: Record<string, unknown[]> };
  assert.deepEqual(generated.providers.opencode, [
    { ...claude, thinkingLevelMap: { off: null }, compat: { forceAdaptiveThinking: true } },
    { ...gpt, thinkingLevelMap: { off: 'none' } },
    // A maker that needs no settings drops the carried-over ones.
    plain,
    // Another API, another maker and no maker's entry leave the model alone.
    { ...moved, ...carried },
    other,
    { ...unlisted, ...carried },
  ]);
});

type Committed = {
  providers: Record<string, Record<string, unknown>[]>;
};
const committed = (file: string) =>
  JSON.parse(readFileSync(new URL(file, import.meta.url), 'utf8')) as Committed;
const aliases = (
  JSON.parse(
    readFileSync(new URL('../catalog/thinking.json', import.meta.url), 'utf8'),
  ) as ThinkingData
).aliases;
/** The maker's entry a model takes its thinking settings from, from the catalog. */
const makersEntry = (catalog: Committed['providers'], model: Record<string, unknown>) => {
  const alias = aliases.find((a) => a.models.includes(String(model.id)));
  const makers = alias
    ? catalog[alias.maker]
    : [...catalog.anthropic, ...catalog.openai, ...catalog.deepseek, ...catalog.xiaomi];
  return makers.find((m) => m.id === (alias?.id ?? model.id) && m.api === model.api);
};
const flag = (model: Record<string, unknown>, key: string) =>
  (model.compat as Record<string, unknown> | undefined)?.[key];

test("every committed OpenCode model of a maker has the maker's thinking settings", () => {
  const catalog = committed('../../crates/pirc-providers/catalog.json').providers;
  for (const provider of ['opencode', 'opencode-go']) {
    let listed = 0;
    for (const model of catalog[provider]) {
      const own = makersEntry(catalog, model);
      if (!own) continue;
      listed += 1;
      const at = `${provider}/${String(model.id)}`;
      assert.deepEqual(model.thinkingLevelMap, own.thinkingLevelMap, at);
      assert.equal(flag(model, 'forceAdaptiveThinking'), flag(own, 'forceAdaptiveThinking'), at);
      assert.equal(flag(model, 'thinkingFormat'), flag(own, 'thinkingFormat'), at);
    }
    assert(listed, `no maker's model in ${provider}`);
  }
});

const grounds = { reason: 'why', evidence: ['https://example.com'], checked: '2026-12-24' };
const override = {
  ...grounds,
  provider: 'deepseek',
  id: 'flash',
  thinkingLevelMap: { medium: 'high' },
};
const flash = (medium: string | null) => ({
  id: 'flash',
  api: 'openai-completions',
  thinkingLevelMap: { low: 'low', medium, high: 'high' },
});

test('an override fills a level the pin hides, and fails once the pin names it', () => {
  const [fixed] = withThinkingOverrides('deepseek', [flash(null)], [override]);
  assert.deepEqual(fixed.thinkingLevelMap, { low: 'low', medium: 'high', high: 'high' });
  assert.deepEqual(withThinkingOverrides('other', [flash(null)], [override]), [flash(null)]);
  for (const named of ['high', 'medium']) {
    assert.throws(
      () => withThinkingOverrides('deepseek', [flash(named)], [override]),
      /the pin names medium now/,
    );
  }
  assert.throws(() => withThinkingOverrides('deepseek', [], [override]), /no such model/);
});

test('an alias gives OpenCode models the overridden settings of another ID', () => {
  const thinking: ThinkingData = {
    overrides: [override],
    aliases: [{ ...grounds, maker: 'deepseek', id: 'flash', models: ['v4.1-flash'] }],
  };
  const maker = { ...flash(null), compat: { thinkingFormat: 'deepseek', supportsStore: false } };
  const listed = { id: 'v4.1-flash', api: 'openai-completions', compat: { keep: true } };
  const generate = (data: ThinkingData, makers = [maker]) =>
    snapshot(
      'test',
      ['deepseek'],
      (provider) => (provider === 'deepseek' ? makers : []),
      { opencode: [listed] },
      data,
    );
  const result = JSON.parse(generate(thinking)) as { providers: Record<string, unknown[]> };
  const thinkingLevelMap = { low: 'low', medium: 'high', high: 'high' };
  assert.deepEqual(result.providers.deepseek, [{ ...maker, thinkingLevelMap }]);
  assert.deepEqual(result.providers.opencode, [
    { ...listed, compat: { keep: true, thinkingFormat: 'deepseek' }, thinkingLevelMap },
  ]);
  const [alias] = thinking.aliases;
  for (const bad of [
    { ...thinking, aliases: [{ ...alias, id: 'gone' }] },
    { ...thinking, aliases: [{ ...alias, reason: '' }] },
    { ...thinking, overrides: [{ ...override, evidence: [] }] },
    { ...thinking, overrides: [{ ...override, provider: 'nobody' }] },
  ]) {
    assert.throws(() => generate(bad), /thinking\.json/, JSON.stringify(bad));
  }
});

test('every committed OpenCode DeepSeek V4.1 Flash asks for thinking as DeepSeek does', () => {
  const catalog = committed('../../crates/pirc-providers/catalog.json').providers;
  const maker = entry(catalog.deepseek as { id: string }[], 'deepseek-flash') as Record<
    string,
    unknown
  >;
  assert.equal((maker.thinkingLevelMap as Record<string, unknown>).medium, 'high');
  for (const provider of ['opencode', 'opencode-go']) {
    const models = catalog[provider].filter((m) => String(m.id).startsWith('deepseek-v4.1-flash'));
    assert(models.length);
    for (const model of models) {
      const at = `${provider}/${String(model.id)}`;
      assert.equal(flag(model, 'thinkingFormat'), 'deepseek', at);
      assert.deepEqual(model.thinkingLevelMap, maker.thinkingLevelMap, at);
    }
  }
});

test('the default model leads its provider and the others keep their order', () => {
  const listed = (...ids: string[]) => ids.map((id) => ({ id, api: 'openai-completions' }));
  const models: Record<string, ReturnType<typeof listed>> = {
    openai: listed('a', 'b', 'c'),
    zai: listed('d'),
  };
  const defaults = { checked: '2026-12-24', models: { openai: 'b', zai: 'd' } };
  const generate = (data: typeof defaults) =>
    snapshot('test', ['openai', 'zai'], (provider) => models[provider] ?? [], {}, undefined, data);
  const result = JSON.parse(generate(defaults)) as { providers: Record<string, { id: string }[]> };
  assert.deepEqual(
    result.providers.openai.map((m) => m.id),
    ['b', 'a', 'c'],
  );
  assert.deepEqual(result.providers.zai, listed('d'));
  for (const [bad, message] of [
    [{ openai: 'b' }, /zai has no default model/],
    [{ openai: 'gone', zai: 'd' }, /openai\/gone is not in the catalog/],
    [{ openai: 'b', zai: 'd', xai: 'e' }, /xai is not in the catalog/],
  ] as const) {
    assert.throws(() => generate({ ...defaults, models: bad as typeof defaults.models }), message);
  }
  assert.throws(() => withDefaultsFirst({}, { checked: 'today', models: {} }), /date/);
});

test('every committed provider lists its default model first', () => {
  const defaults = JSON.parse(
    readFileSync(new URL('../catalog/defaults.json', import.meta.url), 'utf8'),
  ) as { models: Record<string, string> };
  const catalog = committed('../../crates/pirc-providers/catalog.json').providers;
  assert.deepEqual(
    Object.fromEntries(Object.entries(catalog).map(([p, models]) => [p, models[0].id])),
    defaults.models,
  );
});

test('the committed OpenCode models keep the carried-over compatibility data', () => {
  const compat = committed('../catalog/opencode-compat.json').providers;
  const catalog = committed('../../crates/pirc-providers/catalog.json').providers;
  for (const [provider, carried] of Object.entries(compat)) {
    let applied = 0;
    for (const old of carried) {
      const model = catalog[provider].find((m) => m.id === old.id && m.api === old.api);
      if (!model) continue;
      applied += 1;
      // The maker's thinking settings replace the carried-over map.
      if (!makersEntry(catalog, model))
        assert.deepEqual(model.thinkingLevelMap, old.thinkingLevelMap, `${provider}/${old.id}`);
      for (const [key, value] of Object.entries((old.compat ?? {}) as object)) {
        assert.deepEqual((model.compat as Record<string, unknown>)[key], value);
      }
    }
    assert(applied, `no carried-over data applies to ${provider}`);
  }
});
