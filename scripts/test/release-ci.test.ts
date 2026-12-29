import { afterEach, beforeAll, expect, it } from 'bun:test';
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import {
  assetNames,
  checkAssetSet,
  createFlags,
  draft,
  finalizeAssets,
  type Gh,
  releaseNotes,
  releaseTag,
  requireGreenCheck,
  requireLightweightTag,
  requireMinorLineApiVersion,
  requireSchemaFixtures,
  REQUIRED_WORKFLOWS,
} from '../release-ci.js';
import {
  RELEASE_FILE,
  SUMS_FILE,
  checkNativeDocs,
  copyNativeDocs,
  parseSums,
  readFacts,
  requireDraft,
  requireImageDigests,
  schemaPath,
  sha256Hex,
  validateReleaseFile,
  verifyApiAssets,
  verifyDownloadedAssets,
  type Facts,
} from '../release-files.js';
import { TARGETS } from '../release-target.js';
import { releaseInfoBinary } from './release-info-bin.js';

const repo = path.resolve(import.meta.dir, '../..');

// The Rust validator is the code the Gateway reads the file with.
beforeAll(() => {
  process.env.PIRC_RELEASE_INFO_BIN = releaseInfoBinary(repo);
}, 600_000);

const dirs: string[] = [];
afterEach(() => dirs.splice(0).forEach((dir) => rmSync(dir, { recursive: true, force: true })));

it('keeps the deployment and design docs but excludes the screenshot tree from native archives', () => {
  const out = mkdtempSync(path.join(tmpdir(), 'pirc-archive-'));
  dirs.push(out);
  const name = 'pirc-v1.2.3-linux-arm64';
  copyNativeDocs(repo, path.join(out, name));
  const tar = Bun.spawnSync(['tar', '-czf', 'archive.tar.gz', name], { cwd: out });
  expect(tar.exitCode).toBe(0);
  const listed = Bun.spawnSync(['tar', '-tzf', 'archive.tar.gz'], { cwd: out });
  expect(listed.exitCode).toBe(0);
  const files = listed.stdout.toString().split('\n');
  expect(files).toContain(`${name}/docs/deploy/reverse-proxy.md`);
  expect(files).toContain(`${name}/docs/design/README.md`);
  expect(files.some((file) => file.startsWith(`${name}/docs/design/screenshots/`))).toBe(false);
  expect(() => checkNativeDocs(name, files)).not.toThrow();
  expect(() => checkNativeDocs(name, [...files, `${name}/docs/design/screenshots/a.png`])).toThrow(
    'Design screenshots',
  );
  expect(() => checkNativeDocs(name, [])).toThrow('deployment documentation');
});

it('requires an exact version tag and its reviewed dated changelog entry', () => {
  expect(releaseTag('v0.7.0', '0.7.0')).toBe('v0.7.0');
  for (const tag of ['main', 'v0.7.1', 'v0.7.0-beta', 'v0.7.0\nmalicious', '0.7.0', 'V0.7.0'])
    expect(() => releaseTag(tag, '0.7.0')).toThrow();
  // The tag of a staged version carries the stage; the stage of another version does not do.
  for (const staged of ['0.11.0-dev.1', '0.11.0-alpha.2', '0.11.0-beta.3', '0.11.0-rc.4']) {
    expect(releaseTag(`v${staged}`, staged)).toBe(`v${staged}`);
    expect(() => releaseTag('v0.11.0', staged)).toThrow();
    expect(() => releaseTag(`v${staged}`, '0.11.0')).toThrow();
  }
  for (const version of ['0.11.0-dev', '0.11.0-dev.0', '0.11.0-dev.01', '0.11.0-foo.1', '0.11.0+x'])
    expect(() => releaseTag(`v${version}`, version)).toThrow();
  const text =
    '## [Unreleased]\n\nFuture\n\n## [0.7.0] - 2026-10-18\n\nReviewed notes.\n\n## [0.6.1] - 2026-10-17\n\nOld.';
  expect(releaseNotes(text, '0.7.0')).toBe('Reviewed notes.\n');
  expect(() => releaseNotes(text, '0.7.1')).toThrow('Missing');
  expect(() => releaseNotes('## [0.7.0] - 2026-10-18\n\n## [0.6.1]', '0.7.0')).toThrow('empty');
});

it('finds the dated changelog entry of a staged version and none for its release', () => {
  const text =
    '## [0.11.0-rc.1] - 2026-12-09\n\nCandidate notes.\n\n## [0.11.0-dev.1] - 2026-12-01\n\nDev notes.\n\n## [0.10.0] - 2026-10-25\n\nOld.';
  expect(releaseNotes(text, '0.11.0-rc.1')).toBe('Candidate notes.\n');
  expect(releaseNotes(text, '0.11.0-dev.1')).toBe('Dev notes.\n');
  // A staged version never matches the heading of another stage or of the stable release.
  for (const other of ['0.11.0', '0.11.0-rc.2', '0.11.0-alpha.1', '0.11.0-dev.10'])
    expect(() => releaseNotes(text, other)).toThrow('Missing');
  expect(() => releaseNotes(text, '0.11.0-dev')).toThrow();
});

