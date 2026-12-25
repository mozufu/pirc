import { version } from '../../package.json';
import { afterEach, expect, it } from 'bun:test';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { tmpdir } from 'node:os';
import {
  bumpVersion,
  checkVersions,
  compareVersions,
  isPrerelease,
  parseVersion,
} from '../version.js';
const dirs: string[] = [];
const macosSettings = 'apps/app/macos/Runner/Configs/Version.xcconfig';
afterEach(() => {
  for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});
function fixture() {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-version-'));
  dirs.push(root);
  writeFileSync(
    path.join(root, 'package.json'),
    JSON.stringify({ name: 'test', version: '0.1.0' }),
  );
  mkdirSync(path.join(root, 'apps/app'), { recursive: true });
  writeFileSync(path.join(root, 'apps/app/pubspec.yaml'), 'name: pirc_app\nversion: 0.1.0+7\n');
  mkdirSync(path.join(root, 'apps/app/lib/src/settings'), { recursive: true });
  writeFileSync(
    path.join(root, 'apps/app/lib/src/settings/settings_widgets.dart'),
    "const appVersion = '0.1.0';\nconst appBuild = 7;\n",
  );
  mkdirSync(path.join(root, 'apps/app/macos/Runner/Configs'), { recursive: true });
  writeFileSync(
    path.join(root, macosSettings),
    '// Comment.\nPIRC_VERSION = 0.1.0\nPIRC_SHORT_VERSION = 0.1.0\n',
  );
  writeFileSync(
    path.join(root, 'Cargo.toml'),
    '[workspace]\nmembers = ["crates/*"]\n\n[workspace.package]\nauthors = ["a"]\nversion = "0.1.0"\n\n[workspace.dependencies]\nversion = "9"\n',
  );
  writeFileSync(
    path.join(root, 'Cargo.lock'),
    'version = 4\n\n[[package]]\nname = "dep"\nversion = "9.9.9"\nsource = "registry+https://github.com/rust-lang/crates.io-index"\n\n[[package]]\nname = "pirc-node"\nversion = "0.1.0"\n',
  );
  return root;
}
it('uses the Flutter manifest as Android version metadata and increments its build number', () => {
  const root = fixture();
  expect(checkVersions(root)).toBe('0.1.0');
  bumpVersion(root, '0.2.0');
  expect(JSON.parse(readFileSync(path.join(root, 'package.json'), 'utf8')).version).toBe('0.2.0');
  expect(readFileSync(path.join(root, 'apps/app/pubspec.yaml'), 'utf8')).toContain(
    'version: 0.2.0+8',
  );
  expect(
    readFileSync(path.join(root, 'apps/app/lib/src/settings/settings_widgets.dart'), 'utf8'),
  ).toBe("const appVersion = '0.2.0';\nconst appBuild = 8;\n");
  const cargoToml = readFileSync(path.join(root, 'Cargo.toml'), 'utf8');
  expect(cargoToml).toContain('authors = ["a"]\nversion = "0.2.0"');
  // Only [workspace.package] follows the product version.
  expect(cargoToml).toContain('[workspace.dependencies]\nversion = "9"');
  // Registry dependencies keep their own versions; workspace packages follow.
  expect(() => checkVersions(root)).toThrow('Lockfile mismatch: pirc-node');
  const cargoLock = path.join(root, 'Cargo.lock');
  writeFileSync(cargoLock, readFileSync(cargoLock, 'utf8').replaceAll('0.1.0', '0.2.0'));
  expect(checkVersions(root)).toBe('0.2.0');
  expect(() => bumpVersion(root, '0.2.0')).toThrow('increase');
  expect(() => bumpVersion(root, '0.1.9')).toThrow('increase');
});
it('rejects an app build number that differs from the Flutter manifest', () => {
  const root = fixture();
  writeFileSync(
    path.join(root, 'apps/app/lib/src/settings/settings_widgets.dart'),
    "const appVersion = '0.1.0';\nconst appBuild = 6;\n",
  );
  expect(() => checkVersions(root)).toThrow('App build number mismatch');
});
it('rejects mismatches and malformed versions without writing', () => {
  for (const version of ['v0.2.0', '0.02.0', '0.2', '-1.2.0'])
    expect(() => parseVersion(version)).toThrow();
  const root = fixture();
  writeFileSync(path.join(root, 'package.json'), JSON.stringify({ version: '0.9.0' }));
  expect(() => bumpVersion(root, '1.0.0')).toThrow('mismatch');
  expect(JSON.parse(readFileSync(path.join(root, 'package.json'), 'utf8')).version).toBe('0.9.0');
  const appVersion = fixture();
  writeFileSync(
    path.join(appVersion, 'apps/app/lib/src/settings/settings_widgets.dart'),
    "const appVersion = '0.9.0';\nconst appBuild = 7;\n",
  );
  expect(() => bumpVersion(appVersion, '1.0.0')).toThrow('App version mismatch');
  expect(JSON.parse(readFileSync(path.join(appVersion, 'package.json'), 'utf8')).version).toBe(
    '0.1.0',
  );
  const cargo = fixture();
  writeFileSync(
    path.join(cargo, 'Cargo.toml'),
    '[workspace]\n\n[workspace.package]\nversion = "0.2.0"\n',
  );
  expect(() => checkVersions(cargo)).toThrow('Version mismatch: Cargo.toml');
  writeFileSync(path.join(cargo, 'Cargo.toml'), '[workspace]\n');
  expect(() => bumpVersion(cargo, '1.0.0')).toThrow('Cargo.toml');
  expect(JSON.parse(readFileSync(path.join(cargo, 'package.json'), 'utf8')).version).toBe('0.1.0');
});
it('keeps the actual repository versions synchronized', () => {
  expect(checkVersions(path.resolve(import.meta.dir, '../..'))).toBe(version);
});

