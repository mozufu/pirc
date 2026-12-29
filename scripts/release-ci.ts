/** Release metadata and final asset validation; never publishes by itself. */
import {
  appendFileSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import {
  RELEASE_FILE,
  SUMS_FILE,
  readBuiltImages,
  readFacts,
  requireDraft,
  validateReleaseFile,
  verifyApiAssets,
  verifyDownloadedAssets,
  writeReleaseFiles,
  type Facts,
} from './release-files.js';
import { TARGETS, macosAppName, nativeArchiveName } from './release-target.js';
import { checkVersions, isPrerelease, parseVersion } from './version.js';

export function releaseNotes(changelog: string, version: string): string {
  parseVersion(version);
  const heading = new RegExp(
    `^## \\[${version.replaceAll('.', '\\.')}\\] - \\d{4}-\\d{2}-\\d{2}$`,
    'm',
  );
  const found = heading.exec(changelog);
  if (!found) throw new Error(`Missing dated changelog entry for ${version}`);
  const rest = changelog.slice(found.index + found[0].length);
  const notes = rest.split(/^## /m)[0]!.trim();
  if (!notes) throw new Error('Release notes are empty');
  return notes + '\n';
}

export function releaseTag(tag: string, version: string): string {
  parseVersion(version);
  if (tag !== `v${version}`) throw new Error(`Tag must be v${version}`);
  return tag;
}

type Run = { head_sha: string; head_branch: string; event: string; conclusion: string | null };
export function requireGreenCheck(runs: Run[], commit: string, workflow: string): void {
  // A push to main, or a run started by hand on main (`gh workflow run <file> --ref main`)
  // for a release commit that touches none of the workflow's paths. The newest counts.
  const latest = runs.find(
    (run) =>
      run.head_sha === commit &&
      run.head_branch === 'main' &&
      (run.event === 'push' || run.event === 'workflow_dispatch'),
  );
  if (latest?.conclusion !== 'success')
    throw new Error(
      `${workflow} must pass on main at ${commit}; wait for CI or fix it before releasing`,
    );
}

/**
 * Main-branch workflows that must be green at the exact release commit. The
 * client's is one for every release: each ships the macOS app (M11 step 13), and
 * the Android APK when asked for.
 */
export const REQUIRED_WORKFLOWS = ['check.yml', 'client.yml'];

export function assetNames(version: string, android: boolean): string[] {
  parseVersion(version);
  return [
    ...TARGETS.map((target) => nativeArchiveName(version, target)),
    `pirc-web-v${version}.tar.gz`,
    macosAppName(version),
    ...(android ? [`pirc-${version}-beta.apk`] : []),
  ];
}

/** The exact set of final assets in `dir`, each a non-empty regular file; returns their names. */
export function checkAssetSet(dir: string, version: string, android: boolean): string[] {
  const expected = assetNames(version, android).sort();
  const actual = readdirSync(dir).sort();
  if (JSON.stringify(actual) !== JSON.stringify(expected))
    throw new Error(`Unexpected/missing release assets: ${actual.join(', ')}`);
  for (const file of expected) {
    if (!lstatSync(path.join(dir, file)).isFile())
      throw new Error(`Not a regular release asset: ${file}`);
    if (!readFileSync(path.join(dir, file)).length) throw new Error(`Empty release asset: ${file}`);
  }
  return expected;
}

/**
 * Checks the final assets and writes `pirc-release.json` and `SHA256SUMS`
 * beside them. The last step of building a release; uploads nothing.
 */
export function finalizeAssets(
  dir: string,
  input: {
    version: string;
    android: boolean;
    commit: string;
    facts: Facts;
    built: ReturnType<typeof readBuiltImages>;
  },
): void {
  const names = checkAssetSet(dir, input.version, input.android);
  writeReleaseFiles(dir, names, input);
}

/** Release tags are lightweight (P54): the tag names the commit directly. */
export function requireLightweightTag(objectType: string): void {
  if (objectType !== 'commit')
    throw new Error(
      objectType === 'tag'
        ? 'Use a lightweight release tag (git tag v<version> <commit>), not an annotated one'
        : `Release tag points at a ${objectType}, not a commit`,
    );
}

function git(...args: string[]): string {
  const result = Bun.spawnSync(['git', ...args], { stdout: 'pipe', stderr: 'pipe' });
  if (result.exitCode) throw new Error(result.stderr.toString());
  return result.stdout.toString().trim();
}

type Json = Record<string, any>;

/** Runs the `gh` CLI; tests pass a fake service instead. */
export type Gh = (args: string[]) => Buffer;

const runGh: Gh = (args) => {
  const result = Bun.spawnSync(['gh', ...args], { stdout: 'pipe', stderr: 'pipe' });
  if (result.exitCode) throw new Error(`gh ${args[0]} failed: ${result.stderr.toString()}`);
  return Buffer.from(result.stdout);
};

function findRelease(gh: Gh, repository: string, tag: string): Json | undefined {
  const out = gh([
    'api',
    '--paginate',
    `repos/${repository}/releases?per_page=100`,
    '--jq',
    `.[] | select(.tag_name == "${tag}") | tojson`,
  ]).toString();
  const found = out
    .split('\n')
    .filter(Boolean)
    .map((line) => JSON.parse(line) as Json);
  if (found.length > 1) throw new Error(`More than one release for ${tag}`);
  return found[0];
}

/**
 * The API version does not change within a minor line (P71): a client and a Gateway work
 * together when the client's API version is one the Gateway serves, so a patch release
 * (`X.Y.Z`, Z > 0, pre-releases included) must carry the `apiVersion` of the published
 * `vX.Y.0`; only a new minor raises it. Refuses when `vX.Y.0` is not published (a draft does
 * not count) or its `pirc-release.json` says another number. `X.Y.0` and its pre-releases
 * are not checked: they define the line.
 */
export function requireMinorLineApiVersion(
  gh: Gh,
  repository: string,
  version: string,
  apiVersion: number,
): void {
  const { major, minor, patch } = parseVersion(version);
  if (patch === 0) return;
  const tag = `v${major}.${minor}.0`;
  const release = findRelease(gh, repository, tag);
  if (!release || release.draft === true)
    throw new Error(
      `${version} needs the published ${tag} to compare API versions with (P71), and ${tag} is ${release ? 'only a draft' : 'not published'}`,
    );
  const asset = (release.assets as Json[] | undefined)?.find((item) => item.name === RELEASE_FILE);
  if (!asset) throw new Error(`The published ${tag} has no ${RELEASE_FILE}`);
  let published: unknown;
  try {
    published = JSON.parse(
      gh([
        'api',
        '-H',
        'Accept: application/octet-stream',
        `repos/${repository}/releases/assets/${asset.id}`,
      ]).toString(),
    ).apiVersion;
  } catch {
    throw new Error(`The ${RELEASE_FILE} of ${tag} could not be read`);
  }
  if (typeof published !== 'number')
    throw new Error(`The ${RELEASE_FILE} of ${tag} has no apiVersion`);
  if (published !== apiVersion)
    throw new Error(
      `${version} has API version ${apiVersion}, but ${tag} has ${published}: the API version changes only with a new minor version (P71). Release this as ${major}.${minor + 1}.0, or keep the API version of ${tag}`,
    );
}

/**
 * Downloads the draft's assets again and checks them against SHA256SUMS,
 * pirc-release.json and, when given, the build's own files.
 */
export function downloadAndVerify(
  gh: Gh,
  repository: string,
  tag: string,
  assetsOnly: string[],
  built: ReturnType<typeof readBuiltImages>,
  expected?: string,
): void {
  const release = findRelease(gh, repository, tag);
  if (!release) throw new Error(`No release for ${tag}`);
  requireDraft(release);
  const scratch = mkdtempSync(path.join(tmpdir(), 'pirc-draft-'));
  try {
    for (const asset of release.assets as Json[]) {
      if (asset.name !== path.basename(asset.name)) throw new Error(`Odd asset name ${asset.name}`);
      writeFileSync(
        path.join(scratch, asset.name),
        gh([
          'api',
          '-H',
          'Accept: application/octet-stream',
          `repos/${repository}/releases/assets/${asset.id}`,
        ]),
      );
    }
    verifyDownloadedAssets({ downloaded: scratch, expected, assetNames: assetsOnly, built });
    requireDraft(findRelease(gh, repository, tag) ?? {});
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

/** Every release records both databases' fixtures (docs/development/releasing.md). */
export function requireSchemaFixtures(
  root: string,
  version: string,
  schema: Facts['schema'],
): void {
  for (const component of ['gateway', 'node'] as const) {
    const file = `fixtures/schema/${component}/${version}.sql`;
    const target = schema[component].target;
    if (!existsSync(path.join(root, file))) throw new Error(`Missing schema fixture ${file}`);
    if (!readFileSync(path.join(root, file), 'utf8').includes(`\nPRAGMA user_version = ${target};`))
      throw new Error(`${file} is not at schema version ${target}`);
  }
}

/**
 * The flags of `gh release create` that follow from the version: a staged version
 * (`-dev.N`, `-alpha.N`, `-beta.N`, `-rc.N`) is a GitHub pre-release, a stable one is not.
 * The index's `prerelease` field and GitHub's flag both come from this one rule (P56).
 */
export function createFlags(version: string): string[] {
  return isPrerelease(version) ? ['--prerelease'] : [];
}

/**
 * Creates the draft with every asset, then downloads the draft's assets again
 * and checks them against the build. Nothing is published and nothing is
 * uploaded to an existing release: a release that already exists (draft or
 * published) stops the job.
 */
export function draft(
  gh: Gh,
  root: string,
  version: string,
  android: boolean,
  repository: string,
  tag: string,
): void {
  const dir = path.join(root, 'dist/ci/assets');
  const assetsOnly = assetNames(version, android).sort();
  const names = [...assetsOnly, SUMS_FILE, RELEASE_FILE];
  const built = readBuiltImages(path.join(root, 'dist/ci/images.json'));
  // The build's own files must be complete and agree before anything is uploaded.
  verifyDownloadedAssets({ downloaded: dir, expected: dir, assetNames: assetsOnly, built });

  const existing = findRelease(gh, repository, tag);
  if (existing)
    throw new Error(
      existing.draft === true
        ? `A draft for ${tag} already exists; inspect and remove that incomplete draft first`
        : `${tag} is already published; nothing is uploaded after publishing (use a new version)`,
    );
  gh([
    'release',
    'create',
    tag,
    '--verify-tag',
    '--draft',
    ...createFlags(version),
    '--title',
    `pirc ${tag}`,
    '--notes-file',
    path.join(root, 'dist/ci/RELEASE.md'),
    ...names.map((name) => path.join(dir, name)),
  ]);

  const created = findRelease(gh, repository, tag);
  if (!created) throw new Error(`The draft for ${tag} was not found after creating it`);
  requireDraft(created);
  verifyApiAssets(created.assets, dir, names);
  downloadAndVerify(gh, repository, tag, assetsOnly, built, dir);
}

if (import.meta.main) {
  const root = path.resolve(import.meta.dir, '..');
  const command = process.argv[2];
  const version = checkVersions(root);
  const android = process.env.RELEASE_ANDROID === 'true';
  if (command === 'prepare') {
    const tag = releaseTag(process.env.RELEASE_TAG ?? '', version);
    const commit = git('rev-parse', 'HEAD');
    requireLightweightTag(git('cat-file', '-t', `refs/tags/${tag}`));
    if (git('rev-parse', `refs/tags/${tag}^{commit}`) !== commit)
      throw new Error('Checkout does not match tag');
    git('merge-base', '--is-ancestor', commit, 'origin/main');
    if (git('status', '--porcelain')) throw new Error('Release checkout must be clean');
    // P71: a patch release keeps the API version of its minor line.
    requireMinorLineApiVersion(
      runGh,
      process.env.GITHUB_REPOSITORY ?? '',
      version,
      readFacts(root).apiVersion,
    );
    requireSchemaFixtures(root, version, readFacts(root).schema);
    for (const workflow of REQUIRED_WORKFLOWS) {
      const result = Bun.spawnSync(
        [
          'gh',
          'api',
          '--method',
          'GET',
          `repos/${process.env.GITHUB_REPOSITORY}/actions/workflows/${workflow}/runs`,
          '-f',
          `head_sha=${commit}`,
          '-f',
          'branch=main',
          '-f',
          'per_page=100',
        ],
        { stdout: 'pipe', stderr: 'pipe' },
      );
      if (result.exitCode) throw new Error(result.stderr.toString());
      requireGreenCheck(JSON.parse(result.stdout.toString()).workflow_runs, commit, workflow);
    }
    let notes = releaseNotes(readFileSync(path.join(root, 'CHANGELOG.md'), 'utf8'), version);
    notes += [
      '',
      '## Build assets',
      '',
      'macOS ARM64 binaries are not Developer ID signed or notarized. The Linux archives (x86_64 and arm64) are built on Debian 12 and need glibc 2.36 or newer. Web static files are included separately. `SHA256SUMS` and `pirc-release.json` list every asset with its size and SHA-256.',
      '',
      `macOS app: \`${macosAppName(version)}\` for Apple silicon, ad-hoc signed. Verify the download and see [how to open it](https://github.com/mozufu/pirc/blob/v${version}/docs/deploy/macos-app.md).`,
      '',
    ].join('\n');
    notes += android
      ? '\nAndroid APK: standard flavor (`org.mozufu.pirc`), signed with the configured CI identity. This does not certify physical-device or remote-push acceptance.\n'
      : '\nAndroid APK was not requested for this release.\n';
    mkdirSync(path.join(root, 'dist/ci'), { recursive: true });
    writeFileSync(path.join(root, 'dist/ci/RELEASE.md'), notes);
    if (!process.env.GITHUB_OUTPUT) throw new Error('GITHUB_OUTPUT is required');
    appendFileSync(
      process.env.GITHUB_OUTPUT,
      `version=${version}\ntag=${tag}\ncommit=${commit}\nandroid=${android}\n`,
    );
  } else if (command === 'manifest') {
    const dir = path.join(root, 'dist/ci/assets');
    const built = readBuiltImages(path.join(root, 'dist/ci/images.json'));
    finalizeAssets(dir, {
      version,
      android,
      commit: git('rev-parse', 'HEAD'),
      facts: readFacts(root),
      built,
    });
    validateReleaseFile(path.join(dir, RELEASE_FILE));
  } else if (command === 'draft') {
    const repository = process.env.GITHUB_REPOSITORY;
    if (!repository) throw new Error('GITHUB_REPOSITORY is required');
    const tag = releaseTag(process.env.RELEASE_TAG ?? '', version);
    draft(runGh, root, version, android, repository, tag);
    console.log(`Draft ${tag} re-downloaded and verified; publish it after review.`);
  } else if (command === 'verify-draft') {
    // For the owner: check an existing draft against its own SHA256SUMS and pirc-release.json.
    const repository = process.env.GITHUB_REPOSITORY;
    if (!repository) throw new Error('GITHUB_REPOSITORY is required');
    const tag = releaseTag(process.env.RELEASE_TAG ?? '', version);
    const built = readBuiltImages(path.join(root, 'dist/ci/images.json'));
    downloadAndVerify(runGh, repository, tag, assetNames(version, android).sort(), built);
    console.log(`Draft ${tag} agrees with its SHA256SUMS and ${RELEASE_FILE}.`);
  } else throw new Error('Expected prepare, manifest, draft or verify-draft');
}
