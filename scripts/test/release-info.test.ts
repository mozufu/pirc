// scripts/release-info.ts against the real Rust validator and a local fake
// GitHub. Every refusal must leave the index file byte for byte as it was (P45).
import { afterAll, afterEach, beforeAll, describe, expect, it } from 'bun:test';
import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { releaseInfoBinary } from './release-info-bin.js';

const repo = path.resolve(import.meta.dir, '../..');
const script = path.join(repo, 'scripts/release-info.ts');
const fixtures = path.join(repo, 'fixtures/release-info');

type Json = Record<string, any>;
const cases = JSON.parse(readFileSync(path.join(fixtures, 'cases.json'), 'utf8')) as Json;
const validIndex = readFileSync(path.join(fixtures, 'index/valid.json'), 'utf8');
const validRelease = readFileSync(path.join(fixtures, 'release/valid.json'), 'utf8');

const emptyIndex = JSON.stringify({
  format: 1,
  updatedAt: '2026-12-01T00:00:00Z',
  releases: [],
  advisories: [],
});

// The fake GitHub answers for tag v0.12.2 by default; tests change what it says.
let apiRelease: Json;
let downloads: Map<string, string>;
function resetGithub(): void {
  apiRelease = {
    tag_name: 'v0.12.2',
    name: 'pirc 0.12.2',
    draft: false,
    immutable: true,
    prerelease: false,
    published_at: '2026-12-20T07:40:00Z',
    assets: [
      {
        name: 'pirc-release.json',
        digest: `sha256:${createHash('sha256').update(validRelease).digest('hex')}`,
      },
    ],
  };
  downloads = new Map([['/mozufu/pirc/releases/download/v0.12.2/pirc-release.json', validRelease]]);
}
/** Makes the fake GitHub serve `version` (and its release file) under the tag `v<version>`. */
function serve(version: string, prerelease: boolean): void {
  const file = validRelease.replaceAll('0.12.2', version);
  apiRelease = {
    ...apiRelease,
    tag_name: `v${version}`,
    name: `pirc ${version}`,
    prerelease,
    assets: [
      {
        name: 'pirc-release.json',
        digest: `sha256:${createHash('sha256').update(file).digest('hex')}`,
      },
    ],
  };
  downloads = new Map([[`/mozufu/pirc/releases/download/v${version}/pirc-release.json`, file]]);
}
const requests: string[] = [];
const server = Bun.serve({
  port: 0,
  fetch(request) {
    const { pathname } = new URL(request.url);
    requests.push(pathname);
    const tag = /^\/api\/repos\/mozufu\/pirc\/releases\/tags\/(.+)$/.exec(pathname)?.[1];
    if (tag === apiRelease.tag_name) return Response.json(apiRelease);
    const body = downloads.get(pathname);
    return body === undefined ? new Response('not found', { status: 404 }) : new Response(body);
  },
});
const githubBase = `http://127.0.0.1:${server.port}`;

let binary = '';
beforeAll(() => {
  binary = releaseInfoBinary(repo);
}, 600_000);
afterAll(() => {
  server.stop(true);
});

const dirs: string[] = [];
beforeAll(resetGithub);
afterEach(() => {
  resetGithub();
  for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});

function workdir(): string {
  const dir = mkdtempSync(path.join(tmpdir(), 'pirc-release-info-test-'));
  dirs.push(dir);
  return dir;
}

function indexFile(text: string): string {
  const file = path.join(workdir(), 'index.json');
  writeFileSync(file, text);
  return file;
}

async function script_(
  args: string[],
  cwd = repo,
): Promise<{ code: number; out: string; err: string }> {
  const child = Bun.spawn([process.execPath, script, ...args], {
    cwd,
    env: {
      ...process.env,
      PIRC_RELEASE_INFO_BIN: binary,
      PIRC_RELEASE_INFO_GITHUB_BASE: githubBase,
    },
    stdout: 'pipe',
    stderr: 'pipe',
  });
  const [out, err, code] = await Promise.all([
    new Response(child.stdout).text(),
    new Response(child.stderr).text(),
    child.exited,
  ]);
  return { code, out, err };
}

function read(file: string): Json {
  return JSON.parse(readFileSync(file, 'utf8')) as Json;
}