it('rejects a mismatched Flutter version or exhausted Android build number before writing', () => {
  for (const mobileVersion of ['0.9.0+7', '0.1.0+2100000000']) {
    const root = fixture();
    writeFileSync(path.join(root, 'apps/app/pubspec.yaml'), `version: ${mobileVersion}\n`);
    expect(() => bumpVersion(root, '0.2.0')).toThrow(/Flutter/);
    expect(JSON.parse(readFileSync(path.join(root, 'package.json'), 'utf8')).version).toBe('0.1.0');
    expect(readFileSync(path.join(root, 'apps/app/pubspec.yaml'), 'utf8')).toContain(
      `version: ${mobileVersion}`,
    );
  }
});

const cases = JSON.parse(
  readFileSync(path.resolve(import.meta.dir, '../../fixtures/release-info/cases.json'), 'utf8'),
).precedence as {
  ordered: string[];
  equal: string[][];
  valid: string[];
  invalid: string[];
  prerelease: Record<string, boolean>;
};

it('parses the five forms of a release version', () => {
  expect(parseVersion('0.11.0')).toEqual({ major: 0, minor: 11, patch: 0, number: 0 });
  for (const stage of ['dev', 'alpha', 'beta', 'rc'] as const)
    expect(parseVersion(`0.11.0-${stage}.12`)).toEqual({
      major: 0,
      minor: 11,
      patch: 0,
      stage,
      number: 12,
    });
});

it('refuses every other form', () => {
  for (const version of [
    '0.11.0-dev',
    '0.11.0-dev.0',
    '0.11.0-dev.01',
    '0.11.0-foo.1',
    '0.11.0-rc.1.2',
    'v0.11.0',
    '0.11.0+x',
    '0.11.0-rc.1+x',
    '0.11.0-Rc.1',
    '0.11.0-dev.-1',
    ' 0.11.0',
    '0.11.0\n',
    '',
  ])
    expect(() => parseVersion(version), JSON.stringify(version)).toThrow();
});

it('agrees with the shared cases of the Rust and Dart readers', () => {
  for (const version of cases.valid) expect(() => parseVersion(version), version).not.toThrow();
  for (const version of cases.invalid) expect(() => parseVersion(version), version).toThrow();
  for (const [version, flag] of Object.entries(cases.prerelease))
    expect(isPrerelease(version), version).toBe(flag);
  for (const [low, high] of cases.equal) expect(compareVersions(low!, high!)).toBe(0);
  cases.ordered.forEach((low, at) =>
    cases.ordered.slice(at + 1).forEach((high) => {
      expect(compareVersions(low, high), `${low} < ${high}`).toBeLessThan(0);
      expect(compareVersions(high, low), `${high} > ${low}`).toBeGreaterThan(0);
    }),
  );
});

it('orders dev < alpha < beta < rc < stable, by the explicit stage order', () => {
  const chain = [
    '0.11.0-dev.128',
    '0.11.0-alpha.1',
    '0.11.0-beta.1',
    '0.11.0-rc.1',
    '0.11.0',
    '0.11.1-dev.1',
  ];
  expect([...chain].reverse().sort(compareVersions)).toEqual(chain);
  // Not the alphabetical order of SemVer, which would put dev after beta.
  expect(compareVersions('0.11.0-dev.1', '0.11.0-beta.1')).toBeLessThan(0);
  expect(compareVersions('0.11.0-dev.9', '0.11.0-dev.10')).toBeLessThan(0);
  expect(compareVersions('0.10.9', '0.11.0-dev.1')).toBeLessThan(0);
  expect(compareVersions('0.11.0-rc.9', '0.10.0')).toBeGreaterThan(0);
});

