/**
 * The two files release CI adds to every release, `pirc-release.json` and
 * `SHA256SUMS`, and the checks around them (plans/updates.md, step 7).
 *
 * Everything here is pure file and JSON work so it can be tested without
 * GitHub: reading the facts a release file records out of the source, writing
 * the files from the final assets, the image-digest rule (P47), and the check
 * that what a draft release serves is what the build produced.
 */
import { createHash } from 'node:crypto';
import { cpSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { runValidator } from './release-info.js';
import { MACOS_APP_PLATFORM, TARGETS } from './release-target.js';
import { isPrerelease, parseVersion } from './version.js';

export const RELEASE_FILE = 'pirc-release.json';
export const SUMS_FILE = 'SHA256SUMS';

export function copyNativeDocs(root: string, stage: string): void {
  const screenshots = path.join(root, 'docs/design/screenshots');
  cpSync(path.join(root, 'docs'), path.join(stage, 'docs'), {
    recursive: true,
    filter: (source) => source !== screenshots,
  });
}

export function checkNativeDocs(name: string, files: string[]): void {
  const docs = `${name}/docs`;
  if (!files.includes(`${docs}/deploy/reverse-proxy.md`))
    throw new Error('Missing deployment documentation');
  if (files.some((file) => file.startsWith(`${docs}/design/screenshots/`)))
    throw new Error('Design screenshots in native archive');
}

/** What the release file's `url` must be (P22): the tag page of the product repository. */
export const releasesUrlPrefix = 'https://github.com/mozufu/pirc/releases/';

/**
 * Where the node's minimum Chromium version (P53) is read from: exactly one
 * `const CHROMIUM_MINIMUM: &str = "131.0.6778.0";` in the node's Rust sources.
 */
export const CHROMIUM_MINIMUM_CONSTANT = 'CHROMIUM_MINIMUM';
export const CHROMIUM_MINIMUM_SOURCES = 'crates/pirc-node/src';

type Source = { file: string; constant: string };
const API_VERSION: Source = {
  file: 'crates/pirc-gateway/src/capabilities.rs',
  constant: 'API_VERSION',
};
const NODE_PROTOCOL: Source = {
  file: 'crates/pirc-protocol/src/lib.rs',
  constant: 'NODE_PROTOCOL_VERSION',
};
const GATEWAY_SCHEMA = 'crates/pirc-gateway/src/db/schema.rs';
const NODE_SCHEMA = 'crates/pirc-node/src/store/schema.rs';
/** Optional: the state files this release's migration rewrites (P51). */
const REWRITES_FILE = 'release/rewrites.json';
const REWRITE_VALUES = ['transcripts', 'uploads'];

export type SchemaPath = { target: number; from: number[] };
export type Facts = {
  apiVersion: number;
  nodeProtocol: number;
  schema: { gateway: SchemaPath; node: SchemaPath };
  rewrites: string[];
  chromiumMinimum: string;
};
export type Asset = { name: string; platform: string; sha256: string; size: number };
/** An image the workflow built; `digest` is missing when the build did not report one. */
export type BuiltImage = { name: string; digest?: string | null };
export type ReleaseFile = {
  format: 1;
  version: string;
  tag: string;
  commit: string;
  url: string;
  apiVersion: number;
  nodeProtocol: number;
  schema: { gateway: SchemaPath; node: SchemaPath };
  rewrites: string[];
  chromiumMinimum: string;
  assets: Asset[];
  images: { name: string; digest: string }[];
};

export function sha256Hex(bytes: Uint8Array): string {
  return createHash('sha256').update(bytes).digest('hex');
}

// -- Facts read from the source -------------------------------------------

/** The right-hand side of `const NAME: type = …;`, trimmed. */
export function rustConstant(source: string, name: string): string {
  const found = new RegExp(`\\bconst ${name}\\s*:[^=;]+=\\s*([^;]+);`).exec(source);
  if (!found) throw new Error(`const ${name} not found`);
  return found[1]!.trim();
}

function rustNumber(source: string, name: string, where: string): number {
  const text = rustConstant(source, name).replaceAll('_', '');
  if (!/^\d+$/.test(text)) throw new Error(`${where}: ${name} is not a plain number (${text})`);
  return Number(text);
}

/** A schema's target and every version it opens, read like `pirc_migrations::Schema::check`. */
export function schemaPath(source: string, where: string): SchemaPath {
  const target = rustNumber(source, 'SCHEMA_VERSION', where);
  const starts = [...source.matchAll(/\bsteps:\s*&\[/g)];
  if (starts.length !== 1) throw new Error(`${where}: expected exactly one steps list`);
  let depth = 1;
  let at = starts[0]!.index + starts[0]![0].length;
  const begin = at;
  while (depth > 0 && at < source.length) {
    const char = source[at++];
    if (char === '[') depth++;
    else if (char === ']') depth--;
  }
  if (depth !== 0) throw new Error(`${where}: the steps list does not end`);
  const body = source.slice(begin, at - 1);
  const froms = [...body.matchAll(/\bfrom:\s*([A-Za-z_][A-Za-z0-9_]*|\d+)\s*,/g)].map((match) => {
    const value = match[1]!;
    return /^\d+$/.test(value) ? Number(value) : rustNumber(source, value, where);
  });
  froms.forEach((from, index) => {
    if (from !== froms[0]! + index)
      throw new Error(`${where}: the step after ${from - 1} starts at ${from}`);
  });
  if (froms.length > 0 && froms.at(-1)! + 1 !== target)
    throw new Error(`${where}: the last step ends at ${froms.at(-1)! + 1}, not at ${target}`);
  return { target, from: [...froms, target] };
}

function rustFiles(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) return rustFiles(full);
    return entry.name.endsWith('.rs') ? [full] : [];
  });
}