/** Applies a parse case's `set` / `remove` edits like the Rust and Dart harnesses do. */
function documentOf(testCase: Json): string {
  if (typeof testCase.text === 'string') return testCase.text;
  const document = JSON.parse(
    readFileSync(path.join(fixtures, cases.documents[testCase.document]), 'utf8'),
  ) as Json;
  const assign = (route: string, value: unknown) => {
    const segments = route.split('.');
    const last = segments.pop()!;
    let node: any = document;
    for (const segment of segments) node = node[segment];
    if (value === null) {
      delete node[last];
    } else {
      node[last] = value;
    }
  };
  for (const [route, value] of Object.entries((testCase.set ?? {}) as Json)) assign(route, value);
  for (const route of (testCase.remove ?? []) as string[]) assign(route, null);
  return JSON.stringify(document);
}

describe('check', () => {
  it('accepts the committed index', async () => {
    const result = await script_(['check']);
    expect(result.err).toBe('');
    expect(result.code).toBe(0);
  });

  it('accepts a valid index with its release file', async () => {
    const dir = workdir();
    const index = path.join(dir, 'index.json');
    const file = path.join(dir, 'pirc-release.json');
    writeFileSync(index, validIndex);
    writeFileSync(file, validRelease);
    const result = await script_(['check', index, file]);
    expect(result.code).toBe(0);
    expect(result.out).toContain('1 release file(s)');
  });

  it('checks the files named relative to the current directory', async () => {
    const dir = workdir();
    mkdirSync(path.join(dir, 'release'));
    writeFileSync(path.join(dir, 'release/index.json'), '{}');
    expect((await script_(['check', 'release/index.json'], dir)).code).toBe(1);

    writeFileSync(path.join(dir, 'release/index.json'), validIndex);
    writeFileSync(path.join(dir, 'pirc-release.json'), validRelease);
    const result = await script_(['check', 'release/index.json', 'pirc-release.json'], dir);
    expect(result.err).toBe('');
    expect(result.out).toContain('1 release file(s)');
  });

  it('refuses a release file the index disagrees with', async () => {
    const dir = workdir();
    const index = path.join(dir, 'index.json');
    const file = path.join(dir, 'pirc-release.json');
    writeFileSync(index, emptyIndex);
    writeFileSync(file, validRelease);
    const result = await script_(['check', index, file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('is not listed');
  });

  // Every parse case of the shared fixtures: accepted ones pass, each bad one is refused.
  for (const testCase of cases.parse as Json[]) {
    it(`${testCase.document} fixture: ${testCase.name}`, async () => {
      const dir = workdir();
      const file = path.join(
        dir,
        testCase.document === 'index' ? 'index.json' : 'pirc-release.json',
      );
      writeFileSync(file, documentOf(testCase));
      const index = path.join(dir, 'index.json');
      if (testCase.document === 'release') writeFileSync(index, validIndex);
      const args = testCase.document === 'index' ? [index] : [index, file];
      const result = await script_(['check', ...args]);
      if (testCase.expect.ok) {
        if (testCase.expect.needsNewerVersion) {
          // A reader tolerates unknown values; the owner's check treats them as typos.
          expect(result.code).toBe(1);
          expect(result.err).toContain('does not know');
          expect((await script_(['check', '--allow-unknown', ...args])).code).toBe(0);
        } else {
          expect(result.err).toBe('');
          expect(result.code).toBe(0);
        }
      } else {
        expect(result.code).toBe(1);
        expect(result.err).toContain(testCase.expect.error);
      }
    });
  }
});

describe('add-release', () => {
  it('adds a published immutable release as supported, newest first', async () => {
    const file = indexFile(emptyIndex);
    const result = await script_(['add-release', 'v0.12.2', '--index', file]);
    expect(result.err).toBe('');
    expect(result.code).toBe(0);
    const index = read(file);
    expect(index.releases).toEqual([
      {
        version: '0.12.2',
        tag: 'v0.12.2',
        publishedAt: '2026-12-20T07:40:00Z',
        status: 'supported',
        prerelease: false,
        summary: { en: 'pirc 0.12.2' },
      },
    ]);
    expect(Date.parse(index.updatedAt)).toBeGreaterThan(Date.parse('2026-12-01T00:00:00Z'));
    expect((await script_(['check', file])).code).toBe(0);
  });

  it('takes published_at from the GitHub API and the summary from flags', async () => {
    serve('0.12.2-rc.1', true);
    apiRelease.published_at = '2026-12-21T01:02:03Z';
    const file = indexFile(emptyIndex);
    const result = await script_([
      'add-release',
      'v0.12.2-rc.1',
      '--index',
      file,
      '--summary-en',
      'Fixes it.',
      '--summary-zh-TW',
      '已修正。',
    ]);
    expect(result.err).toBe('');
    const [entry] = read(file).releases;
    expect(entry.prerelease).toBe(true);
    expect(entry.publishedAt).toBe('2026-12-21T01:02:03Z');
    expect(entry.summary).toEqual({ en: 'Fixes it.', 'zh-TW': '已修正。' });
  });

  it('adds a staged version as a pre-release and a stable one as not', async () => {
    for (const [version, flag] of [
      ['0.12.2-dev.3', true],
      ['0.12.2-alpha.1', true],
      ['0.12.2-beta.1', true],
      ['0.12.2-rc.1', true],
      ['0.12.2', false],
    ] as const) {
      serve(version, flag);
      const file = indexFile(emptyIndex);
      const result = await script_(['add-release', `v${version}`, '--index', file]);
      expect(result.err).toBe('');
      expect(result.code).toBe(0);
      const [entry] = read(file).releases;
      expect(entry.version).toBe(version);
      expect(entry.prerelease).toBe(flag);
      expect((await script_(['check', file])).code).toBe(0);
    }
  });

  it("refuses a release whose GitHub flag does not follow its version's stage", async () => {
    for (const [version, flag, reason] of [
      ['0.12.2-rc.1', false, 'not a pre-release'],
      ['0.12.2', true, 'a pre-release'],
    ] as const) {
      serve(version, flag);
      const file = indexFile(emptyIndex);
      const result = await script_(['add-release', `v${version}`, '--index', file]);
      expect(result.code).toBe(1);
      expect(result.err).toContain(reason);
      expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
    }
  });

  it('refuses a tag that is not a release version before asking GitHub', async () => {
    const file = indexFile(emptyIndex);
    for (const tag of [
      'v0.12.2-dev',
      'v0.12.2-dev.0',
      'v0.12.2-foo.1',
      'v0.12.2-rc.1.2',
      'v0.12.2+x',
    ]) {
      const result = await script_(['add-release', tag, '--index', file]);
      expect(result.code, tag).toBe(1);
      expect(result.err, tag).toContain('is not a release tag');
      expect(requests).not.toContain(`/api/repos/mozufu/pirc/releases/tags/${tag}`);
    }
    expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
  });

  it('refuses a mutable release and writes nothing', async () => {
    apiRelease.immutable = false;
    const file = indexFile(emptyIndex);
    const result = await script_(['add-release', 'v0.12.2', '--index', file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('not an immutable release');
    expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
  });

  it('refuses a release that is not reported as immutable at all', async () => {
    delete apiRelease.immutable;
    requests.length = 0;
    const file = indexFile(emptyIndex);
    const result = await script_(['add-release', 'v0.12.2', '--index', file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('not an immutable release');
    expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
    // It never got as far as downloading the release file.
    expect(requests.some((request) => request.includes('/releases/download/'))).toBe(false);
  });

  it('refuses a draft', async () => {
    apiRelease.draft = true;
    const file = indexFile(emptyIndex);
    expect((await script_(['add-release', 'v0.12.2', '--index', file])).code).toBe(1);
    expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
  });

  it('refuses a release file that disagrees with the tag, writing nothing', async () => {
    // GitHub's v0.12.3 carries the release file of 0.12.2.
    apiRelease.tag_name = 'v0.12.3';
    downloads.set('/mozufu/pirc/releases/download/v0.12.3/pirc-release.json', validRelease);
    const file = indexFile(emptyIndex);
    const result = await script_(['add-release', 'v0.12.3', '--index', file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('is not listed');
    expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
  });

  it('refuses a release file with a foreign link, writing nothing', async () => {
    const foreign = validRelease.replace('github.com/mozufu', 'example.com/mozufu');
    apiRelease.assets[0].digest = `sha256:${createHash('sha256').update(foreign).digest('hex')}`;
    downloads.set('/mozufu/pirc/releases/download/v0.12.2/pirc-release.json', foreign);
    const file = indexFile(emptyIndex);
    const result = await script_(['add-release', 'v0.12.2', '--index', file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('foreign_url');
    expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
  });

  it('refuses a release file that does not match the digest GitHub reports', async () => {
    apiRelease.assets[0].digest = `sha256:${'0'.repeat(64)}`;
    const file = indexFile(emptyIndex);
    const result = await script_(['add-release', 'v0.12.2', '--index', file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain("GitHub's digest");
    expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
  });

  it('refuses a release without pirc-release.json', async () => {
    apiRelease.assets = [];
    const file = indexFile(emptyIndex);
    const result = await script_(['add-release', 'v0.12.2', '--index', file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('no pirc-release.json');
  });

  it('refuses a tag GitHub does not know', async () => {
    const file = indexFile(emptyIndex);
    const result = await script_(['add-release', 'v9.9.9', '--index', file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('404');
    expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
  });

  it('refuses a tag that is not v<version>', async () => {
    const file = indexFile(emptyIndex);
    expect((await script_(['add-release', '0.12.2', '--index', file])).code).toBe(1);
    expect(requests).not.toContain('/api/repos/mozufu/pirc/releases/tags/0.12.2');
  });

  it('refuses to add the same version twice', async () => {
    const file = indexFile(emptyIndex);
    expect((await script_(['add-release', 'v0.12.2', '--index', file])).code).toBe(0);
    const once = readFileSync(file, 'utf8');
    const result = await script_(['add-release', 'v0.12.2', '--index', file]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('duplicate_version');
    expect(readFileSync(file, 'utf8')).toBe(once);
  });
});

describe('add-advisory', () => {
  const flags = [
    '--id',
    'PIRC-2026-0009',
    '--kind',
    'security',
    '--severity',
    'high',
    '--component',
    'node',
    '--component',
    'gateway',
    '--affected',
    '0.11.0..0.12.2',
    '--affected',
    '..0.2.0',
    '--fixed-in',
    '0.12.2',
    '--title-en',
    'Sandbox problem',
    '--summary-en',
    'Update to 0.12.2.',
    '--summary-zh-TW',
    '請更新到 0.12.2。',
    '--action',
    'update_now',
  ];

  it('adds an advisory from flags', async () => {
    const file = indexFile(emptyIndex);
    const result = await script_(['add-advisory', '--index', file, ...flags]);
    expect(result.err).toBe('');
    expect(result.code).toBe(0);
    const [advisory] = read(file).advisories;
    expect(advisory).toMatchObject({
      id: 'PIRC-2026-0009',
      kind: 'security',
      severity: 'high',
      components: ['node', 'gateway'],
      affected: [{ from: '0.11.0', before: '0.12.2' }, { before: '0.2.0' }],
      fixedIn: '0.12.2',
      title: { en: 'Sandbox problem' },
      summary: { en: 'Update to 0.12.2.', 'zh-TW': '請更新到 0.12.2。' },
      action: 'update_now',
      state: 'active',
    });
    expect(advisory.publishedAt).toMatch(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
  });

  it('adds an advisory from a JSON file', async () => {
    const dir = workdir();
    const advisoryFile = path.join(dir, 'advisory.json');
    writeFileSync(
      advisoryFile,
      JSON.stringify({
        id: 'PIRC-2026-0010',
        kind: 'security',
        severity: 'critical',
        components: ['node'],
        affected: [{ before: '9.9.9' }],
        title: { en: 'Chromium exploited' },
        summary: { en: 'Update Chromium.' },
        action: 'workaround',
        workaround: { en: 'Update Chromium to 131.' },
      }),
    );
    const file = indexFile(emptyIndex);
    const result = await script_(['add-advisory', '--index', file, '--file', advisoryFile]);
    expect(result.err).toBe('');
    expect(read(file).advisories[0].workaround).toEqual({ en: 'Update Chromium to 131.' });
  });

  for (const [what, change, reason] of [
    ['a kind this version does not know', ['--kind', 'legal'], 'kind must be one of'],
    ['a component it does not know', ['--component', 'app-watch'], 'component must be one of'],
    ['a range that is not a range', ['--affected', '0.12.2'], 'from..before'],
    ['a version that is not SemVer', ['--affected', '0.11..0.12'], 'invalid_field'],
    ['a workaround without text', ['--action', 'workaround'], 'workaround'],
  ] as const) {
    it(`refuses ${what}, writing nothing`, async () => {
      const file = indexFile(emptyIndex);
      const result = await script_(['add-advisory', '--index', file, ...flags, ...change]);
      expect(result.code).toBe(1);
      expect(result.err).toContain(reason);
      expect(readFileSync(file, 'utf8')).toBe(emptyIndex);
    });
  }

  it('refuses a second advisory with the same id', async () => {
    const file = indexFile(emptyIndex);
    expect((await script_(['add-advisory', '--index', file, ...flags])).code).toBe(0);
    const once = readFileSync(file, 'utf8');
    const result = await script_(['add-advisory', '--index', file, ...flags]);
    expect(result.code).toBe(1);
    expect(result.err).toContain('duplicate_advisory');
    expect(readFileSync(file, 'utf8')).toBe(once);
  });
});

describe('retract-advisory and withdraw', () => {
  it('retracts an advisory without deleting it', async () => {
    const file = indexFile(validIndex);
    const result = await script_(['retract-advisory', 'PIRC-2026-0003', '--index', file]);
    expect(result.err).toBe('');
    const index = read(file);
    expect(index.advisories).toHaveLength(2);
    expect(index.advisories[0].state).toBe('retracted');
    expect(index.advisories[1].state).toBe('active');
    expect(Date.parse(index.updatedAt)).toBeGreaterThan(Date.parse('2026-12-20T08:00:00Z'));
  });

  it('refuses an unknown or already retracted advisory', async () => {
    const file = indexFile(validIndex);
    expect((await script_(['retract-advisory', 'NOPE', '--index', file])).code).toBe(1);
    expect((await script_(['retract-advisory', 'PIRC-2026-0003', '--index', file])).code).toBe(0);
    const once = readFileSync(file, 'utf8');
    const again = await script_(['retract-advisory', 'PIRC-2026-0003', '--index', file]);
    expect(again.code).toBe(1);
    expect(again.err).toContain('already retracted');
    expect(readFileSync(file, 'utf8')).toBe(once);
  });

  it('withdraws a release', async () => {
    const file = indexFile(validIndex);
    const result = await script_(['withdraw', '0.12.2', '--index', file]);
    expect(result.err).toBe('');
    const index = read(file);
    expect(index.releases[0].status).toBe('withdrawn');
    expect(index.releases[1].status).toBe('deprecated');
  });

  it('refuses an unknown or already withdrawn version', async () => {
    const file = indexFile(validIndex);
    expect((await script_(['withdraw', '9.9.9', '--index', file])).code).toBe(1);
    expect((await script_(['withdraw', '0.12.2', '--index', file])).code).toBe(0);
    expect((await script_(['withdraw', '0.12.2', '--index', file])).code).toBe(1);
  });

  it('never moves updatedAt backwards', async () => {
    const future = validIndex.replace('2026-12-20T08:00:00Z', '2099-01-01T00:00:00Z');
    const file = indexFile(future);
    expect((await script_(['withdraw', '0.12.2', '--index', file])).code).toBe(0);
    expect(read(file).updatedAt).toBe('2099-01-01T00:00:01Z');
  });
});

describe('an index that is already invalid', () => {
  it('is not rewritten by any command', async () => {
    const broken = validIndex.replace('"id": "PIRC-2026-0004"', '"id": "PIRC-2026-0003"');
    for (const args of [
      ['withdraw', '0.12.2'],
      ['retract-advisory', 'PIRC-2026-0003'],
    ]) {
      const file = indexFile(broken);
      const result = await script_([...args, '--index', file]);
      expect(result.code).toBe(1);
      expect(result.err).toContain('duplicate_advisory');
      expect(readFileSync(file, 'utf8')).toBe(broken);
    }
  });

  it('is refused by every editing command and by check, whatever the command would add (P45)', async () => {
    // Two advisories that share an id; add-release needs an index without the release.
    const broken = JSON.parse(validIndex) as Json;
    broken.advisories[1].id = broken.advisories[0].id;
    const withoutRelease = JSON.stringify({ ...broken, releases: [] });
    const text = JSON.stringify(broken);
    const commands = [
      ['add-release', 'v0.12.2'],
      [
        'add-advisory',
        ...['--id', 'PIRC-2026-0009', '--kind', 'bug', '--severity', 'low'],
        ...['--component', 'node', '--affected', '..0.2.0'],
        ...['--title-en', 'A', '--summary-en', 'B', '--action', 'update'],
      ],
      ['retract-advisory', broken.advisories[0].id],
      ['withdraw', '0.12.2'],
    ];
    for (const args of commands) {
      const before = args[0] === 'add-release' ? withoutRelease : text;
      const file = indexFile(before);
      const result = await script_([...args, '--index', file]);
      expect(result.code, args[0]).toBe(1);
      expect(result.err, args[0]).toContain('duplicate_advisory');
      expect(readFileSync(file, 'utf8'), args[0]).toBe(before);
    }
    const checked = await script_(['check', indexFile(text)]);
    expect(checked.code).toBe(1);
    expect(checked.err).toContain('duplicate_advisory');
  });

  it('is reported as unreadable when it is not JSON', async () => {
    const file = indexFile('not json');
    const result = await script_(['withdraw', '0.12.2', '--index', file]);
    expect(result.code).toBe(1);
    expect(readFileSync(file, 'utf8')).toBe('not json');
  });
});

describe('usage', () => {
  it('refuses an unknown command', async () => {
    const result = await script_(['publish']);
    expect(result.code).toBe(1);
    expect(result.err).toContain('usage');
  });
});
