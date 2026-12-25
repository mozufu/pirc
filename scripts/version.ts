import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const manifest = 'package.json';
const mobile = 'apps/app/pubspec.yaml';
const appVersion = 'apps/app/lib/src/settings/settings_widgets.dart';
/** The macOS app's version settings, which its Info.plist reads. */
const macosVersion = 'apps/app/macos/Runner/Configs/Version.xcconfig';
/**
 * `version: <release version>+<build>` of the Flutter app. Flutter turns it into the Android
 * `versionName` (the part before `+`, a stage included) and `versionCode` (the build number).
 * The build number is a counter that every bump raises by one, whatever the stage, and a bump
 * must raise the version, so the code rises with the version across `0.11.0-dev.N`,
 * `-alpha.N`, `-beta.N`, `-rc.N` and the stable release (P56).
 */
function mobileVersion(text: string): { version: string; code: number } {
  const value = field(text, /(?:^|\n)version:\s*([0-9A-Za-z.-]+\+[0-9]+)/);
  const [version, build] = value.split('+');
  const code = Number(build);
  parseVersion(version!);
  if (!Number.isInteger(code) || code < 1 || code > 2100000000)
    throw new Error('Invalid Flutter Android versionCode');
  return { version: version!, code };
}
function dartAppVersion(text: string): string {
  return field(text, /(?:^|\n)const appVersion = '([^']+)';/);
}
function dartAppBuild(text: string): number {
  return Number(field(text, /(?:^|\n)const appBuild = (\d+);/));
}
/** The `+<build>` of the Flutter app: Android's `versionCode`, macOS's `CFBundleVersion`. */
export function appBuildNumber(root: string): number {
  return mobileVersion(readFileSync(path.join(root, mobile), 'utf8')).code;
}
/** The lines of the macOS version settings for `version`. */
export function macosVersionSettings(version: string): { full: string; short: string } {
  const { major, minor, patch } = parseVersion(version);
  return { full: version, short: `${major}.${minor}.${patch}` };
}
function macosCurrent(text: string): { full: string; short: string } {
  return {
    full: field(text, /(?:^|\n)PIRC_VERSION = ([^\n]*)/),
    short: field(text, /(?:^|\n)PIRC_SHORT_VERSION = ([^\n]*)/),
  };
}
/** Throws unless the macOS settings are those of `version`. */
function checkMacos(text: string, version: string): void {
  const actual = macosCurrent(text);
  const wanted = macosVersionSettings(version);
  if (actual.full !== wanted.full || actual.short !== wanted.short)
    throw new Error('macOS app version mismatch');
}
/** The Rust workspace (docs/development/historical-records.md): every member inherits `[workspace.package]`. */
const cargo = 'Cargo.toml';
const cargoLock = 'Cargo.lock';
/** The line of `version = "…"` in `[workspace.package]`, and its value. */
function cargoVersionLine(lines: string[]): { index: number; version: string } {
  const start = lines.findIndex((line) => line.trim() === '[workspace.package]');
  for (let index = start + 1; start >= 0 && index < lines.length; index++) {
    if (lines[index]!.trimStart().startsWith('[')) break;
    const match = /^version\s*=\s*"([^"]+)"\s*$/.exec(lines[index]!.trim());
    if (match) return { index, version: match[1]! };
  }
  throw new Error('Expected version in [workspace.package] of Cargo.toml');
}
function cargoVersion(text: string): string {
  return cargoVersionLine(text.split('\n')).version;
}
/** Versions of the workspace's own packages (no `source`) in Cargo.lock. */
function cargoLockVersions(text: string): Array<[string, string]> {
  return text
    .split('[[package]]')
    .slice(1)
    .filter((entry) => !/\nsource = /.test(entry))
    .map((entry) => [field(entry, /\nname = "([^"]+)"/), field(entry, /\nversion = "([^"]+)"/)]);
}
/** The pre-release stages in order of precedence (P56): `dev` < `alpha` < `beta` < `rc`. */
export const STAGES = ['dev', 'alpha', 'beta', 'rc'] as const;
export type Stage = (typeof STAGES)[number];
export type ParsedVersion = {
  major: number;
  minor: number;
  patch: number;
  /** Absent for a stable version. */
  stage?: Stage;
  /** The positive number after the stage; 0 for a stable version. */
  number: number;
};

/**
 * `MAJOR.MINOR.PATCH`, optionally `-dev.N`, `-alpha.N`, `-beta.N` or `-rc.N` (P56). Numbers
 * have no leading zeros and at most nine digits (so they are exact everywhere); `N` is
 * positive. No leading `v`, no build metadata. Mirrors `crates/pirc-release-info`.
 */
const VERSION =
  /^(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})(?:-(dev|alpha|beta|rc)\.([1-9]\d{0,8}))?$/;

export function parseVersion(value: string): ParsedVersion {
  const found = VERSION.exec(value);
  if (!found)
    throw new Error(
      `Expected MAJOR.MINOR.PATCH, optionally followed by -dev.N, -alpha.N, -beta.N or -rc.N (N a positive integer without leading zeros; no v, no build metadata): ${value}`,
    );
  return {
    major: Number(found[1]),
    minor: Number(found[2]),
    patch: Number(found[3]),
    ...(found[4] ? { stage: found[4] as Stage } : {}),
    number: found[5] ? Number(found[5]) : 0,
  };
}

