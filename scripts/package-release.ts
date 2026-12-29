import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { checkVersions } from './version.js';
import { checkNativeDocs, chromiumMinimum, copyNativeDocs } from './release-files.js';
import { copyNotices, copyProjectLicense } from './release-notices.js';
import { nativeArchiveName, releaseText, releaseTarget, requireGlibc } from './release-target.js';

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
function sha256File(file: string): string {
  return createHash('sha256').update(readFileSync(file)).digest('hex');
}
// The archive is built for the host it runs on: macOS ARM64, or Linux x86_64 or ARM64. The
// Linux archives are built by .github/workflows/linux-archives.yml, with cargo and rustc
// from a Debian 12 container (scripts/release-container-tool.sh).
//   archive (default)  the native archive. With PIRC_RELEASE_WEB_ARCHIVE set, the Web bundle
//                      comes from that pirc-web archive (the Linux jobs reuse the one the
//                      macOS job built); without it the bundle is built here and the
//                      pirc-web archive is written too.
//   web                only the Web bundle and the pirc-web archive, on any host (the Linux
//                      workflow uses it where no macOS job built the bundle).
const target = releaseTarget(process.platform, process.arch);
const mode = process.argv[2] ?? 'archive';
if (mode !== 'archive' && mode !== 'web')
  throw new Error('Usage: bun scripts/package-release.ts [archive|web]');
const native = mode === 'archive';
if (run(['git', 'status', '--porcelain'])) throw new Error('Commit changes before packaging');
const version = checkVersions(root);
const out = path.join(repo, 'dist', 'releases', `v${version}`);
if (existsSync(out)) throw new Error(`Refusing to overwrite ${out}`);
const bun = process.execPath;
const cargo = process.env.PIRC_RELEASE_CARGO;
if (!cargo || !path.isAbsolute(cargo))
  throw new Error('Set PIRC_RELEASE_CARGO to a native cargo executable (absolute path)');
const rustc = process.env.PIRC_RELEASE_RUSTC ?? 'rustc';
if (rustc !== 'rustc' && !path.isAbsolute(rustc))
  throw new Error('PIRC_RELEASE_RUSTC must be an absolute path');