/** A Chromium version: one to four dot-separated numbers (the parser's rule). */
export function isChromiumVersion(text: string): boolean {
  return /^(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){0,3}$/.test(text);
}

export function chromiumMinimum(root: string): string {
  const pattern = new RegExp(`\\bconst ${CHROMIUM_MINIMUM_CONSTANT}\\s*:`);
  const found = rustFiles(path.join(root, CHROMIUM_MINIMUM_SOURCES)).filter((file) =>
    pattern.test(readFileSync(file, 'utf8')),
  );
  if (found.length !== 1)
    throw new Error(
      `expected exactly one const ${CHROMIUM_MINIMUM_CONSTANT} under ${CHROMIUM_MINIMUM_SOURCES}, found ${found.length}`,
    );
  const text = rustConstant(readFileSync(found[0]!, 'utf8'), CHROMIUM_MINIMUM_CONSTANT);
  const value = /^"([^"]*)"$/.exec(text)?.[1];
  if (value === undefined || !isChromiumVersion(value))
    throw new Error(
      `${CHROMIUM_MINIMUM_CONSTANT} must be a string like "131.0.6778.0", not ${text}`,
    );
  return value;
}

export function readRewrites(root: string): string[] {
  let text: string;
  try {
    text = readFileSync(path.join(root, REWRITES_FILE), 'utf8');
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return [];
    throw error;
  }
  const value: unknown = JSON.parse(text);
  if (
    !Array.isArray(value) ||
    value.some((item) => !REWRITE_VALUES.includes(item as string)) ||
    new Set(value).size !== value.length
  )
    throw new Error(`${REWRITES_FILE} must be a list of ${REWRITE_VALUES.join(' or ')}, once each`);
  return value as string[];
}

export function readFacts(root: string): Facts {
  const read = (source: Source) =>
    rustNumber(readFileSync(path.join(root, source.file), 'utf8'), source.constant, source.file);
  const schema = (file: string) => schemaPath(readFileSync(path.join(root, file), 'utf8'), file);
  return {
    apiVersion: read(API_VERSION),
    nodeProtocol: read(NODE_PROTOCOL),
    schema: { gateway: schema(GATEWAY_SCHEMA), node: schema(NODE_SCHEMA) },
    rewrites: readRewrites(root),
    chromiumMinimum: chromiumMinimum(root),
  };
}

// -- Images (P47) -----------------------------------------------------------

const imageDigest = /^sha256:[0-9a-f]{64}$/;

/** The images the workflow built, from an image job's `images.json`; none when no job ran. */
export function readBuiltImages(file: string): BuiltImage[] {
  let text: string;
  try {
    text = readFileSync(file, 'utf8');
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return [];
    throw error;
  }
  const value: unknown = JSON.parse(text);
  if (!Array.isArray(value)) throw new Error(`${file} must be a list of images`);
  const names = new Set<string>();
  for (const item of value as BuiltImage[]) {
    if (typeof item?.name !== 'string' || !item.name || names.has(item.name))
      throw new Error(`${file}: every image needs its own name`);
    names.add(item.name);
  }
  return value as BuiltImage[];
}