it('does not accept a green PR, other commit, branch or incomplete main check', () => {
  const green = { head_sha: 'abc', head_branch: 'main', event: 'push', conclusion: 'success' };
  expect(() => requireGreenCheck([green], 'abc', 'check.yml')).not.toThrow();
  const dispatched = { ...green, event: 'workflow_dispatch' };
  expect(() => requireGreenCheck([dispatched], 'abc', 'client.yml')).not.toThrow();
  expect(() =>
    requireGreenCheck([{ ...dispatched, conclusion: 'failure' }, green], 'abc', 'client.yml'),
  ).toThrow();
  for (const wrong of [
    { ...green, head_sha: 'old' },
    { ...green, head_branch: 'feature' },
    { ...green, event: 'pull_request' },
    { ...green, event: 'schedule' },
    { ...green, conclusion: 'failure' },
    { ...green, conclusion: null },
  ])
    expect(() => requireGreenCheck([wrong], 'abc', 'check.yml')).toThrow('must pass');
  expect(() => requireGreenCheck([], 'abc', 'check.yml')).toThrow();
  expect(() =>
    requireGreenCheck([{ ...green, conclusion: 'failure' }, green], 'abc', 'check.yml'),
  ).toThrow();
});

it('requires the client workflow for every release, which ships the macOS app', () => {
  expect(REQUIRED_WORKFLOWS).toEqual(['check.yml', 'client.yml']);
});

const version = '0.7.0';
const commit = 'abcdef0123456789abcdef0123456789abcdef01';
const facts: Facts = {
  apiVersion: 2,
  nodeProtocol: 22,
  schema: {
    gateway: { target: 1135, from: [1134, 1135] },
    node: { target: 2104, from: [2104] },
  },
  rewrites: [],
  chromiumMinimum: '131.0.6778.0',
};

/** Fake final assets, each with its own bytes. */
function assetsDir(android: boolean, forVersion = version): string {
  const dir = mkdtempSync(path.join(tmpdir(), 'pirc-release-ci-'));
  dirs.push(dir);
  for (const name of assetNames(forVersion, android))
    writeFileSync(path.join(dir, name), `bytes of ${name}`);
  return dir;
}

function copyDir(from: string): string {
  const dir = mkdtempSync(path.join(tmpdir(), 'pirc-release-ci-'));
  dirs.push(dir);
  for (const name of readdirSync(from))
    writeFileSync(path.join(dir, name), readFileSync(path.join(from, name)));
  return dir;
}

function finalized(
  android: boolean,
  built: { name: string; digest?: string | null }[] = [],
  forVersion = version,
) {
  const dir = assetsDir(android, forVersion);
  finalizeAssets(dir, { version: forVersion, android, commit, facts, built });
  return dir;
}

it('checks the exact asset set, including the optional APK', () => {
  for (const android of [false, true]) {
    const dir = assetsDir(android);
    const names = assetNames(version, android).sort();
    expect(checkAssetSet(dir, version, android)).toEqual(names);
    writeFileSync(path.join(dir, names[0]!), '');
    expect(() => checkAssetSet(dir, version, android)).toThrow('Empty');
    writeFileSync(path.join(dir, 'local-secret.env'), 'never release');
    expect(() => checkAssetSet(dir, version, android)).toThrow('Unexpected/missing');
    rmSync(path.join(dir, 'local-secret.env'));
    rmSync(path.join(dir, names[0]!));
    expect(() => checkAssetSet(dir, version, android)).toThrow('Unexpected/missing');
  }
});

it('every release has the macOS app: without it nothing is written or passes the check', () => {
  const app = `pirc-app-v${version}-macos-arm64.zip`;
  for (const android of [false, true]) {
    expect(assetNames(version, android)).toContain(app);
    const dir = assetsDir(android);
    rmSync(path.join(dir, app));
    expect(() => finalizeAssets(dir, { version, android, commit, facts, built: [] })).toThrow(
      'Unexpected/missing',
    );
    // A draft that serves no app, as `verify-draft` looks at it.
    const served = finalized(android);
    rmSync(path.join(served, app));
    expect(() =>
      verifyDownloadedAssets({
        downloaded: served,
        assetNames: assetNames(version, android),
        built: [],
      }),
    ).toThrow(`missing [${app}]`);
  }
});