it('derives the pre-release flag from the version', () => {
  expect(isPrerelease('0.11.0')).toBe(false);
  for (const stage of ['dev', 'alpha', 'beta', 'rc'])
    expect(isPrerelease(`0.11.0-${stage}.1`)).toBe(true);
  expect(() => isPrerelease('0.11.0-dev')).toThrow();
});

/** What `cargo update --workspace` does. */
function syncLocks(root: string, next: string): void {
  writeFileSync(
    path.join(root, 'Cargo.lock'),
    readFileSync(path.join(root, 'Cargo.lock'), 'utf8').replace(
      /(\nversion = ")(0\.1\.0|0\.2\.0[^"]*)(?=")/g,
      `$1${next}`,
    ),
  );
}

it('bumps to a staged version, keeps the build number rising and refuses to go back', () => {
  const root = fixture();
  const steps = [
    '0.2.0-dev.1',
    '0.2.0-dev.2',
    '0.2.0-alpha.1',
    '0.2.0-beta.1',
    '0.2.0-rc.1',
    '0.2.0',
  ];
  let code = 7;
  for (const next of steps) {
    bumpVersion(root, next);
    code += 1;
    expect(readFileSync(path.join(root, 'apps/app/pubspec.yaml'), 'utf8')).toContain(
      `version: ${next}+${code}`,
    );
    expect(JSON.parse(readFileSync(path.join(root, 'package.json'), 'utf8')).version).toBe(next);
    expect(readFileSync(path.join(root, 'Cargo.toml'), 'utf8')).toContain(`version = "${next}"`);
    expect(
      readFileSync(path.join(root, 'apps/app/lib/src/settings/settings_widgets.dart'), 'utf8'),
    ).toBe(`const appVersion = '${next}';\nconst appBuild = ${code};\n`);
    syncLocks(root, next);
    expect(checkVersions(root)).toBe(next);
  }
  // Neither an earlier stage of the same numbers nor the same version is a bump.
  for (const back of ['0.2.0-rc.2', '0.2.0-dev.9', '0.2.0'])
    expect(() => bumpVersion(root, back)).toThrow('increase');
  // From a staged version the next stage, a higher number and the release are bumps.
  const staged = fixture();
  bumpVersion(staged, '0.2.0-beta.2');
  syncLocks(staged, '0.2.0-beta.2');
  for (const back of ['0.2.0-beta.1', '0.2.0-alpha.9', '0.2.0-dev.99', '0.1.9'])
    expect(() => bumpVersion(staged, back)).toThrow('increase');
  for (const bad of ['0.2.0-beta', '0.2.0-beta.0', '0.2.0-foo.1', 'v0.2.1', '0.2.1+x'])
    expect(() => bumpVersion(staged, bad)).toThrow();
});

it('carries the version to the macOS app: in full, and as digits and dots', () => {
  const root = fixture();
  const read = () => readFileSync(path.join(root, macosSettings), 'utf8');
  bumpVersion(root, '0.2.0-dev.3');
  expect(read()).toBe('// Comment.\nPIRC_VERSION = 0.2.0-dev.3\nPIRC_SHORT_VERSION = 0.2.0\n');
  syncLocks(root, '0.2.0-dev.3');
  expect(checkVersions(root)).toBe('0.2.0-dev.3');
  for (const wrong of [
    'PIRC_VERSION = 0.2.0\nPIRC_SHORT_VERSION = 0.2.0\n',
    'PIRC_VERSION = 0.2.0-dev.3\nPIRC_SHORT_VERSION = 0.2.0.3\n',
  ]) {
    writeFileSync(path.join(root, macosSettings), wrong);
    expect(() => checkVersions(root)).toThrow('macOS app version mismatch');
    expect(() => bumpVersion(root, '0.3.0')).toThrow('macOS app version mismatch');
  }
});

it('the macOS Info.plist takes its version from those settings', () => {
  const read = (file: string) =>
    readFileSync(path.resolve(import.meta.dir, '../../apps/app/macos/Runner', file), 'utf8');
  const plist = read('Info.plist');
  for (const [key, value] of [
    ['CFBundleShortVersionString', '$(PIRC_SHORT_VERSION)'],
    ['CFBundleVersion', '$(FLUTTER_BUILD_NUMBER)'],
    ['PircVersion', '$(PIRC_VERSION)'],
  ])
    expect(plist).toContain(`<key>${key}</key>\n\t<string>${value}</string>`);
  expect(read('Configs/AppInfo.xcconfig')).toContain('#include "Version.xcconfig"\n');
});
