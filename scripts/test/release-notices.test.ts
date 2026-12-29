import { expect, test } from 'bun:test';
import {
  mkdtempSync,
  mkdirSync,
  writeFileSync,
  readFileSync,
  existsSync,
  rmSync,
  renameSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { copyNotices, copyProjectLicense, verifyNotices } from '../release-notices.js';

const read = (file: string) => readFileSync(path.resolve(import.meta.dir, '../..', file), 'utf8');

test('the app and server ship the same port notices', () => {
  const notice = read('apps/app/assets/PORTED-NOTICES.txt');
  for (const name of ['Mermaid', 'cose-base', 'layout-base', 'croner', 'pi-ai'])
    expect(notice).toContain(`\n${name} `);
  expect(read('scripts/package-release.ts')).toContain("path.join(notices, 'PORTED-NOTICES.txt')");
  for (const workflow of ['release', 'linux-archives'])
    expect(
      read(`.github/workflows/${workflow}.yml`).includes('third-party-notices/PORTED-NOTICES.txt'),
    ).toBe(true);
  expect(read('scripts/package-macos-app.ts')).toContain('assets/PORTED-NOTICES.txt');
  expect(read('nix/package.nix')).toContain('"$licenses/PORTED-NOTICES.txt"');
  expect(read('nix/web.nix')).toContain('../apps/app/assets\n');
  expect(read('deploy/docker/Containerfile')).toContain('/out/notices/PORTED-NOTICES.txt');
  // The second build of the Docker update test copies what the Containerfile reads.
  for (const file of ['scripts/crate-notices.py', 'apps/app/assets/PORTED-NOTICES.txt'])
    expect(read('deploy/docker/next-build.py')).toContain(`"${file}"`);
});

test('release checks the installed crate inventory for each delivery path', () => {
  const release = read('.github/workflows/release.yml');
  expect(release).toContain('darwin-arm64/third-party-notices/rust');
  expect(read('.github/workflows/linux-archives.yml')).toContain(
    'crate-notices.py" "$GITHUB_WORKSPACE/Cargo.lock" "$archive/third-party-notices/rust"',
  );
  expect(release).toContain('for role in gateway node updater; do');
  expect(release).toContain('crate-notices.py Cargo.lock "$notices/rust"');
  expect(read('deploy/docker/Containerfile.dockerignore')).toContain('!scripts/crate-notices.py');
  expect(read('deploy/docker/Containerfile')).toContain(
    'crate-notices.py Cargo.lock /out/notices/rust --vendor /tmp/vendor',
  );
  const nix = read('nix/package.nix');
  expect(nix).toContain('--vendor "$cargoDeps"');
  expect(nix.slice(nix.indexOf('installCheckPhase'))).toContain(
    'crate-notices.py Cargo.lock "$out/share/licenses/pirc-${role}/rust"',
  );
});

function crate(root: string, name: string, metadata = '') {
  const folder = path.join(root, 'vendor', name);
  mkdirSync(folder, { recursive: true });
  const identity = `name = "${name}"\nversion = "1.0.0"\n`;
  writeFileSync(path.join(folder, 'Cargo.toml'), `[package]\n${identity}${metadata}`);
  const lock = path.join(root, 'Cargo.lock');
  writeFileSync(lock, `[[package]]\n${identity}source = "registry+test"\n`, { flag: 'a' });
  return folder;
}

test('Nix groups crates by source, with unrelated manifests inside crates', () => {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-nix-'));
  try {
    const folder = crate(root, 'dep', 'license-file = "terms.txt"');
    writeFileSync(path.join(folder, 'terms.txt'), 'Custom terms');
    mkdirSync(path.join(folder, 'example'));
    writeFileSync(path.join(folder, 'example/Cargo.toml'), 'not a crate in the lockfile');
    const vendor = path.join(root, 'vendor');
    const registry = path.join(vendor, 'source-registry-0');
    mkdirSync(registry);
    renameSync(folder, path.join(registry, 'dep-1.0.0'));
    const out = path.join(root, 'notices');
    copyNotices(vendor, out, path.join(root, 'Cargo.lock'));
    expect(readFileSync(path.join(out, 'dep-1.0.0/terms.txt'), 'utf8')).toBe('Custom terms');
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test('all locked versions need their own licence, including when a vendor licence exists', () => {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-vendor-'));
  try {
    const yaml = crate(root, 'yaml-rust2');
    for (const name of ['MIT-LICENSE', 'Apache-LICENSE'])
      writeFileSync(path.join(yaml, name), name);
    const mit = crate(root, 'example', 'license = "MIT"\nauthors = ["Example Authors"]');
    mkdirSync(path.join(mit, 'native'));
    writeFileSync(path.join(mit, 'native/LICENSE'), 'Nested vendor');
    const out = path.join(root, 'rust');
    const lock = path.join(root, 'Cargo.lock');
    const vendor = path.join(root, 'vendor');
    copyNotices(vendor, out, lock);
    for (const name of ['MIT-LICENSE', 'Apache-LICENSE'])
      expect(readFileSync(path.join(out, 'yaml-rust2', name), 'utf8')).toBe(name);
    const generated = path.join(out, 'example/LICENSE-MIT');
    expect(readFileSync(generated, 'utf8')).toContain('Copyright (c) Example Authors');
    expect(readFileSync(generated, 'utf8')).toContain('Permission is hereby granted');
    verifyNotices(out, lock);
    rmSync(generated);
    expect(() => verifyNotices(out, lock)).toThrow('example');
    const other = crate(root, 'unlicensed', 'license = "MIT"');
    expect(() => copyNotices(vendor, out, lock)).toThrow('unlicensed');
    rmSync(other, { recursive: true });
    expect(() => copyNotices(vendor, out, lock)).toThrow('unlicensed');
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test('retains nested QuickJS and other vendored notices without source code', () => {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-notices-'));
  try {
    const vendor = path.join(root, 'vendor');
    const out = path.join(root, 'notices');
    const quickjs = path.join(vendor, 'rquickjs-sys', 'quickjs');
    mkdirSync(quickjs, { recursive: true });
    writeFileSync(path.join(quickjs, 'LICENSE'), 'QuickJS MIT notice');
    writeFileSync(path.join(quickjs, 'quickjs.c'), 'not shipped');
    crate(root, 'rquickjs-sys', 'license = "MIT"\nauthors = ["Wrapper authors"]');
    copyNotices(vendor, out, path.join(root, 'Cargo.lock'));
    expect(readFileSync(path.join(out, 'rquickjs-sys/quickjs/LICENSE'), 'utf8')).toBe(
      'QuickJS MIT notice',
    );
    expect(existsSync(path.join(out, 'rquickjs-sys/quickjs/quickjs.c'))).toBe(false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test('native and standalone web staging retain the project license and dependency terms', () => {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-release-license-'));
  try {
    const source = path.join(root, 'source');
    const vendor = path.join(source, 'vendor', 'dependency');
    crate(source, 'dependency');
    mkdirSync(vendor, { recursive: true });
    const license = readFileSync(new URL('../../LICENSE', import.meta.url), 'utf8');
    writeFileSync(path.join(source, 'LICENSE'), license);
    writeFileSync(path.join(vendor, 'LICENSE'), 'Dependency license remains separate');
    for (const name of ['native', 'web']) {
      const stage = path.join(root, name);
      copyProjectLicense(source, stage);
      copyNotices(
        path.join(source, 'vendor'),
        path.join(stage, 'third-party-notices'),
        path.join(source, 'Cargo.lock'),
      );
      expect(readFileSync(path.join(stage, 'LICENSE'), 'utf8')).toBe(license);
      expect(readFileSync(path.join(stage, 'third-party-notices/dependency/LICENSE'), 'utf8')).toBe(
        'Dependency license remains separate',
      );
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test('missing project license prevents staging an apparently licensed archive', () => {
  const root = mkdtempSync(path.join(tmpdir(), 'pirc-release-license-'));
  try {
    expect(() => copyProjectLicense(root, path.join(root, 'stage'))).toThrow();
    expect(existsSync(path.join(root, 'stage'))).toBe(false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