it('writes SHA256SUMS over the assets and the release file, and a release file the Gateway parses', () => {
  for (const android of [false, true]) {
    const dir = finalized(android);
    const names = [...assetNames(version, android), RELEASE_FILE].sort();
    const sums = parseSums(readFileSync(path.join(dir, SUMS_FILE), 'utf8'));
    expect([...sums.keys()]).toEqual(names);
    for (const [name, hash] of sums)
      expect(hash).toBe(sha256Hex(readFileSync(path.join(dir, name))));

    const file = JSON.parse(readFileSync(path.join(dir, RELEASE_FILE), 'utf8'));
    expect(file).toMatchObject({
      format: 1,
      version,
      tag: `v${version}`,
      commit,
      url: `https://github.com/mozufu/pirc/releases/tag/v${version}`,
      apiVersion: 2,
      nodeProtocol: 22,
      chromiumMinimum: '131.0.6778.0',
      images: [],
    });
    expect(file.assets.map((a: any) => a.platform).sort()).toEqual(
      android
        ? ['android', 'linux-arm64', 'linux-x86_64', 'macos-app', 'macos-arm64', 'web']
        : ['linux-arm64', 'linux-x86_64', 'macos-app', 'macos-arm64', 'web'],
    );
    for (const asset of file.assets) {
      const bytes = readFileSync(path.join(dir, asset.name));
      expect(asset.size).toBe(bytes.length);
      expect(asset.sha256).toBe(sha256Hex(bytes));
    }
    // The same Rust code the Gateway uses accepts it (strict fields, URL, hashes, Chromium).
    validateReleaseFile(path.join(dir, RELEASE_FILE));
  }
});

it('lists built images with their digests and the Gateway still parses the file', () => {
  const digest = `sha256:${'ab'.repeat(32)}`;
  const dir = finalized(false, [{ name: 'ghcr.io/mozufu/pirc-gateway', digest }]);
  const file = JSON.parse(readFileSync(path.join(dir, RELEASE_FILE), 'utf8'));
  expect(file.images).toEqual([{ name: 'ghcr.io/mozufu/pirc-gateway', digest }]);
  validateReleaseFile(path.join(dir, RELEASE_FILE));
});

it('refuses a release file the Gateway would refuse', () => {
  const dir = finalized(false);
  const file = path.join(dir, RELEASE_FILE);
  const text = JSON.parse(readFileSync(file, 'utf8'));
  for (const [change, reason] of [
    [{ chromiumMinimum: 'latest' }, 'chromiumMinimum'],
    [{ commit: 'HEAD' }, 'commit'],
    [{ url: 'https://example.com/v0.7.0' }, 'not https://github.com/mozufu/pirc'],
    [{ surprise: 1 }, 'unknown field'],
  ] as const) {
    writeFileSync(file, JSON.stringify({ ...text, ...change }));
    expect(() => validateReleaseFile(file)).toThrow(reason);
  }
});

it('P47: an image that was built must have a digest in the file; with no images it passes', () => {
  const digest = `sha256:${'cd'.repeat(32)}`;
  expect(() => requireImageDigests([], [])).not.toThrow();
  expect(() => requireImageDigests([{ name: 'a', digest }], [{ name: 'a', digest }])).not.toThrow();
  expect(() => requireImageDigests([{ name: 'a' }], [])).toThrow('without a digest');
  expect(() => requireImageDigests([{ name: 'a', digest }], [])).toThrow('a');
  expect(() =>
    requireImageDigests([{ name: 'a', digest }], [{ name: 'a', digest: 'sha256:short' }]),
  ).toThrow('without a digest');
  expect(() =>
    requireImageDigests(
      [
        { name: 'a', digest },
        { name: 'b', digest },
      ],
      [{ name: 'a', digest }],
    ),
  ).toThrow('b');
  // Writing the files stops at a built image that reported no digest.
  const dir = assetsDir(false);
  expect(() =>
    finalizeAssets(dir, {
      version,
      android: false,
      commit,
      facts,
      built: [{ name: 'ghcr.io/mozufu/pirc-node', digest: null }],
    }),
  ).toThrow('ghcr.io/mozufu/pirc-node');
});

it('re-download check: passes for the build, catches a replaced, missing or extra asset', () => {
  const names = assetNames(version, true).sort();
  const expected = finalized(true);
  const check = (downloaded: string) =>
    verifyDownloadedAssets({ downloaded, expected, assetNames: names, built: [] });
  check(copyDir(expected));

  // An asset replaced on the draft.
  const replaced = copyDir(expected);
  writeFileSync(path.join(replaced, names[0]!), 'other bytes');
  expect(() => check(replaced)).toThrow(`${names[0]}: SHA-256 differs from ${SUMS_FILE}`);

  // Replaced together with SHA256SUMS: the release file still disagrees.
  const sums = parseSums(readFileSync(path.join(expected, SUMS_FILE), 'utf8'));
  const sumsText = () => [...sums].map(([name, hash]) => `${hash}  ${name}\n`).join('');
  sums.set(names[0]!, sha256Hex(Buffer.from('other bytes')));
  writeFileSync(path.join(replaced, SUMS_FILE), sumsText());
  expect(() => check(replaced)).toThrow(`${names[0]}: SHA-256 differs from ${RELEASE_FILE}`);

  // Replaced together with both files: only the build's own copy can tell.
  const release = JSON.parse(readFileSync(path.join(expected, RELEASE_FILE), 'utf8'));
  const entry = release.assets.find((asset: any) => asset.name === names[0]);
  entry.sha256 = sha256Hex(Buffer.from('other bytes'));
  entry.size = 'other bytes'.length;
  const releaseText = JSON.stringify(release, null, 2) + '\n';
  writeFileSync(path.join(replaced, RELEASE_FILE), releaseText);
  sums.set(RELEASE_FILE, sha256Hex(Buffer.from(releaseText)));
  writeFileSync(path.join(replaced, SUMS_FILE), sumsText());
  expect(() => check(replaced)).toThrow('other bytes than the build produced');

  // Missing and extra files.
  const missing = copyDir(expected);
  rmSync(path.join(missing, names[1]!));
  expect(() => check(missing)).toThrow('draft files');
  const extra = copyDir(expected);
  writeFileSync(path.join(extra, 'surprise.bin'), 'x');
  expect(() => check(extra)).toThrow('surprise.bin');

  // A release file that lost an asset.
  const short = copyDir(expected);
  const shorter = { ...JSON.parse(readFileSync(path.join(expected, RELEASE_FILE), 'utf8')) };
  shorter.assets = shorter.assets.slice(1);
  writeFileSync(path.join(short, RELEASE_FILE), JSON.stringify(shorter));
  expect(() => check(short)).toThrow('differs from');
});

