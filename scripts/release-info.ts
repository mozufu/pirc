/**
 * The owner's tool for `release/index.json` (plans/updates.md, step 0b; P39, P45).
 *
 * The index is edited only through these commands. Each one builds the whole
 * resulting index, runs the Rust validator (`pirc-release-info check`, the same
 * code the Gateway uses) on it and writes nothing when it is invalid.
 *
 *   check [--allow-unknown] [index] [release.json…]   validate; default release/index.json
 *   add-release <tag>                                  add a published, immutable release (reads GitHub)
 *   add-advisory (--file advisory.json | --id … --kind … --severity … --component … --affected from..before …)
 *   retract-advisory <id>                              mark an advisory retracted (never deleted)
 *   withdraw <version>                                 mark a release withdrawn
 *
 * Every editing command takes `--index <path>` (default release/index.json).
 * `PIRC_RELEASE_INFO_REPOSITORY` (owner/name) points `add-release` at a test
 * repository for the dry run; the written index must not be committed then.
 * `PIRC_RELEASE_INFO_GITHUB_BASE` points the GitHub requests at a test server
 * and exists for tests only; `PIRC_RELEASE_INFO_BIN` names a built validator
 * (default: `cargo run -p pirc-release-info`).
 */
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { parseArgs } from 'node:util';
import { isPrerelease, parseVersion } from './version.js';

const root = path.resolve(import.meta.dir, '..');
const defaultIndex = path.join(root, 'release/index.json');
// `PIRC_RELEASE_INFO_REPOSITORY` names another repository for the dry run in a
// test repository (docs/development/releasing.md); never set it for a real index.
const repository = process.env.PIRC_RELEASE_INFO_REPOSITORY ?? 'mozufu/pirc';
if (!/^[\w.-]+\/[\w.-]+$/.test(repository))
  throw new Error(`PIRC_RELEASE_INFO_REPOSITORY must be owner/name, not ${repository}`);

const kinds = ['security', 'bug', 'performance', 'compatibility'];
const severities = ['info', 'low', 'medium', 'high', 'critical'];
const components = ['gateway', 'node', 'chat', 'app-android', 'app-web', 'app-macos'];
const actions = ['none', 'update', 'update_now', 'workaround'];

/** A problem to report to the owner; anything else is a bug in this script. */
class Refusal extends Error {}

type Json = Record<string, unknown>;
type Result = { code: number; out: string; err: string };

function now(): string {
  return new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');
}

function validatorCommand(): string[] {
  const binary = process.env.PIRC_RELEASE_INFO_BIN;
  return binary ? [binary] : ['cargo', 'run', '--locked', '-q', '-p', 'pirc-release-info', '--'];
}

/** Runs the Rust validator; its message is the reason shown to the owner. */
export function runValidator(args: string[]): Result {
  const [command, ...prefix] = validatorCommand();
  const run = Bun.spawnSync([command!, ...prefix, 'check', ...args], { cwd: root });
  return { code: run.exitCode, out: run.stdout.toString(), err: run.stderr.toString() };
}

function requireValid(indexPath: string, files: string[] = []): void {
  const result = runValidator([indexPath, ...files]);
  if (result.code !== 0) throw new Refusal(result.err.trim() || `validator exited ${result.code}`);
}

async function formatJson(value: unknown): Promise<string> {
  const { format, resolveConfig } = await import('prettier');
  const options = (await resolveConfig(defaultIndex)) ?? {};
  return format(JSON.stringify(value), { ...options, parser: 'json' });
}

function readIndex(file: string): Json {
  let parsed: unknown;
  try {
    parsed = JSON.parse(readFileSync(file, 'utf8'));
  } catch (error) {
    throw new Refusal(`cannot read ${file}: ${(error as Error).message}`);
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed))
    throw new Refusal(`${file} is not an index object`);
  return parsed as Json;
}

function list(index: Json, key: 'releases' | 'advisories'): Json[] {
  const value = index[key];
  if (!Array.isArray(value)) throw new Refusal(`index.${key} is not a list`);
  return value as Json[];
}

