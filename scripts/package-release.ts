import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { checkVersions } from './version.js';
import { copyNotices, copyProjectLicense } from './release-notices.js';

const repo = path.resolve(import.meta.dir, '..');
let root = repo;
function run(args: string[], cwd = root, env?: Record<string, string | undefined>): string {
  const result = Bun.spawnSync(args, { cwd, env, stdout: 'pipe', stderr: 'pipe' });
  if (result.exitCode) throw new Error(`${args[0]} failed: ${result.stderr.toString()}`);
  return result.stdout.toString().trim();
}
/** The JSON object of a `--machine` output, without any banner printed around it. */
function machineJson(output: string): Record<string, unknown> {
  const start = output.indexOf('{');
  const end = output.lastIndexOf('}');
  if (start < 0 || end < start) throw new Error(`No JSON object in: ${output.slice(0, 200)}`);
  return JSON.parse(output.slice(start, end + 1));
}
if (process.platform !== 'darwin' || process.arch !== 'arm64')
  throw new Error('Package on macOS ARM64 only');
if (run(['git', 'status', '--porcelain'])) throw new Error('Commit changes before packaging');
const version = checkVersions(root);
const out = path.join(repo, 'dist', 'releases', `v${version}`);
if (existsSync(out)) throw new Error(`Refusing to overwrite ${out}`);
const bun = process.execPath;
const cargo = process.env.PIRC_RELEASE_CARGO;
if (!cargo || !path.isAbsolute(cargo))
  throw new Error('Set PIRC_RELEASE_CARGO to a native cargo executable (absolute path)');
// The Web bundle is the Flutter Web build of apps/app (plans/client.md, Web build).
// Use the pinned Flutter SDK (docs/development/releasing.md); BUILD.json records it.
const flutter = process.env.PIRC_RELEASE_FLUTTER;
if (!flutter || !path.isAbsolute(flutter))
  throw new Error('Set PIRC_RELEASE_FLUTTER to the Flutter executable (absolute path)');
const flutterEnv = {
  ...process.env,
  PATH: `${path.dirname(flutter)}${path.delimiter}${process.env.PATH ?? ''}`,
};
// Recorded in BUILD.json; the SDK's install path is left out.
// A fresh SDK checkout downloads its Dart SDK on the first command and prints the
// progress on stdout, so run it once before asking for the machine-readable version.
run([flutter, '--version'], repo, flutterEnv);
const flutterInfo = machineJson(run([flutter, '--version', '--machine'], repo, flutterEnv));
const flutterVersion = Object.fromEntries(
  ['frameworkVersion', 'channel', 'frameworkRevision', 'engineRevision', 'dartSdkVersion'].map(
    (key) => [key, flutterInfo[key]],
  ),
);
const commit = run(['git', 'rev-parse', 'HEAD']);
const epoch = Number(run(['git', 'show', '-s', '--format=%ct', 'HEAD']));
mkdirSync(out, { recursive: true });
// Build from git-tracked committed files only: ignored local secrets can never enter assets/docs.
const source = path.join(out, 'source');
mkdirSync(source);
run(['git', 'archive', '--format=tar', '--output=' + path.join(out, 'source.tar'), commit]);
run(['tar', '-xf', path.join(out, 'source.tar'), '-C', source]);
root = source;
// Resolve the Dart workspace exactly as pubspec.lock records it, then build the bundle
// with the same script CI uses (self-hosted CanvasKit and fonts, no service worker).
run([flutter, 'pub', 'get', '--enforce-lockfile'], root, flutterEnv);
run(['bash', path.join(root, 'apps/app/tool/build_web.sh'), '--no-pub'], root, flutterEnv);
const roles = ['gateway', 'node'];
// Pin the artifact directory even if the operator has CARGO_TARGET_DIR set.
run([
  cargo,
  'build',
  '--locked',
  '--release',
  '--target-dir',
  path.join(root, 'target'),
  '-p',
  'pirc-gateway',
  '-p',
  'pirc-node',
]);
for (const role of roles) {
  const binary = path.join(root, 'target/release', `pirc-${role}`);
  if (run([binary, '--version']) !== version)
    throw new Error(`Rebuild pirc-${role} for ${version}`);
  if (!run(['file', binary]).includes('arm64')) throw new Error('Expected ARM64 executable');
  if (run(['otool', '-L', binary]).includes('/nix/store'))
    throw new Error(
      'Nonportable Nix-linked binary: rebuild with a native Rust toolchain and Apple SDK',
    );
}
const webBuild = path.join(root, 'apps/app/build/web');
if (!existsSync(path.join(webBuild, 'index.html'))) throw new Error('Build the web client first');
const name = `pirc-v${version}-darwin-arm64`;
const stage = path.join(out, name);
mkdirSync(path.join(stage, 'bin'), { recursive: true });
for (const role of roles) {
  cpSync(
    path.join(root, 'target/release', `pirc-${role}`),
    path.join(stage, 'bin', `pirc-${role}`),
  );
}
cpSync(webBuild, path.join(stage, 'share/pirc/web'), { recursive: true });
cpSync(path.join(root, 'docs'), path.join(stage, 'docs'), { recursive: true });
for (const file of ['README.md', 'CHANGELOG.md'])
  cpSync(path.join(root, file), path.join(stage, file));