it('re-download check: P47 holds for the downloaded release file too', () => {
  const names = assetNames(version, false).sort();
  const expected = finalized(false);
  const digest = `sha256:${'ef'.repeat(32)}`;
  expect(() =>
    verifyDownloadedAssets({
      downloaded: copyDir(expected),
      expected,
      assetNames: names,
      built: [{ name: 'ghcr.io/mozufu/pirc-gateway', digest }],
    }),
  ).toThrow('without a digest');
});

it('compares the assets the API lists with the uploaded files and refuses a published release', () => {
  const dir = finalized(false);
  const names = [...assetNames(version, false), SUMS_FILE, RELEASE_FILE].sort();
  const listed = names.map((name) => {
    const bytes = readFileSync(path.join(dir, name));
    return { name, size: bytes.length, digest: `sha256:${sha256Hex(bytes)}` };
  });
  verifyApiAssets(listed, dir, names);
  verifyApiAssets(
    listed.map(({ name, size }) => ({ name, size })),
    dir,
    names,
  );
  expect(() => verifyApiAssets(listed.slice(1), dir, names)).toThrow('missing');
  expect(() =>
    verifyApiAssets([{ ...listed[0]!, size: 1 }, ...listed.slice(1)], dir, names),
  ).toThrow('another size');
  expect(() =>
    verifyApiAssets(
      [{ ...listed[0]!, digest: `sha256:${'0'.repeat(64)}` }, ...listed.slice(1)],
      dir,
      names,
    ),
  ).toThrow('another digest');

  requireDraft({ tag_name: 'v0.7.0', draft: true });
  expect(() => requireDraft({ tag_name: 'v0.7.0', draft: false })).toThrow('after publishing');
  expect(() => requireDraft({})).toThrow('not a draft');
});

it('accepts only a lightweight release tag (P54)', () => {
  requireLightweightTag('commit');
  expect(() => requireLightweightTag('tag')).toThrow('lightweight');
  expect(() => requireLightweightTag('tree')).toThrow('not a commit');
});

/** A small source tree with the places the facts come from. */
function sourceTree(overrides: Record<string, string> = {}): string {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-release-facts-'));
  dirs.push(root);
  const files: Record<string, string> = {
    'crates/pirc-gateway/src/capabilities.rs': 'pub const API_VERSION: u32 = 3;\n',
    'crates/pirc-protocol/src/lib.rs': 'pub const NODE_PROTOCOL_VERSION: u32 = 24;\n',
    'crates/pirc-gateway/src/db/schema.rs': `pub const SCHEMA_VERSION: i64 = 1203;
const FIRST: i64 = 1201;
const SECOND: i64 = 1202;
static S: Schema = Schema { version: SCHEMA_VERSION, fresh: &[A, B], steps: &[
  Step { from: FIRST, sql: A },
  Step { from: SECOND, sql: B },
] };`,
    'crates/pirc-node/src/store/schema.rs': `pub const SCHEMA_VERSION: i64 = 2200;
static S: Schema = Schema { version: SCHEMA_VERSION, fresh: &[A], steps: &[] };`,
    'crates/pirc-node/src/browser/mod.rs': 'pub const CHROMIUM_MINIMUM: &str = "140.0.7339.0";\n',
    ...overrides,
  };
  for (const [file, text] of Object.entries(files)) {
    mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    writeFileSync(path.join(root, file), text);
  }
  return root;
}

it('reads the API version, node protocol, migration paths and Chromium minimum from the source', () => {
  const facts = readFacts(sourceTree());
  expect(facts).toEqual({
    apiVersion: 3,
    nodeProtocol: 24,
    schema: {
      gateway: { target: 1203, from: [1201, 1202, 1203] },
      node: { target: 2200, from: [2200] },
    },
    rewrites: [],
    chromiumMinimum: '140.0.7339.0',
  });
  const withRewrites = sourceTree({ 'release/rewrites.json': '["transcripts"]' });
  expect(readFacts(withRewrites).rewrites).toEqual(['transcripts']);
});

