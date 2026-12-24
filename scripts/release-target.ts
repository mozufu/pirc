/**
 * The platforms the native release archives are built for, and the checks that
 * belong to them (plans/updates.md, step 7; docs/development/releasing.md).
 *
 * Pure helpers so they can be tested without a build: `package-release.ts`
 * (which builds on the host it runs on), `release-files.ts` (asset platforms) and
 * `release-ci.ts` (the asset list) all read the one table below. The command line
 * checks the glibc a Linux binary needs:
 *
 *   bun scripts/release-target.ts glibc <binary>...
 */
import path from 'node:path';

export type Target = {
  os: 'darwin' | 'linux';
  /** The archive name's suffix: `pirc-v<version>-<name>.tar.gz`. */
  name: string;
  /** The platform in `pirc-release.json` (`pirc_protocol::host::platform()`). */
  platform: string;
  /** What `file` prints for an executable of this CPU. */
  fileMarker: string;
  /** Bun's `process.platform` and `process.arch` on the host that builds it. */
  host: { platform: string; arch: string };
};

export const TARGETS: readonly Target[] = [
  {
    os: 'darwin',
    name: 'darwin-arm64',
    platform: 'macos-arm64',
    fileMarker: 'arm64',
    host: { platform: 'darwin', arch: 'arm64' },
  },
  {
    os: 'linux',
    name: 'linux-x86_64',
    platform: 'linux-x86_64',
    fileMarker: 'x86-64',
    host: { platform: 'linux', arch: 'x64' },
  },
  {
    os: 'linux',
    name: 'linux-arm64',
    platform: 'linux-arm64',
    fileMarker: 'ARM aarch64',
    host: { platform: 'linux', arch: 'arm64' },
  },
];

/** The target of the host that packages, from `process.platform` and `process.arch`. */
export function releaseTarget(platform: string, arch: string): Target {
  const found = TARGETS.find(
    (target) => target.host.platform === platform && target.host.arch === arch,
  );
  if (!found) throw new Error('Package on macOS ARM64, Linux x86_64 or Linux ARM64 only');
  return found;
}

export function nativeArchiveName(version: string, target: Target): string {
  return `pirc-v${version}-${target.name}.tar.gz`;
}

/**
 * The platform of the macOS app in `pirc-release.json` (M11 step 13). Not
 * `macos-arm64`, which is the CLI archive's: the native updater takes the asset
 * of its platform, and the app is not something it can install.
 */
export const MACOS_APP_PLATFORM = 'macos-app';

/** The macOS app's release asset. Apple silicon only, like the app. */
export function macosAppName(version: string): string {
  return `pirc-app-v${version}-macos-arm64.zip`;
}

/**
 * The highest glibc the Linux archives may need: Debian 12 (bookworm) ships 2.36,
 * and the archives are built there, so they run on Debian 12 and newer and on
 * Ubuntu 24.04 and newer (Ubuntu 22.04 has glibc 2.35, which is too old).
 */
export const GLIBC_CEILING = '2.36';

function compareVersions(left: string, right: string): number {
  const a = left.split('.').map(Number);
  const b = right.split('.').map(Number);
  for (let index = 0; index < Math.max(a.length, b.length); index++) {
    const difference = (a[index] ?? 0) - (b[index] ?? 0);
    if (difference) return difference;
  }
  return 0;
}

/**
 * The highest `GLIBC_<version>` that `objdump -T` lists for a binary (the symbol
 * versions it needs), compared as numbers (2.9 is below 2.36); `GLIBC_PRIVATE`
 * and the versions of other libraries do not count. `undefined` when it needs none.
 */
export function maxGlibc(objdump: string): string | undefined {
  let highest: string | undefined;
  for (const found of objdump.matchAll(/\bGLIBC_(\d+(?:\.\d+)*)\b/g)) {
    const version = found[1]!;
    if (highest === undefined || compareVersions(version, highest) > 0) highest = version;
  }
  return highest;
}

/** Throws when the binary needs a newer glibc than the ceiling; returns what it needs. */
export function requireGlibc(objdump: string, what: string, ceiling = GLIBC_CEILING): string {
  const needed = maxGlibc(objdump);
  if (needed === undefined)
    throw new Error(`${what}: no GLIBC symbol version found; is it a glibc binary?`);
  if (compareVersions(needed, ceiling) > 0)
    throw new Error(`${what} needs glibc ${needed}; the ceiling is ${ceiling} (Debian 12)`);
  return needed;
}

/** The text of `RELEASE.txt` in a native archive. */
export function releaseText(input: {
  version: string;
  commit: string;
  target: Target;
  /** The node's minimum Chromium version (P53), shown in the Linux text. */
  chromiumMinimum: string;
}): string {
  const { version, commit, target, chromiumMinimum } = input;
  const web =
    'Web assets: share/pirc/web, the Flutter Web build (serve through your authenticated reverse proxy; see docs/deploy/reverse-proxy.md).\n';
  if (target.os === 'darwin')
    return `pirc ${version}\nCommit: ${commit}\nmacOS ARM64; not Developer ID signed/notarized.\nAdd this archive's bin directory to PATH. Chat role: pirc-node chat.\nSee docs/development/releasing.md and docs/deploy/ before use.\nChromium/Chrome and optional ffmpeg are external dependencies.\n${web}`;
  const cpu = target.name === 'linux-arm64' ? 'ARM64 (aarch64)' : 'x86_64';
  return `pirc ${version}\nCommit: ${commit}\nLinux ${cpu}; built on Debian 12, so it needs glibc ${GLIBC_CEILING} or newer (Debian 12, Ubuntu 24.04 or newer).\nAdd this archive's bin directory to PATH. Chat role: pirc-node chat.\nSee docs/development/releasing.md and docs/deploy/ before use.\nInstall bubblewrap (the chat node's agent sandbox needs it), Chromium/Chrome ${chromiumMinimum} or newer, and optional ffmpeg; they are external dependencies.\n${web}`;
}

if (import.meta.main) {
  const [command, ...files] = process.argv.slice(2);
  if (command !== 'glibc' || files.length === 0)
    throw new Error('Usage: bun scripts/release-target.ts glibc <binary>...');
  let failed = false;
  for (const file of files) {
    const result = Bun.spawnSync(['objdump', '-T', file], { stdout: 'pipe', stderr: 'pipe' });
    if (result.exitCode) throw new Error(`objdump failed on ${file}: ${result.stderr.toString()}`);
    try {
      console.log(`${path.basename(file)}: glibc ${requireGlibc(result.stdout.toString(), file)}`);
    } catch (error) {
      failed = true;
      console.error((error as Error).message);
    }
  }
  if (failed) process.exit(1);
}