copyProjectLicense(root, stage);
// Preserve the Web bundle's notices (Flutter collects the licenses of the engine and
// every Dart package it compiled in) and the native crates' vendored licenses. The
// mirrored fonts' license sits in the bundle itself (share/pirc/web/fonts/LICENSE.txt).
const notices = path.join(stage, 'third-party-notices');
mkdirSync(path.join(notices, 'flutter-web'), { recursive: true });
cpSync(path.join(webBuild, 'assets/NOTICES'), path.join(notices, 'flutter-web/NOTICES'));
cpSync(
  path.join(webBuild, 'fonts/LICENSE.txt'),
  path.join(notices, 'flutter-web/FONTS-LICENSE.txt'),
);
writeFileSync(
  path.join(stage, 'RELEASE.txt'),
  `pirc ${version}\nCommit: ${commit}\nmacOS ARM64; not Developer ID signed/notarized.\nAdd this archive's bin directory to PATH. Chat role: pirc-node chat.\nSee docs/development/releasing.md and docs/deploy/ before use.\nChromium/Chrome and optional ffmpeg are external dependencies.\nWeb assets: share/pirc/web, the Flutter Web build (serve through your authenticated reverse proxy; see docs/deploy/reverse-proxy.md).\n`,
);
// Cargo vendor provides the exact locked dependency sources and licenses.
const vendor = path.join(out, 'cargo-vendor');
run([cargo, 'vendor', '--locked', vendor]);
copyNotices(vendor, path.join(notices, 'rust'));
cpSync(path.join(root, 'crates/pirc-node/NOTICE'), path.join(notices, 'pirc-node-NOTICE'));
for (const file of ['PLAYWRIGHT-LICENSE', 'PLAYWRIGHT-NOTICE'])
  cpSync(path.join(root, 'crates/pirc-node/src/browser/assets', file), path.join(notices, file));
writeFileSync(
  path.join(stage, 'BUILD.json'),
  JSON.stringify(
    {
      version,
      commit,
      epoch,
      cargo: run([cargo, '--version']),
      rustc: run(['rustc', '-vV']),
      bun: run([bun, '--version']),
      flutter: flutterVersion,
      binaryBytes: Object.fromEntries(
        roles.map((role) => [
          `pirc-${role}`,
          readFileSync(path.join(stage, 'bin', `pirc-${role}`)).length,
        ]),
      ),
      platform: process.platform,
      arch: process.arch,
    },
    null,
    2,
  ) + '\n',
);
const webName = `pirc-web-v${version}`;
cpSync(path.join(stage, 'share/pirc/web'), path.join(out, webName, 'web'), { recursive: true });
cpSync(notices, path.join(out, webName, 'third-party-notices'), { recursive: true });
copyProjectLicense(root, path.join(out, webName));
const archives = [name, webName].map((dir) => {
  const file = dir + '.tar.gz';
  // Python tarfile avoids AppleDouble/xattrs and normalizes archive metadata/order.
  run(
    [
      'python3',
      '-c',
      `import gzip, tarfile, os, sys
source, output, epoch = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(output, 'wb') as raw, gzip.GzipFile(filename='', fileobj=raw, mode='wb', mtime=epoch) as gz, tarfile.open(fileobj=gz, mode='w', format=tarfile.PAX_FORMAT) as archive:
    for base, dirs, files in os.walk(source):
        dirs.sort(); files.sort()
        for item in [base] + [os.path.join(base, f) for f in files]:
            if os.path.islink(item): raise RuntimeError('Unexpected symlink: ' + item)
            info = archive.gettarinfo(item, item)
            info.uid = info.gid = 0; info.uname = info.gname = ''; info.mtime = epoch; info.pax_headers = {}
            if info.isfile():
                with open(item, 'rb') as data: archive.addfile(info, data)
            elif info.isdir(): archive.addfile(info)
            else: raise RuntimeError('Unexpected special file: ' + item)
`,
      dir,
      file,
      String(epoch),
    ],
    out,
  );
  return file;
});
writeFileSync(
  path.join(out, 'SHA256SUMS'),
  archives
    .map(
      (file) =>
        `${createHash('sha256')
          .update(readFileSync(path.join(out, file)))
          .digest('hex')}  ${file}\n`,
    )
    .join(''),
);
console.log(out);