it('refuses facts it cannot read exactly once', () => {
  expect(() => readFacts(sourceTree({ 'release/rewrites.json': '["everything"]' }))).toThrow(
    'rewrites.json',
  );
  expect(() =>
    readFacts(sourceTree({ 'crates/pirc-node/src/browser/mod.rs': 'pub const OTHER: u32 = 1;' })),
  ).toThrow('exactly one const CHROMIUM_MINIMUM');
  expect(() =>
    readFacts(
      sourceTree({
        'crates/pirc-node/src/browser/other.rs': 'const CHROMIUM_MINIMUM: &str = "1.0.0.0";',
      }),
    ),
  ).toThrow('found 2');
  expect(() =>
    readFacts(
      sourceTree({
        'crates/pirc-node/src/browser/mod.rs': 'const CHROMIUM_MINIMUM: &str = "new";',
      }),
    ),
  ).toThrow('must be a string like');
  expect(() =>
    schemaPath('const SCHEMA_VERSION: i64 = 5; steps: &[Step { from: 1, sql: A }]', 'x'),
  ).toThrow('last step ends');
  expect(() =>
    schemaPath(
      'const SCHEMA_VERSION: i64 = 5; steps: &[Step { from: 1, sql: A }, Step { from: 3, sql: B }]',
      'x',
    ),
  ).toThrow('starts at 3');
});

it('reads the real Gateway and node schema paths', () => {
  const read = (file: string) => readFileSync(path.join(repo, file), 'utf8');
  for (const file of [
    'crates/pirc-gateway/src/db/schema.rs',
    'crates/pirc-node/src/store/schema.rs',
  ]) {
    const found = schemaPath(read(file), file);
    expect(found.from.at(-1)).toBe(found.target);
    expect(found.from.length).toBeGreaterThan(0);
  }
});

it('the release workflows pin actions, install without surprises and never publish', () => {
  for (const name of ['release.yml', 'release-setup.yml', 'linux-archives.yml']) {
    const text = readFileSync(path.join(repo, '.github/workflows', name), 'utf8');
    for (const line of text.split('\n')) {
      const uses = /^\s*-?\s*uses:\s*(\S+)/.exec(line)?.[1];
      if (uses && !uses.startsWith('./'))
        expect(uses, line).toMatch(/^[\w.-]+\/[\w./-]+@[0-9a-f]{40}$/);
      // Dart packages come from the lockfile.
      if (/\b(flutter|dart) pub get\b/.test(line)) expect(line).toContain('--enforce-lockfile');
      // Release builds run no JavaScript package install; if one is added it runs no scripts.
      if (/\b(bun|npm|pnpm|yarn) (install|ci|add)\b/.test(line)) {
        expect(line).toContain('--ignore-scripts');
        expect(line).toContain('--frozen-lockfile');
      }
    }
  }
  const release = readFileSync(path.join(repo, '.github/workflows/release.yml'), 'utf8');
  // The release is created as a draft; nothing edits, publishes or replaces one.
  expect(release).toContain('release-ci.ts draft');
  expect(release).not.toMatch(/--draft=false|release (edit|delete|upload)|--clobber|--latest/);
});

it('the release and the Client workflow pack the macOS app with one script and toolchain', () => {
  const read = (name: string) => readFileSync(path.join(repo, '.github/workflows', name), 'utf8');
  const release = read('release.yml');
  const client = read('client.yml');
  for (const text of [release, client]) {
    expect(text).toMatch(/bun scripts\/package-macos-app\.ts [^\n]*(\n\s+)?--start/);
    // Nothing else builds or zips the app.
    expect(text).not.toMatch(/flutter build macos|ditto /);
    expect(text).toContain('DEVELOPER_DIR: /Applications/Xcode_26.0.1.app/Contents/Developer');
  }
  const pin = /repository: flutter\/flutter\s+ref: ([0-9a-f]{40})/;
  expect(pin.exec(release)![1]).toBe(pin.exec(client)![1]);
  // The app is uploaded with the archives, which the draft job downloads.
  const upload = release.slice(release.indexOf('name: release-native'));
  expect(upload.slice(0, upload.indexOf('retention-days'))).toContain('pirc-app-v');
  // One macOS job makes the archives and the app, and the draft waits for it.
  expect(release).toContain("needs.native.result == 'success'");
  expect(release.indexOf('package-macos-app.ts')).toBeLessThan(
    release.indexOf('name: release-web'),
  );
});