/** `updatedAt` must never go down (index rollback), even when a clock does. */
function touch(index: Json): void {
  const previous = Date.parse(String(index.updatedAt));
  const next = Math.max(Date.parse(now()), Number.isNaN(previous) ? 0 : previous + 1000);
  index.updatedAt = new Date(next).toISOString().replace(/\.\d{3}Z$/, 'Z');
}

/** Validates the whole resulting index (and any release file) and only then replaces `file`. */
async function commit(
  file: string,
  index: Json,
  releaseFiles: string[] = [],
  message = '',
): Promise<string> {
  const text = await formatJson(index);
  const scratch = mkdtempSync(path.join(tmpdir(), 'pirc-release-info-'));
  try {
    const candidate = path.join(scratch, 'index.json');
    writeFileSync(candidate, text);
    requireValid(candidate, releaseFiles);
    const staged = `${file}.tmp-${process.pid}`;
    writeFileSync(staged, text);
    renameSync(staged, file);
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
  return `${message}\n`;
}

function localized(english: string | undefined, chinese: string | undefined, what: string): Json {
  if (!english) throw new Refusal(`${what} needs an English text`);
  return { en: english, ...(chinese ? { 'zh-TW': chinese } : {}) };
}

// -- add-release -------------------------------------------------------------

function githubBase(): { api: string; web: string } {
  const base = process.env.PIRC_RELEASE_INFO_GITHUB_BASE;
  return base
    ? { api: `${base.replace(/\/$/, '')}/api`, web: base.replace(/\/$/, '') }
    : { api: 'https://api.github.com', web: 'https://github.com' };
}

async function getFrom(url: string, accept: string): Promise<Response> {
  const response = await fetch(url, {
    headers: { accept, 'user-agent': 'pirc-release-info', 'x-github-api-version': '2022-11-28' },
  });
  if (!response.ok) throw new Refusal(`GitHub answered ${response.status} for ${url}`);
  return response;
}

async function addRelease(argv: string[]): Promise<string> {
  const { values, positionals } = parseArgs({
    args: argv,
    allowPositionals: true,
    options: {
      index: { type: 'string' },
      'summary-en': { type: 'string' },
      'summary-zh-TW': { type: 'string' },
    },
  });
  const tag = positionals[0];
  if (positionals.length !== 1 || !tag || !tag.startsWith('v'))
    throw new Refusal('usage: add-release <tag>   (a tag like v0.12.2 or v0.12.2-rc.1)');
  const version = tag.slice(1);
  try {
    parseVersion(version);
  } catch (error) {
    throw new Refusal(`${tag} is not a release tag: ${(error as Error).message}`);
  }
  const file = values.index ?? defaultIndex;
  const index = readIndex(file);

  const { api, web } = githubBase();
  const release = (await (
    await getFrom(`${api}/repos/${repository}/releases/tags/${tag}`, 'application/vnd.github+json')
  ).json()) as Json;
  if (release.tag_name !== tag)
    throw new Refusal(`GitHub returned the release of ${release.tag_name}, not ${tag}`);
  if (release.draft !== false) throw new Refusal(`${tag} is a draft, not a published release`);
  if (release.immutable !== true)
    throw new Refusal(
      `${tag} is not an immutable release (GitHub reports immutable=${release.immutable}); refusing to add it`,
    );
  if (typeof release.prerelease !== 'boolean')
    throw new Refusal('GitHub did not report prerelease');
  // The flag is derived from the version (P56); GitHub's must say the same.
  if (release.prerelease !== isPrerelease(version))
    throw new Refusal(
      `GitHub marks ${tag} as ${release.prerelease ? 'a pre-release' : 'not a pre-release'}, but its version is ${isPrerelease(version) ? 'staged (a pre-release)' : 'stable'}; refusing to add it`,
    );
  if (typeof release.published_at !== 'string')
    throw new Refusal('GitHub did not report published_at');

  const assets = Array.isArray(release.assets) ? (release.assets as Json[]) : [];
  const asset = assets.find((candidate) => candidate.name === 'pirc-release.json');
  if (!asset) throw new Refusal(`${tag} has no pirc-release.json asset`);
  const download = Buffer.from(
    await (
      await getFrom(
        `${web}/${repository}/releases/download/${tag}/pirc-release.json`,
        'application/octet-stream',
      )
    ).arrayBuffer(),
  );
  if (typeof asset.digest === 'string') {
    const actual = `sha256:${createHash('sha256').update(download).digest('hex')}`;
    if (asset.digest !== actual)
      throw new Refusal(
        `pirc-release.json does not match GitHub's digest for it (${asset.digest} against ${actual})`,
      );
  }

  const entry: Json = {
    version,
    tag,
    publishedAt: release.published_at,
    status: 'supported',
    prerelease: isPrerelease(version),
    summary: localized(
      values['summary-en'] ??
        (typeof release.name === 'string' && release.name ? release.name : tag),
      values['summary-zh-TW'],
      'the summary',
    ),
  };
  list(index, 'releases').unshift(entry);
  touch(index);

  const scratch = mkdtempSync(path.join(tmpdir(), 'pirc-release-file-'));
  try {
    const releaseFile = path.join(scratch, 'pirc-release.json');
    writeFileSync(releaseFile, download);
    return await commit(file, index, [releaseFile], `added ${tag} as supported to ${file}`);
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

// -- add-advisory ------------------------------------------------------------

/** `from..before`; either side may be empty (`..0.12.2`, `0.11.0..`). */
function parseRange(text: string): Json {
  const at = text.indexOf('..');
  const from = at < 0 ? '' : text.slice(0, at);
  const before = at < 0 ? '' : text.slice(at + 2);
  if (!from && !before)
    throw new Refusal(`--affected ${text} must be from..before (either side may be empty)`);
  return { ...(from ? { from } : {}), ...(before ? { before } : {}) };
}

async function addAdvisory(argv: string[]): Promise<string> {
  const { values } = parseArgs({
    args: argv,
    options: {
      index: { type: 'string' },
      file: { type: 'string' },
      id: { type: 'string' },
      kind: { type: 'string' },
      severity: { type: 'string' },
      component: { type: 'string', multiple: true },
      affected: { type: 'string', multiple: true },
      'fixed-in': { type: 'string' },
      'published-at': { type: 'string' },
      action: { type: 'string' },
      'title-en': { type: 'string' },
      'title-zh-TW': { type: 'string' },
      'summary-en': { type: 'string' },
      'summary-zh-TW': { type: 'string' },
      'workaround-en': { type: 'string' },
      'workaround-zh-TW': { type: 'string' },
    },
  });
  const file = values.index ?? defaultIndex;
  const index = readIndex(file);
  let advisory: Json;
  if (values.file) {
    try {
      advisory = JSON.parse(readFileSync(values.file, 'utf8')) as Json;
    } catch (error) {
      throw new Refusal(`cannot read ${values.file}: ${(error as Error).message}`);
    }
    if (typeof advisory !== 'object' || advisory === null || Array.isArray(advisory))
      throw new Refusal(`${values.file} is not an advisory object`);
    advisory = { publishedAt: now(), state: 'active', ...advisory };
  } else {
    advisory = {
      id: values.id,
      kind: values.kind,
      severity: values.severity,
      components: values.component,
      affected: (values.affected ?? []).map(parseRange),
      ...(values['fixed-in'] ? { fixedIn: values['fixed-in'] } : {}),
      publishedAt: values['published-at'] ?? now(),
      title: localized(values['title-en'], values['title-zh-TW'], '--title-en'),
      summary: localized(values['summary-en'], values['summary-zh-TW'], '--summary-en'),
      action: values.action,
      ...(values['workaround-en']
        ? {
            workaround: localized(
              values['workaround-en'],
              values['workaround-zh-TW'],
              '--workaround-en',
            ),
          }
        : {}),
      state: 'active',
    };
  }
  // The validator tolerates what a newer index may contain; a new advisory
  // written here must use only the values this version knows.
  const known = (field: string, allowed: string[], given: unknown): void => {
    if (typeof given !== 'string' || !allowed.includes(given))
      throw new Refusal(`${field} must be one of ${allowed.join(', ')}`);
  };
  known('kind', kinds, advisory.kind);
  known('severity', severities, advisory.severity);
  known('action', actions, advisory.action);
  if (advisory.state !== 'active')
    throw new Refusal('a new advisory is active; retract it with retract-advisory');
  if (!Array.isArray(advisory.components) || advisory.components.length === 0)
    throw new Refusal('--component is required');
  for (const component of advisory.components) known('component', components, component);
  if (!Array.isArray(advisory.affected) || advisory.affected.length === 0)
    throw new Refusal('--affected is required (a range from..before)');

  list(index, 'advisories').push(advisory);
  touch(index);
  return commit(file, index, [], `added advisory ${String(advisory.id)} to ${file}`);
}

// -- retract-advisory, withdraw ----------------------------------------------

async function retractAdvisory(argv: string[]): Promise<string> {
  const { values, positionals } = parseArgs({
    args: argv,
    allowPositionals: true,
    options: { index: { type: 'string' } },
  });
  const [id] = positionals;
  if (positionals.length !== 1 || !id) throw new Refusal('usage: retract-advisory <id>');
  const file = values.index ?? defaultIndex;
  const index = readIndex(file);
  const advisory = list(index, 'advisories').find((candidate) => candidate.id === id);
  if (!advisory) throw new Refusal(`no advisory ${id} in ${file}`);
  if (advisory.state === 'retracted') throw new Refusal(`advisory ${id} is already retracted`);
  advisory.state = 'retracted';
  touch(index);
  return commit(file, index, [], `retracted advisory ${id} in ${file}`);
}

async function withdraw(argv: string[]): Promise<string> {
  const { values, positionals } = parseArgs({
    args: argv,
    allowPositionals: true,
    options: { index: { type: 'string' } },
  });
  const [version] = positionals;
  if (positionals.length !== 1 || !version) throw new Refusal('usage: withdraw <version>');
  const file = values.index ?? defaultIndex;
  const index = readIndex(file);
  const release = list(index, 'releases').find((candidate) => candidate.version === version);
  if (!release) throw new Refusal(`no release ${version} in ${file}`);
  if (release.status === 'withdrawn') throw new Refusal(`release ${version} is already withdrawn`);
  release.status = 'withdrawn';
  touch(index);
  return commit(file, index, [], `withdrew ${version} in ${file}`);
}

// -- check -------------------------------------------------------------------

function check(argv: string[]): string {
  const flags = argv.filter((argument) => argument === '--allow-unknown');
  // The validator runs in the repository root, not where the command was typed.
  const paths = argv
    .filter((argument) => argument !== '--allow-unknown')
    .map((argument) => path.resolve(argument));
  const [index = defaultIndex, ...files] = paths;
  const result = runValidator([...flags, index, ...files]);
  if (result.code !== 0) throw new Refusal(result.err.trim() || `validator exited ${result.code}`);
  return result.out;
}

export async function run(argv: string[]): Promise<string> {
  const [command, ...rest] = argv;
  switch (command) {
    case 'check':
      return check(rest);
    case 'add-release':
      return addRelease(rest);
    case 'add-advisory':
      return addAdvisory(rest);
    case 'retract-advisory':
      return retractAdvisory(rest);
    case 'withdraw':
      return withdraw(rest);
    default:
      throw new Refusal(
        'usage: release-info.ts check|add-release|add-advisory|retract-advisory|withdraw (see the comment at the top of the script)',
      );
  }
}

if (import.meta.main) {
  try {
    process.stdout.write(await run(process.argv.slice(2)));
  } catch (error) {
    if (!(error instanceof Refusal)) throw error;
    console.error(`error: ${error.message}`);
    process.exit(1);
  }
}