const webName = `pirc-web-v${version}`;
// A bundle another job built, as its pirc-web archive; then this run neither needs Flutter
// nor writes a second pirc-web archive, so every archive carries that job's bytes.
const webArchive = process.env.PIRC_RELEASE_WEB_ARCHIVE;
if (webArchive) {
  if (mode === 'web')
    throw new Error('The web mode builds the bundle; unset PIRC_RELEASE_WEB_ARCHIVE');
  if (!path.isAbsolute(webArchive) || path.basename(webArchive) !== `${webName}.tar.gz`)
    throw new Error(`PIRC_RELEASE_WEB_ARCHIVE must be the absolute path of ${webName}.tar.gz`);
  if (!existsSync(webArchive)) throw new Error(`No ${webArchive}`);
}
// Otherwise the Web bundle is the Flutter Web build of apps/app (plans/client.md, Web build).
// Use the pinned Flutter SDK (docs/development/releasing.md); BUILD.json records it.
let flutterEnv: Record<string, string | undefined> = {};
let flutter = '';
let flutterVersion: Record<string, unknown> | undefined;
if (!webArchive) {
  flutter = process.env.PIRC_RELEASE_FLUTTER ?? '';
  if (!flutter || !path.isAbsolute(flutter))
    throw new Error('Set PIRC_RELEASE_FLUTTER to the Flutter executable (absolute path)');
  flutterEnv = {
    ...process.env,
    PATH: `${path.dirname(flutter)}${path.delimiter}${process.env.PATH ?? ''}`,
  };
  // Recorded in BUILD.json; the SDK's install path is left out.
  // A fresh SDK checkout downloads its Dart SDK on the first command and prints the
  // progress on stdout, so run it once before asking for the machine-readable version.
  run([flutter, '--version'], repo, flutterEnv);
  const flutterInfo = machineJson(run([flutter, '--version', '--machine'], repo, flutterEnv));
  flutterVersion = Object.fromEntries(
    ['frameworkVersion', 'channel', 'frameworkRevision', 'engineRevision', 'dartSdkVersion'].map(
      (key) => [key, flutterInfo[key]],
    ),
  );
}
const commit = run(['git', 'rev-parse', 'HEAD']);
const epoch = Number(run(['git', 'show', '-s', '--format=%ct', 'HEAD']));
mkdirSync(out, { recursive: true });
// Build from git-tracked committed files only: ignored local secrets can never enter assets/docs.
const source = path.join(out, 'source');
mkdirSync(source);
run(['git', 'archive', '--format=tar', '--output=' + path.join(out, 'source.tar'), commit]);
run(['tar', '-xf', path.join(out, 'source.tar'), '-C', source]);
root = source;
let webBuild = path.join(root, 'apps/app/build/web');
if (webArchive) {
  // The archive holds `pirc-web-v<version>/web` (the bundle) beside the notices and license.
  const input = path.join(out, 'web-input');
  mkdirSync(input);
  run(['tar', '-xzf', webArchive, '-C', input]);
  webBuild = path.join(input, webName, 'web');
} else {
  // Resolve the Dart workspace exactly as pubspec.lock records it, then build the bundle
  // with the same script CI uses (self-hosted CanvasKit and fonts, the app's own service worker).
  run([flutter, 'pub', 'get', '--enforce-lockfile'], root, flutterEnv);
  run(['bash', path.join(root, 'apps/app/tool/build_web.sh'), '--no-pub'], root, flutterEnv);
}
if (!existsSync(path.join(webBuild, 'index.html'))) throw new Error('Build the web client first');
// The updater ships in every native archive (plans/updates.md, step 6a).
const roles = ['gateway', 'node', 'updater'];
const glibc: Record<string, string> = {};
if (native) {
  // Pin the artifact directory even if the operator has CARGO_TARGET_DIR set. Archive
  // builds are the `archive` install kind (host.rs, `PIRC_INSTALL_KIND` at compile time).
  run(
    [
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
      '-p',
      'pirc-updater',
    ],
    root,
    { ...process.env, PIRC_INSTALL_KIND: 'archive' },
  );
  for (const role of roles) {
    const binary = path.join(root, 'target/release', `pirc-${role}`);
    // Runs on this host: for the Linux archives that is the runner, outside the container
    // the binary was built in.
    if (run([binary, '--version']) !== version)
      throw new Error(`Rebuild pirc-${role} for ${version}`);
    const described = run(['file', binary]);
    if (!described.includes(target.fileMarker))
      throw new Error(`Expected a ${target.name} executable`);
    if (target.os === 'darwin') {
      if (run(['otool', '-L', binary]).includes('/nix/store'))
        throw new Error(
          'Nonportable Nix-linked binary: rebuild with a native Rust toolchain and Apple SDK',
        );
    } else {
      if (described.includes('/nix/store') || run(['objdump', '-p', binary]).includes('/nix/store'))
        throw new Error('Nonportable Nix-linked binary: build in the Debian 12 container');
      glibc[`pirc-${role}`] = requireGlibc(run(['objdump', '-T', binary]), `pirc-${role}`);
    }
  }
}
const name = `pirc-v${version}-${target.name}`;
const stage = path.join(out, name);
// Where the notices are collected: in the native archive, else beside the pirc-web archive.
const notices = path.join(native ? stage : out, 'third-party-notices');
if (native) {
  mkdirSync(path.join(stage, 'bin'), { recursive: true });
  for (const role of roles) {
    cpSync(
      path.join(root, 'target/release', `pirc-${role}`),
      path.join(stage, 'bin', `pirc-${role}`),
    );
  }
  cpSync(webBuild, path.join(stage, 'share/pirc/web'), { recursive: true });
  copyNativeDocs(root, stage);
  for (const file of ['README.md', 'CHANGELOG.md'])
    cpSync(path.join(root, file), path.join(stage, file));
  copyProjectLicense(root, stage);
}
// Preserve the Web bundle's notices (Flutter collects the licenses of the engine and
// every Dart package it compiled in) and the native crates' vendored licenses. The
// mirrored fonts' license sits in the bundle itself (share/pirc/web/fonts/LICENSE.txt).
mkdirSync(path.join(notices, 'flutter-web'), { recursive: true });
cpSync(path.join(webBuild, 'assets/NOTICES'), path.join(notices, 'flutter-web/NOTICES'));
cpSync(
  path.join(webBuild, 'fonts/LICENSE.txt'),
  path.join(notices, 'flutter-web/FONTS-LICENSE.txt'),
);
if (native)
  writeFileSync(
    path.join(stage, 'RELEASE.txt'),
    releaseText({ version, commit, target, chromiumMinimum: chromiumMinimum(root) }),
  );
