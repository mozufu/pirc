import { expect, it } from 'bun:test';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { assetPlatform } from '../release-files.js';
import {
  GLIBC_CEILING,
  MACOS_APP_PLATFORM,
  TARGETS,
  macosAppName,
  maxGlibc,
  nativeArchiveName,
  releaseTarget,
  releaseText,
  requireGlibc,
} from '../release-target.js';

const repo = path.resolve(import.meta.dir, '../..');

it('names the three native archives and the platform each one has in pirc-release.json', () => {
  expect(TARGETS.map((target) => nativeArchiveName('0.11.0', target))).toEqual([
    'pirc-v0.11.0-darwin-arm64.tar.gz',
    'pirc-v0.11.0-linux-x86_64.tar.gz',
    'pirc-v0.11.0-linux-arm64.tar.gz',
  ]);
  expect(TARGETS.map((target) => assetPlatform(nativeArchiveName('0.11.0-rc.1', target)))).toEqual([
    'macos-arm64',
    'linux-x86_64',
    'linux-arm64',
  ]);
  expect(assetPlatform('pirc-web-v0.11.0.tar.gz')).toBe('web');
  expect(() => assetPlatform('pirc-v0.11.0-linux-riscv64.tar.gz')).toThrow('no platform');
});

it('the macOS app has a platform no native archive and no host has', () => {
  expect(macosAppName('0.11.0-dev.3')).toBe('pirc-app-v0.11.0-dev.3-macos-arm64.zip');
  expect(assetPlatform(macosAppName('0.11.0-dev.3'))).toBe('macos-app');
  expect(TARGETS.map((target) => target.platform)).not.toContain(MACOS_APP_PLATFORM);
  // The updater picks its archive by platform and by this name prefix.
  expect(macosAppName('0.11.0').startsWith('pirc-v')).toBe(false);
  // Another zip is not taken for the app.
  for (const name of ['pirc-v0.11.0-macos-arm64.zip', 'pirc-app-v0.11.0-macos-x86_64.zip'])
    expect(() => assetPlatform(name)).toThrow('no platform');
});

it('the Linux platforms are the names the Gateway and node report for themselves', () => {
  // crates/pirc-protocol/src/host.rs: `<os>-<arch>` with aarch64 spelled arm64.
  const host = readFileSync(path.join(repo, 'crates/pirc-protocol/src/host.rs'), 'utf8');
  expect(host).toContain('"aarch64" => "arm64"');
  expect(TARGETS.map((target) => target.platform)).toEqual([
    'macos-arm64',
    'linux-x86_64',
    'linux-arm64',
  ]);
});

it('picks the target of the host and refuses the others', () => {
  expect(releaseTarget('darwin', 'arm64').name).toBe('darwin-arm64');
  expect(releaseTarget('linux', 'x64').name).toBe('linux-x86_64');
  expect(releaseTarget('linux', 'arm64').name).toBe('linux-arm64');
  for (const [platform, arch] of [
    ['darwin', 'x64'],
    ['linux', 'ia32'],
    ['win32', 'x64'],
  ] as const)
    expect(() => releaseTarget(platform, arch)).toThrow('Package on');
});

const objdump = (...versions: string[]) =>
  [
    'pirc-gateway:     file format elf64-x86-64',
    'DYNAMIC SYMBOL TABLE:',
    '0000000000000000      DF *UND*\t0000000000000000 (GLIBC_2.2.5) memcpy',
    '0000000000000000  w   DF *UND*\t0000000000000000  GLIBC_2.17 __cxa_finalize',
    '0000000000000000      DF *UND*\t0000000000000000 (GCC_3.0)    _Unwind_Resume',
    '0000000000000000      DO *UND*\t0000000000000000 (GLIBC_PRIVATE) _rtld_global',
    ...versions.map(
      (version, index) =>
        `0000000000000000      DF *UND*\t0000000000000000 (GLIBC_${version}) symbol_${index}`,
    ),
  ].join('\n');

it('reads the highest GLIBC symbol version, by number and not by text', () => {
  expect(maxGlibc(objdump())).toBe('2.17');
  expect(maxGlibc(objdump('2.34', '2.9'))).toBe('2.34');
  // 2.36 is above 2.9 and 2.4, which a text comparison would get wrong.
  expect(maxGlibc(objdump('2.9', '2.36', '2.4'))).toBe('2.36');
  expect(maxGlibc(objdump('2.37'))).toBe('2.37');
  expect(maxGlibc(objdump('3.0'))).toBe('3.0');
  expect(maxGlibc('0 DF *UND* 0 (GLIBC_PRIVATE) x\n0 DF *UND* 0 (GCC_3.0) y')).toBeUndefined();
});

it('fails above the glibc of Debian 12 and passes at it', () => {
  expect(GLIBC_CEILING).toBe('2.36');
  expect(requireGlibc(objdump('2.36'), 'pirc-node')).toBe('2.36');
  expect(requireGlibc(objdump('2.34'), 'pirc-node')).toBe('2.34');
  expect(() => requireGlibc(objdump('2.37'), 'pirc-node')).toThrow('pirc-node needs glibc 2.37');
  expect(() => requireGlibc(objdump('2.38', '2.17'), 'pirc-gateway')).toThrow('ceiling is 2.36');
  expect(() => requireGlibc(objdump('3.0'), 'pirc-gateway')).toThrow('needs glibc 3.0');
  // A binary with no GLIBC symbol version (musl, static, wrong file) is not accepted silently.
  expect(() => requireGlibc('DYNAMIC SYMBOL TABLE:\n', 'pirc-node')).toThrow('no GLIBC');
});

it('RELEASE.txt: the macOS text is unchanged and the Linux text states what a host needs', () => {
  const input = { version: '0.11.0', commit: 'abc', chromiumMinimum: '131.0.6778.0' };
  const [mac, x86, arm] = TARGETS.map((target) => releaseText({ ...input, target }));
  expect(mac).toBe(
    "pirc 0.11.0\nCommit: abc\nmacOS ARM64; not Developer ID signed/notarized.\nAdd this archive's bin directory to PATH. Chat role: pirc-node chat.\nSee docs/development/releasing.md and docs/deploy/ before use.\nChromium/Chrome and optional ffmpeg are external dependencies.\nWeb assets: share/pirc/web, the Flutter Web build (serve through your authenticated reverse proxy; see docs/deploy/reverse-proxy.md).\n",
  );
  for (const text of [x86!, arm!]) {
    expect(text).toContain('glibc 2.36 or newer');
    expect(text).toContain('Install bubblewrap');
    expect(text).toContain('Chromium/Chrome 131.0.6778.0 or newer');
    expect(text).toContain('optional ffmpeg');
    expect(text).toContain('Web assets: share/pirc/web');
    expect(text).not.toContain('macOS');
  }
  expect(x86).toContain('Linux x86_64');
  expect(arm).toContain('Linux ARM64 (aarch64)');
});