it('the Linux archives workflow only builds, and the release waits for both archives', () => {
  const linux = readFileSync(path.join(repo, '.github/workflows/linux-archives.yml'), 'utf8');
  // Run by hand on main it must not make or change a release or write to the repository.
  expect(linux).not.toMatch(
    /gh release|release-ci\.ts|GH_TOKEN|contents:\s*write|packages:\s*write/,
  );
  expect(linux).toMatch(/\bworkflow_call:/);
  expect(linux).toMatch(/\bworkflow_dispatch:/);
  // The matrix names the targets the asset list expects, on native runners (no emulation).
  for (const target of TARGETS.filter((candidate) => candidate.os === 'linux'))
    expect(linux).toContain(`target: ${target.name}`);
  expect(linux).toContain('runner: ubuntu-24.04\n');
  expect(linux).toContain('runner: ubuntu-24.04-arm\n');
  // Each job's archive is uploaded under the name the release's draft job downloads by pattern.
  expect(linux).toContain('name: release-${{ matrix.target }}');
  const release = readFileSync(path.join(repo, '.github/workflows/release.yml'), 'utf8');
  expect(release).toContain('uses: ./.github/workflows/linux-archives.yml');
  expect(release).toContain('pattern: release-linux-*');
  expect(release).toMatch(/needs: \[prepare, native, linux, android, images-index\]/);
  expect(release).toContain("needs.linux.result == 'success'");
  // The container is pinned by digest, like deploy/docker/Containerfile.
  const tool = readFileSync(path.join(repo, 'scripts/release-container-tool.sh'), 'utf8');
  expect(tool).toMatch(
    /^image=docker\.io\/library\/rust:1\.98\.1-slim-bookworm@sha256:[0-9a-f]{64}$/m,
  );
});

it('every image the Containerfile has for a release is built, pushed and listed', () => {
  const read = (file: string) => readFileSync(path.join(repo, file), 'utf8');
  // The build stage is not an image of its own.
  const targets = [...read('deploy/docker/Containerfile').matchAll(/^FROM .+ AS (\w+)$/gm)]
    .map((match) => match[1]!)
    .filter((target) => target !== 'build');
  expect(targets.sort()).toEqual(['gateway', 'node', 'updater', 'web']);
  const release = read('.github/workflows/release.yml');
  const loops = (workflow: string) =>
    [...workflow.matchAll(/for target in ([a-z ]+); do/g)].map((match) =>
      match[1]!.split(' ').sort(),
    );
  // Built, pushed per architecture and joined into an index.
  expect(loops(release)).toEqual([targets, targets, targets]);
  expect(release).toContain(`test "$(jq length dist/ci/images.json)" = ${targets.length}`);
  // The first of docker.yml's loops; the second build needs only what changes.
  expect(loops(read('.github/workflows/docker.yml'))[0]).toEqual(targets);
  // The web image holds the bundle the release's archives hold, built by the
  // Flutter SDK the client's own CI pins.
  expect(release).toMatch(/needs: \[prepare, native\]/);
  const pin = /repository: flutter\/flutter\s+ref: ([0-9a-f]{40})/;
  const sdk = pin.exec(read('.github/workflows/client.yml'))![1];
  expect(pin.exec(read('.github/workflows/docker.yml'))![1]).toBe(sdk);
});

/** A fake `gh` that plays the release API: one repository, releases made by `release create`. */
function fakeGh(options: {
  existing?: { tag_name: string; draft: boolean; assets: [] };
  serve?: (name: string, bytes: Buffer) => Buffer;
  publishOnCreate?: boolean;
}) {
  let release: Record<string, any> | undefined = options.existing;
  const served = new Map<string, Buffer>();
  const calls: string[][] = [];
  const gh: Gh = (args) => {
    calls.push(args);
    if (args[0] === 'api' && args.includes('--paginate'))
      return Buffer.from(release ? JSON.stringify(release) + '\n' : '');
    if (args[0] === 'release' && args[1] === 'create') {
      const files = args.slice(args.indexOf('--notes-file') + 2);
      release = {
        tag_name: args[2],
        draft: !options.publishOnCreate,
        assets: files.map((file, index) => {
          const bytes = readFileSync(file);
          const name = path.basename(file);
          served.set(String(index + 1), options.serve ? options.serve(name, bytes) : bytes);
          return { id: index + 1, name, size: bytes.length, digest: `sha256:${sha256Hex(bytes)}` };
        }),
      };
      return Buffer.from('');
    }
    if (args[0] === 'api' && args[1] === '-H') return served.get(args.at(-1)!.split('/').pop()!)!;
    throw new Error(`unexpected gh ${args.join(' ')}`);
  };
  return { gh, calls };
}

function buildRoot(android: boolean, forVersion = version): string {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-release-root-'));
  dirs.push(root);
  mkdirSync(path.join(root, 'dist/ci'), { recursive: true });
  const assets = finalized(android, [], forVersion);
  const dir = path.join(root, 'dist/ci/assets');
  mkdirSync(dir);
  for (const name of readdirSync(assets))
    writeFileSync(path.join(dir, name), readFileSync(path.join(assets, name)));
  writeFileSync(path.join(root, 'dist/ci/RELEASE.md'), 'notes');
  return root;
}