/** P47: an image the workflow built must be in the release file with a digest. */
export function requireImageDigests(
  built: BuiltImage[],
  listed: { name: string; digest: string }[],
): void {
  const missing = built.filter((image) => {
    const entry = listed.find((candidate) => candidate.name === image.name);
    return !entry || !imageDigest.test(entry.digest);
  });
  if (missing.length)
    throw new Error(
      `image(s) built without a digest in ${RELEASE_FILE}: ${missing.map((image) => image.name).join(', ')}`,
    );
}

// -- Writing the files -------------------------------------------------------

/**
 * The platform an asset is for, as the updater names it (`macos-arm64`, `linux-x86_64`,
 * `linux-arm64`, like the Gateway's own): the native archives are `pirc-v<version>-<target>.tar.gz`.
 * The apps have platforms of their own, which no updater has (`android`, `macos-app`).
 */
export function assetPlatform(name: string): string {
  const target = TARGETS.find((candidate) => name.endsWith(`-${candidate.name}.tar.gz`));
  if (target) return target.platform;
  if (/^pirc-web-v.+\.tar\.gz$/.test(name)) return 'web';
  if (name.endsWith('.apk')) return 'android';
  if (/^pirc-app-v.+-macos-arm64\.zip$/.test(name)) return MACOS_APP_PLATFORM;
  throw new Error(`no platform known for asset ${name}`);
}

export function buildReleaseFile(input: {
  version: string;
  commit: string;
  facts: Facts;
  assets: Asset[];
  built: BuiltImage[];
}): ReleaseFile {
  parseVersion(input.version);
  const tag = `v${input.version}`;
  const images = input.built
    .filter((image) => typeof image.digest === 'string' && imageDigest.test(image.digest))
    .map((image) => ({ name: image.name, digest: image.digest as string }));
  return {
    format: 1,
    version: input.version,
    tag,
    commit: input.commit,
    url: `${releasesUrlPrefix}tag/${tag}`,
    apiVersion: input.facts.apiVersion,
    nodeProtocol: input.facts.nodeProtocol,
    schema: input.facts.schema,
    rewrites: input.facts.rewrites,
    chromiumMinimum: input.facts.chromiumMinimum,
    assets: input.assets,
    images,
  };
}

export function sumsText(entries: { name: string; sha256: string }[]): string {
  return [...entries]
    .sort((a, b) => (a.name < b.name ? -1 : 1))
    .map((entry) => `${entry.sha256}  ${entry.name}\n`)
    .join('');
}

/**
 * Writes `pirc-release.json` and `SHA256SUMS` beside the final assets. The sums
 * list every asset and the release file, so one `sha256sum -c` covers all.
 */
export function writeReleaseFiles(
  dir: string,
  names: string[],
  input: { version: string; commit: string; facts: Facts; built: BuiltImage[] },
): ReleaseFile {
  const assets = names.map((name) => {
    const bytes = readFileSync(path.join(dir, name));
    return { name, platform: assetPlatform(name), sha256: sha256Hex(bytes), size: bytes.length };
  });
  const file = buildReleaseFile({ ...input, assets });
  const text = JSON.stringify(file, null, 2) + '\n';
  writeFileSync(path.join(dir, RELEASE_FILE), text);
  requireImageDigests(input.built, file.images);
  writeFileSync(
    path.join(dir, SUMS_FILE),
    sumsText([...assets, { name: RELEASE_FILE, sha256: sha256Hex(Buffer.from(text)) }]),
  );
  return file;
}

/**
 * Runs the Rust validator, the code the Gateway reads the file with, on a
 * release file: it is checked against a one-entry index for the same release.
 */
