/**
 * Builds the macOS app from this checkout, packs it as the release asset
 * `pirc-app-v<version>-macos-arm64.zip` and smoke-tests what unpacks from that
 * zip (M11 step 13). The one implementation: the `macos` job of client.yml runs
 * it on every change to the app, and the `native` job of release.yml on the
 * tagged commit.
 *
 *   bun scripts/package-macos-app.ts <out dir> [--start [--screenshot <png>]]
 *
 * It needs an Apple silicon Mac with Xcode 26 (`DEVELOPER_DIR`), the pinned
 * Flutter on `PATH` and the resolved workspace (`flutter pub get
 * --enforce-lockfile`). `--start` also opens the unpacked app, which reads the
 * login keychain, so it runs on a CI runner only.
 */
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { gunzipSync } from 'node:zlib';
import { sha256Hex } from './release-files.js';
import { macosAppName, releaseTarget } from './release-target.js';
import { appBuildNumber, checkVersions, macosVersionSettings } from './version.js';

export const BUNDLE_ID = 'org.mozufu.pirc';
/** How long the started app has to stay running. */
const START_SECONDS = 20;

/** The unpacked app's `Info.plist` must be that of this release. */
export function checkAppInfo(info: Record<string, unknown>, version: string, build: number): void {
  const wanted: Record<string, string> = {
    CFBundleIdentifier: BUNDLE_ID,
    // The release version as it is, a stage included.
    PircVersion: version,
    // Digits and dots only, as Apple has it.
    CFBundleShortVersionString: macosVersionSettings(version).short,
    CFBundleVersion: String(build),
  };
  for (const [key, value] of Object.entries(wanted))
    if (info[key] !== value)
      throw new Error(`Info.plist ${key} is ${JSON.stringify(info[key])}, not ${value}`);
}

/** The packages `NOTICES` holds a licence for: the names above each licence text. */
export function noticePackages(notices: string): Set<string> {
  return new Set(
    notices.split(`\n${'-'.repeat(80)}\n`).flatMap((entry) => entry.split('\n\n')[0]!.split('\n')),
  );
}

/**
 * The licences Flutter collected into the app must cover pirc itself, the engine
 * and every macOS plugin. The fonts' and the renderer's notices it does not
 * collect are files of the bundle that the licence page reads.
 */
export function checkNotices(notices: string, plugins: string[]): void {
  const listed = noticePackages(notices);
  // `pirc_workspace` is the repository's own LICENSE; `skia` comes with the engine.
  const missing = ['pirc_workspace', 'skia', ...plugins].filter((name) => !listed.has(name));
  if (missing.length) throw new Error(`no licence in the app for ${missing.join(', ')}`);
}

/** The notices the app registers itself (`registerNativeRendererLicenses`, `registerIconLicenses`). */
export const NOTICE_ASSETS = [
  'packages/pirc_render/assets/d3-sankey-license.txt',
  'packages/pirc_render/assets/katex-fonts-license.txt',
  'packages/pirc_ui/assets/lucide-license.txt',
];

/** AppleDouble entries would break the signature for an extractor that keeps them as files. */
export function checkZipEntries(entries: string[]): void {
  if (!entries.length || entries.some((entry) => !entry.startsWith('pirc.app/')))
    throw new Error('the zip must hold pirc.app and nothing beside it');
  const stray = entries.filter((entry) => /(^|\/)\._/.test(entry));
  if (stray.length)
    throw new Error(`the zip holds metadata files: ${stray.slice(0, 3).join(', ')}`);
}

function run(args: string[], cwd: string): string {
  const result = Bun.spawnSync(args, { cwd, stdout: 'pipe', stderr: 'pipe' });
  if (result.exitCode)
    throw new Error(`${args[0]} failed: ${result.stdout.toString()}${result.stderr.toString()}`);
  return result.stdout.toString().trim();
}

/** As `run`, with the output in the log as it comes. */
function show(args: string[], cwd: string): void {
  const result = Bun.spawnSync(args, { cwd, stdout: 'inherit', stderr: 'inherit' });
  if (result.exitCode) throw new Error(`${args[0]} failed with status ${result.exitCode}`);
}

/**
 * The process in `ps -axo pid=,comm=` whose program ends with `suffix`, if any.
 * The end of the path, because `ps` may name a temporary directory by
 * `/private/var` or `/var`.
 */
export function processOf(listing: string, suffix: string): number | undefined {
  for (const line of listing.split('\n')) {
    const found = /^\s*(\d+) (.*)$/.exec(line);
    if (found && found[2]!.endsWith(suffix)) return Number(found[1]);
  }
  return undefined;
}