/**
 * Precedence (P56): the numbers of MAJOR.MINOR.PATCH, then a release above any staged version
 * of the same numbers, then the stage (`dev` < `alpha` < `beta` < `rc`, an explicit order, not
 * the alphabetical one of SemVer), then N. Negative, zero or positive like `Array.sort`.
 */
export function compareVersions(left: string, right: string): number {
  const a = parseVersion(left);
  const b = parseVersion(right);
  for (const key of ['major', 'minor', 'patch'] as const)
    if (a[key] !== b[key]) return a[key] - b[key];
  if (!a.stage || !b.stage) return (a.stage ? 0 : 1) - (b.stage ? 0 : 1);
  return STAGES.indexOf(a.stage) - STAGES.indexOf(b.stage) || a.number - b.number;
}

/**
 * Whether the release is a pre-release. The one source of GitHub's `prerelease` flag and the
 * index's `prerelease` field: both are derived from the version, so they cannot disagree (P56).
 */
export function isPrerelease(version: string): boolean {
  return parseVersion(version).stage !== undefined;
}
function field(text: string, pattern: RegExp): string {
  const matches = [...text.matchAll(new RegExp(pattern.source, 'g'))];
  if (matches.length !== 1) throw new Error('Expected exactly one version field');
  return matches[0]![1]!;
}
export function checkVersions(root: string): string {
  const read = (file: string) => readFileSync(path.join(root, file), 'utf8');
  const version = JSON.parse(read(manifest)).version as string;
  parseVersion(version);
  const flutter = mobileVersion(read(mobile));
  if (flutter.version !== version) throw new Error('Flutter version mismatch');
  if (dartAppVersion(read(appVersion)) !== version) throw new Error('App version mismatch');
  if (dartAppBuild(read(appVersion)) !== flutter.code) throw new Error('App build number mismatch');
  checkMacos(read(macosVersion), version);
  if (cargoVersion(read(cargo)) !== version) throw new Error(`Version mismatch: ${cargo}`);
  for (const [name, locked] of cargoLockVersions(read(cargoLock)))
    if (locked !== version)
      throw new Error(`Lockfile mismatch: ${name} in ${cargoLock}; run cargo update --workspace`);
  return version;
}
export function bumpVersion(root: string, next: string): void {
  const read = (file: string) => readFileSync(path.join(root, file), 'utf8');
  const mobileText = read(mobile);
  const mobileCurrent = mobileVersion(mobileText);
  if (mobileCurrent.code >= 2100000000) throw new Error('Flutter Android versionCode exhausted');
  const current = checkVersions(root);
  parseVersion(next);
  if (compareVersions(next, current) <= 0) throw new Error('Version must increase');
  const appVersionText = read(appVersion);
  if (dartAppVersion(appVersionText) !== current) throw new Error('App version mismatch');
  const cargoLines = read(cargo).split('\n');
  const cargoLine = cargoVersionLine(cargoLines);
  const macosText = read(macosVersion);
  const macos = macosVersionSettings(next);
  // Validate every input before writing anything. No git/network/release side effects.
  const manifestJson = JSON.parse(read(manifest));
  manifestJson.version = next;
  writeFileSync(path.join(root, manifest), JSON.stringify(manifestJson, null, 2) + '\n');
  writeFileSync(
    path.join(root, appVersion),
    appVersionText
      .replace(/(^|\n)const appVersion = '[^']+';/, `$1const appVersion = '${next}';`)
      .replace(/(^|\n)const appBuild = \d+;/, `$1const appBuild = ${mobileCurrent.code + 1};`),
  );
  writeFileSync(
    path.join(root, mobile),
    mobileText.replace(/(^|\n)version:[^\n]+/, `$1version: ${next}+${mobileCurrent.code + 1}`),
  );
  writeFileSync(
    path.join(root, macosVersion),
    macosText
      .replace(/(^|\n)PIRC_VERSION = [^\n]*/, `$1PIRC_VERSION = ${macos.full}`)
      .replace(/(^|\n)PIRC_SHORT_VERSION = [^\n]*/, `$1PIRC_SHORT_VERSION = ${macos.short}`),
  );
  cargoLines[cargoLine.index] = cargoLines[cargoLine.index]!.replace(
    `"${cargoLine.version}"`,
    `"${next}"`,
  );
  writeFileSync(path.join(root, cargo), cargoLines.join('\n'));
}
if (import.meta.main) {
  const root = path.resolve(import.meta.dir, '..');
  const [command, version, ...extra] = process.argv.slice(2);
  if (command === 'check' && !version) console.log(`Versions synchronized: ${checkVersions(root)}`);
  else if (command === 'bump' && version && !extra.length) {
    bumpVersion(root, version);
    console.log(
      `Bumped to ${version} (Android build ${mobileVersion(readFileSync(path.join(root, mobile), 'utf8')).code}). Run cargo update --workspace, then bun run version:check.`,
    );
  } else throw new Error('Usage: bun scripts/version.ts check | bump <version>');
}