// Cargo vendor provides the exact locked dependency sources and licenses.
const vendor = path.join(out, 'cargo-vendor');
run([cargo, 'vendor', '--locked', vendor]);
copyNotices(vendor, path.join(notices, 'rust'), path.join(root, 'Cargo.lock'));
const ported = path.join(root, 'apps/app/assets/PORTED-NOTICES.txt');
if (
  !readFileSync(ported).length ||
  !readFileSync(path.join(webBuild, 'assets/assets/PORTED-NOTICES.txt')).equals(
    readFileSync(ported),
  )
)
  throw new Error('Missing or different ported code notices in Web assets');
cpSync(ported, path.join(notices, 'PORTED-NOTICES.txt'));
cpSync(path.join(root, 'crates/pirc-node/NOTICE'), path.join(notices, 'pirc-node-NOTICE'));
for (const file of ['PLAYWRIGHT-LICENSE', 'PLAYWRIGHT-NOTICE'])
  cpSync(path.join(root, 'crates/pirc-node/src/browser/assets', file), path.join(notices, file));
if (native)
  writeFileSync(
    path.join(stage, 'BUILD.json'),
    JSON.stringify(
      {
        version,
        commit,
        epoch,
        cargo: run([cargo, '--version']),
        rustc: run([rustc, '-vV']),
        bun: run([bun, '--version']),
        flutter: flutterVersion,
        // The Web bundle came from this pirc-web archive (Linux).
        webArchive: webArchive
          ? { name: path.basename(webArchive), sha256: sha256File(webArchive) }
          : undefined,
        binaryBytes: Object.fromEntries(
          roles.map((role) => [
            `pirc-${role}`,
            readFileSync(path.join(stage, 'bin', `pirc-${role}`)).length,
          ]),
        ),
        // The highest glibc symbol version each binary needs (Linux).
        glibc: target.os === 'linux' ? glibc : undefined,
        platform: process.platform,
        arch: process.arch,
      },
      null,
      2,
    ) + '\n',
  );
if (!webArchive) {
  cpSync(webBuild, path.join(out, webName, 'web'), { recursive: true });
  cpSync(notices, path.join(out, webName, 'third-party-notices'), { recursive: true });
  copyProjectLicense(root, path.join(out, webName));
}
const archives = [...(native ? [name] : []), ...(webArchive ? [] : [webName])].map((dir) => {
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
  if (dir === name) checkNativeDocs(name, run(['tar', '-tzf', file], out).split('\n'));
  return file;
});
if (native && archives[0] !== nativeArchiveName(version, target))
  throw new Error(`Unexpected archive name ${archives[0]}`);
writeFileSync(
  path.join(out, 'SHA256SUMS'),
  archives.map((file) => `${sha256File(path.join(out, file))}  ${file}\n`).join(''),
);
console.log(out);