it('draft: creates one draft with every file, then re-downloads and verifies it', () => {
  const root = buildRoot(true);
  const { gh, calls } = fakeGh({});
  draft(gh, root, version, true, 'o/r', 'v0.7.0');
  const creates = calls.filter((call) => call[0] === 'release');
  expect(creates).toHaveLength(1);
  expect(creates[0]).toContain('--draft');
  expect(creates[0]).toContain('--verify-tag');
  const uploaded = creates[0]!
    .slice(creates[0]!.indexOf('--notes-file') + 2)
    .map((file) => path.basename(file));
  expect(uploaded.sort()).toEqual([...assetNames(version, true), RELEASE_FILE, SUMS_FILE].sort());
  // Nothing else ever touches the release: only the listing and the asset downloads follow.
  expect(calls.filter((call) => call[0] !== 'api' && call[0] !== 'release')).toEqual([]);
});

it('draft: only a staged version is created as a GitHub pre-release', () => {
  for (const [forVersion, staged] of [
    ['0.7.0', false],
    ['0.11.0', false],
    ['0.11.0-dev.1', true],
    ['0.11.0-alpha.1', true],
    ['0.11.0-beta.1', true],
    ['0.11.0-rc.1', true],
  ] as const) {
    expect(createFlags(forVersion)).toEqual(staged ? ['--prerelease'] : []);
    const root = buildRoot(false, forVersion);
    const { gh, calls } = fakeGh({});
    draft(gh, root, forVersion, false, 'o/r', `v${forVersion}`);
    const create = calls.find((call) => call[0] === 'release')!;
    expect(create.includes('--prerelease'), forVersion).toBe(staged);
    expect(create).toContain('--draft');
    expect(create).toContain('--verify-tag');
    // The flag is a flag of `gh release create`, before the notes and the files.
    if (staged) expect(create.indexOf('--prerelease')).toBeLessThan(create.indexOf('--notes-file'));
    expect(create.filter((argument) => argument === '--prerelease')).toHaveLength(staged ? 1 : 0);
  }
  expect(() => createFlags('0.11.0-dev')).toThrow();
});

it('the release file of a staged version validates and carries its version and tag', () => {
  for (const forVersion of ['0.11.0-dev.1', '0.11.0-rc.2']) {
    const dir = finalized(false, [], forVersion);
    const file = JSON.parse(readFileSync(path.join(dir, RELEASE_FILE), 'utf8'));
    expect(file.version).toBe(forVersion);
    expect(file.tag).toBe(`v${forVersion}`);
    expect(() => validateReleaseFile(path.join(dir, RELEASE_FILE))).not.toThrow();
  }
  expect(assetNames('0.11.0-dev.1', false)).toEqual([
    'pirc-v0.11.0-dev.1-darwin-arm64.tar.gz',
    'pirc-v0.11.0-dev.1-linux-x86_64.tar.gz',
    'pirc-v0.11.0-dev.1-linux-arm64.tar.gz',
    'pirc-web-v0.11.0-dev.1.tar.gz',
    'pirc-app-v0.11.0-dev.1-macos-arm64.zip',
  ]);
});

it('draft: a draft asset replaced after upload fails the job', () => {
  const root = buildRoot(false);
  const name = assetNames(version, false).sort()[0]!;
  const { gh } = fakeGh({
    serve: (served, bytes) => (served === name ? Buffer.from(bytes.map((b) => b ^ 1)) : bytes),
  });
  expect(() => draft(gh, root, version, false, 'o/r', 'v0.7.0')).toThrow(
    `${name}: SHA-256 differs`,
  );
});

it('draft: never uploads to an existing release, published or draft', () => {
  for (const [draftFlag, reason] of [
    [false, 'after publishing'],
    [true, 'already exists'],
  ] as const) {
    const root = buildRoot(false);
    const { gh, calls } = fakeGh({
      existing: { tag_name: 'v0.7.0', draft: draftFlag, assets: [] },
    });
    expect(() => draft(gh, root, version, false, 'o/r', 'v0.7.0')).toThrow(reason);
    expect(calls.some((call) => call[0] === 'release')).toBe(false);
  }
});

it('draft: stops when the release is not a draft after it was created', () => {
  const root = buildRoot(false);
  const { gh } = fakeGh({ publishOnCreate: true });
  expect(() => draft(gh, root, version, false, 'o/r', 'v0.7.0')).toThrow('not a draft');
});

it('draft: refuses before uploading when the build files disagree', () => {
  const root = buildRoot(false);
  const name = assetNames(version, false).sort()[0]!;
  writeFileSync(path.join(root, 'dist/ci/assets', name), 'changed after the files were written');
  const { gh, calls } = fakeGh({});
  expect(() => draft(gh, root, version, false, 'o/r', 'v0.7.0')).toThrow('differs');
  expect(calls).toEqual([]);
});