/** Opens the app the way a user does and requires it to be there a while later. */
function start(app: string, screenshot: string | undefined): void {
  // The unpacked copy's own directory, so no other pirc on the Mac counts.
  const executable = `/${path.basename(path.dirname(app))}/pirc.app/Contents/MacOS/pirc`;
  run(['open', '-n', app], '/');
  Bun.sleepSync(START_SECONDS * 1000);
  if (screenshot) run(['screencapture', '-x', screenshot], '/');
  const pid = processOf(run(['ps', '-axo', 'pid=,comm='], '/'), executable);
  if (pid === undefined)
    throw new Error(`the app is not running ${START_SECONDS} s after its start`);
  process.kill(pid);
}

/** Checks what unpacks from the zip. */
function smokeTest(root: string, app: string, version: string): void {
  run(['bash', path.join(root, 'apps/app/tool/check_macos_app.sh'), app], root);
  checkAppInfo(
    JSON.parse(
      run(['plutil', '-convert', 'json', '-o', '-', path.join(app, 'Contents/Info.plist')], root),
    ),
    version,
    appBuildNumber(root),
  );
  const assets = path.join(
    app,
    'Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets',
  );
  const plugins = JSON.parse(
    readFileSync(path.join(root, 'apps/app/.flutter-plugins-dependencies'), 'utf8'),
  ).plugins.macos as { name: string }[];
  checkNotices(
    gunzipSync(readFileSync(path.join(assets, 'NOTICES.Z'))).toString(),
    plugins.map((plugin) => plugin.name),
  );
  for (const asset of NOTICE_ASSETS)
    if (!existsSync(path.join(assets, asset))) throw new Error(`the app lacks ${asset}`);
  const ported = 'assets/PORTED-NOTICES.txt';
  if (
    !readFileSync(path.join(assets, ported)).equals(
      readFileSync(path.join(root, 'apps/app', ported)),
    )
  )
    throw new Error(`the app has different ${ported}`);
}

if (import.meta.main) {
  const [out, ...flags] = process.argv.slice(2);
  const wantsStart = flags[0] === '--start';
  const screenshot = flags[1] === '--screenshot' ? flags[2] : undefined;
  if (!out || flags.length !== (wantsStart ? (screenshot ? 3 : 1) : 0))
    throw new Error(
      'Usage: bun scripts/package-macos-app.ts <out dir> [--start [--screenshot <png>]]',
    );
  if (wantsStart && process.env.GITHUB_ACTIONS !== 'true')
    throw new Error('--start opens the app, which reads the login keychain: CI runners only');
  if (releaseTarget(process.platform, process.arch).os !== 'darwin')
    throw new Error('The macOS app is built on an Apple silicon Mac');

  const root = path.resolve(import.meta.dir, '..');
  const version = checkVersions(root);
  mkdirSync(out, { recursive: true });
  const zip = path.join(path.resolve(out), macosAppName(version));
  if (existsSync(zip)) throw new Error(`Refusing to overwrite ${zip}`);

  const appDir = path.join(root, 'apps/app');
  // A clean build: an incremental one can embed a re-signed framework without
  // signing the app again, and another entry point may have been built here
  // (tool/macos_keychain_proof.sh).
  rmSync(path.join(appDir, 'build/macos'), { recursive: true, force: true });
  show(['flutter', 'build', 'macos', '--release', '--no-pub'], appDir);
  const built = path.join(appDir, 'build/macos/Build/Products/Release/pirc.app');
  // ditto keeps the bundle's symlinks and signature. Extended attributes and
  // resource forks are left out: they are no part of the signature, and would be
  // stored as `._` files.
  run(['ditto', '-c', '-k', '--norsrc', '--noextattr', '--keepParent', built, zip], root);
  checkZipEntries(run(['unzip', '-Z1', zip], root).split('\n'));

  const unpacked = mkdtempSync(path.join(tmpdir(), 'pirc-macos-app-'));
  try {
    run(['ditto', '-x', '-k', zip, unpacked], root);
    const app = path.join(unpacked, 'pirc.app');
    smokeTest(root, app, version);
    if (wantsStart) start(app, screenshot);
  } finally {
    rmSync(unpacked, { recursive: true, force: true });
  }
  console.log(`${zip}\n${statSync(zip).size} bytes, SHA-256 ${sha256Hex(readFileSync(zip))}`);
}