export function validateReleaseFile(file: string): void {
  const release = JSON.parse(readFileSync(file, 'utf8')) as ReleaseFile;
  const scratch = mkdtempSync(path.join(tmpdir(), 'pirc-release-file-'));
  try {
    const index = path.join(scratch, 'index.json');
    writeFileSync(
      index,
      JSON.stringify({
        format: 1,
        updatedAt: '2026-01-01T00:00:00Z',
        releases: [
          {
            version: release.version,
            tag: release.tag,
            publishedAt: '2026-01-01T00:00:00Z',
            status: 'supported',
            prerelease: isPrerelease(release.version),
            summary: { en: release.tag },
          },
        ],
        advisories: [],
      }),
    );
    const result = runValidator([index, file]);
    if (result.code !== 0)
      throw new Error(`${RELEASE_FILE} is invalid: ${result.err.trim() || `exit ${result.code}`}`);
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

// -- Checking what a draft serves ---------------------------------------------

export function parseSums(text: string): Map<string, string> {
  const sums = new Map<string, string>();
  for (const line of text.split('\n').filter(Boolean)) {
    const found = /^([0-9a-f]{64})  ([^/\s]+)$/.exec(line);
    if (!found) throw new Error(`${SUMS_FILE}: malformed line: ${line}`);
    if (sums.has(found[2]!)) throw new Error(`${SUMS_FILE}: ${found[2]} is listed twice`);
    sums.set(found[2]!, found[1]!);
  }
  return sums;
}

function difference(left: string[], right: string[]): string[] {
  return left.filter((name) => !right.includes(name));
}

function sameSet(what: string, actual: string[], wanted: string[]): void {
  const missing = difference(wanted, actual);
  const extra = difference(actual, wanted);
  if (missing.length || extra.length)
    throw new Error(`${what}: missing [${missing.join(', ')}], unexpected [${extra.join(', ')}]`);
}

/**
 * The re-download check. `downloaded` holds what the draft release serves;
 * `expected` holds what the build produced. The draft passes only when its
 * file list is exactly the assets plus the two files, `SHA256SUMS` and
 * `pirc-release.json` agree with every downloaded byte, the image rule holds,
 * and the downloaded files are the very bytes the build wrote (so replacing an
 * asset together with both files is caught too). Throws with the file at fault.
 */
export function verifyDownloadedAssets(input: {
  downloaded: string;
  /** The build's own files; without them the draft is checked against its own two files only. */
  expected?: string;
  assetNames: string[];
  built: BuiltImage[];
}): void {
  const { downloaded, expected, assetNames, built } = input;
  const all = [...assetNames, RELEASE_FILE, SUMS_FILE];
  sameSet('draft files', readdirSync(downloaded), all);
  const actual = new Map(
    all.map((name) => [name, sha256Hex(readFileSync(path.join(downloaded, name)))] as const),
  );

  const sums = parseSums(readFileSync(path.join(downloaded, SUMS_FILE), 'utf8'));
  sameSet(SUMS_FILE, [...sums.keys()], [...assetNames, RELEASE_FILE]);
  for (const [name, hash] of sums)
    if (actual.get(name) !== hash) throw new Error(`${name}: SHA-256 differs from ${SUMS_FILE}`);

  const release = JSON.parse(
    readFileSync(path.join(downloaded, RELEASE_FILE), 'utf8'),
  ) as ReleaseFile;
  sameSet(
    `${RELEASE_FILE} assets`,
    release.assets.map((asset) => asset.name),
    assetNames,
  );
  for (const asset of release.assets) {
    const bytes = readFileSync(path.join(downloaded, asset.name));
    if (asset.sha256 !== actual.get(asset.name))
      throw new Error(`${asset.name}: SHA-256 differs from ${RELEASE_FILE}`);
    if (asset.size !== bytes.length)
      throw new Error(`${asset.name}: size differs from ${RELEASE_FILE}`);
  }
  requireImageDigests(built, release.images);

  if (expected)
    for (const name of all)
      if (sha256Hex(readFileSync(path.join(expected, name))) !== actual.get(name))
        throw new Error(`${name}: the draft serves other bytes than the build produced`);
}

type ApiAsset = { name: string; size: number; digest?: string | null };

/** What the GitHub API lists for the draft against the files that were uploaded. */
export function verifyApiAssets(listed: ApiAsset[], dir: string, names: string[]): void {
  sameSet(
    'draft asset list',
    listed.map((asset) => asset.name),
    names,
  );
  for (const asset of listed) {
    const bytes = readFileSync(path.join(dir, asset.name));
    if (asset.size !== bytes.length) throw new Error(`${asset.name}: GitHub lists another size`);
    if (typeof asset.digest === 'string' && asset.digest !== `sha256:${sha256Hex(bytes)}`)
      throw new Error(`${asset.name}: GitHub lists another digest`);
  }
}

/** Assets are added only while the release is a draft. */
export function requireDraft(release: { tag_name?: string; draft?: boolean }): void {
  if (release.draft !== true)
    throw new Error(
      `release ${release.tag_name} is not a draft; nothing is uploaded after publishing`,
    );
}