/** A fake `gh` for the published releases of a repository: `tag` → the release and its release file. */
function fakeReleases(
  releases: Record<string, { draft?: boolean; file?: unknown; noAsset?: boolean }>,
) {
  const calls: string[][] = [];
  const gh: Gh = (args) => {
    calls.push(args);
    if (args[0] === 'api' && args.includes('--paginate')) {
      const tag = /select\(\.tag_name == "([^"]+)"\)/.exec(args.at(-1)!)![1]!;
      const release = releases[tag];
      if (!release) return Buffer.from('');
      return Buffer.from(
        JSON.stringify({
          tag_name: tag,
          draft: release.draft === true,
          assets: release.noAsset ? [] : [{ id: 7, name: RELEASE_FILE }],
        }) + '\n',
      );
    }
    if (args[0] === 'api' && args[1] === '-H' && args.at(-1) === 'repos/o/r/releases/assets/7') {
      const tag = Object.keys(releases)[0]!;
      return Buffer.from(JSON.stringify(releases[tag]!.file));
    }
    throw new Error(`unexpected gh ${args.join(' ')}`);
  };
  return { gh, calls };
}

it('api version: a patch release must carry the API version of the published X.Y.0 (P71)', () => {
  const published = { 'v0.11.0': { file: { apiVersion: 2 } } };
  for (const patch of ['0.11.1', '0.11.7', '0.11.1-dev.1', '0.11.2-rc.3']) {
    const { gh } = fakeReleases(published);
    expect(() => requireMinorLineApiVersion(gh, 'o/r', patch, 2), patch).not.toThrow();
    expect(() => requireMinorLineApiVersion(gh, 'o/r', patch, 3), patch).toThrow(
      `${patch} has API version 3, but v0.11.0 has 2`,
    );
  }
});

it('api version: X.Y.0 and its pre-releases define the line and are not checked', () => {
  for (const first of ['0.12.0', '0.12.0-dev.1', '1.0.0', '1.0.0-rc.2']) {
    const { gh, calls } = fakeReleases({});
    expect(() => requireMinorLineApiVersion(gh, 'o/r', first, 9), first).not.toThrow();
    expect(calls, first).toEqual([]);
  }
});

it('api version: refuses when the X.Y.0 release is not published or unreadable', () => {
  expect(() => requireMinorLineApiVersion(fakeReleases({}).gh, 'o/r', '0.11.1', 2)).toThrow(
    'needs the published v0.11.0',
  );
  expect(() =>
    requireMinorLineApiVersion(
      fakeReleases({ 'v0.11.0': { draft: true, file: { apiVersion: 2 } } }).gh,
      'o/r',
      '0.11.1',
      2,
    ),
  ).toThrow('only a draft');
  // Another minor line is not the one compared with.
  expect(() =>
    requireMinorLineApiVersion(
      fakeReleases({ 'v0.10.0': { file: { apiVersion: 2 } } }).gh,
      'o/r',
      '0.11.1',
      2,
    ),
  ).toThrow('not published');
  expect(() =>
    requireMinorLineApiVersion(
      fakeReleases({ 'v0.11.0': { noAsset: true } }).gh,
      'o/r',
      '0.11.1',
      2,
    ),
  ).toThrow(`has no ${RELEASE_FILE}`);
  for (const file of [{}, { apiVersion: '2' }, 'not json at all']) {
    expect(() =>
      requireMinorLineApiVersion(fakeReleases({ 'v0.11.0': { file } }).gh, 'o/r', '0.11.1', 2),
    ).toThrow(/has no apiVersion|could not be read/);
  }
});

it('api version: the prepare step runs the check before anything is built', () => {
  const source = readFileSync(path.join(repo, 'scripts/release-ci.ts'), 'utf8');
  const prepare = source.slice(source.indexOf("if (command === 'prepare')"));
  expect(prepare.indexOf('requireMinorLineApiVersion(')).toBeGreaterThan(0);
  expect(prepare.indexOf('requireMinorLineApiVersion(')).toBeLessThan(
    prepare.indexOf('of REQUIRED_WORKFLOWS'),
  );
});

it('schema fixtures: a release needs both, at the schema version it writes', () => {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-fixtures-'));
  const schema = { gateway: { target: 7, from: [7] }, node: { target: 9, from: [9] } };
  const record = (component: string, version: number) => {
    mkdirSync(path.join(root, 'fixtures/schema', component), { recursive: true });
    writeFileSync(
      path.join(root, 'fixtures/schema', component, '1.2.3.sql'),
      `-- fixture\nPRAGMA user_version = ${version};\n`,
    );
  };
  const check = () => requireSchemaFixtures(root, '1.2.3', schema);
  try {
    expect(check).toThrow('Missing schema fixture fixtures/schema/gateway/1.2.3.sql');
    record('gateway', 7);
    expect(check).toThrow('Missing schema fixture fixtures/schema/node/1.2.3.sql');
    record('node', 8);
    expect(check).toThrow('fixtures/schema/node/1.2.3.sql is not at schema version 9');
    record('node', 9);
    check();
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
  const source = readFileSync(path.resolve(import.meta.dir, '../release-ci.ts'), 'utf8');
  const prepare = source.slice(source.indexOf("if (command === 'prepare')"));
  expect(prepare.indexOf('requireSchemaFixtures(')).toBeGreaterThan(0);
  expect(prepare.indexOf('requireSchemaFixtures(')).toBeLessThan(
    prepare.indexOf('of REQUIRED_WORKFLOWS'),
  );
});
