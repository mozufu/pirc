// The JavaScript the Android app runs documents with is packaged in its assets
// (apps/app/android/app/src/main/assets/scripts). These tests pin those files to
// their recorded origin, and check that apps/app/tool/verify_apk_scripts.py
// refuses an APK that does not hold exactly them.
import { afterAll, describe, expect, it } from 'bun:test';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { cpSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const assets = path.join(repo, 'apps/app/android/app/src/main/assets/scripts');
const tool = path.join(repo, 'apps/app/tool/verify_apk_scripts.py');
const read = (name: string) => readFileSync(path.join(assets, name));
const sha256 = (name: string) => createHash('sha256').update(read(name)).digest('hex');
const temp = mkdtempSync(path.join(os.tmpdir(), 'apk-scripts-'));
afterAll(() => rmSync(temp, { recursive: true, force: true }));

describe('the packaged document scripts', () => {
  it('are the files their provenance names', () => {
    const canvas = JSON.parse(read('document-canvas-text.provenance.json').toString());
    expect(sha256('document-canvas-text.js')).toBe(canvas.bundleSha256);
    expect(sha256('document-canvas-text.wasm')).toBe(canvas.wasmSha256);
    // The notice is Skia's licence followed by Emscripten's.
    const notice = read('document-canvas-text.LICENSE.txt').toString('latin1');
    const parts = notice.split('\n\nEmscripten runtime support\n\n');
    expect(parts.map((part) => createHash('sha256').update(part, 'latin1').digest('hex'))).toEqual([
      canvas.licenseSha256,
      canvas.emscriptenLicense.sha256,
    ]);
    const records = readFileSync(path.join(repo, 'docs/development/historical-records.md'), 'utf8');
    expect(records).toContain(sha256('document-script-runtime.js'));
  });

  it('name each JavaScript package of the runtime in its notices', () => {
    const notices = read('document-script-runtime.THIRD_PARTY.txt').toString();
    const provenance = JSON.parse(read('document-script-runtime.provenance.json').toString());
    expect(notices).toContain(`linkedom@${provenance.version}`);
    for (const name of [
      'css-select',
      'cssom',
      'html-escaper',
      'htmlparser2',
      'uhyphen',
      'boolbase',
      'css-what',
      'domelementtype',
      'domhandler',
      'dom-serializer',
      'domutils',
      'entities',
      'nth-check',
    ])
      expect(notices).toContain(name);
  });
});

describe('verify_apk_scripts.py', () => {
  /** An APK (a zip) holding `change` applied to a copy of the assets. */
  function verify(name: string, change: (dir: string) => void = () => undefined) {
    const root = path.join(temp, name);
    cpSync(assets, path.join(root, 'assets/scripts'), { recursive: true });
    cpSync(
      path.join(repo, 'apps/app/assets/PORTED-NOTICES.txt'),
      path.join(root, 'assets/flutter_assets/assets/PORTED-NOTICES.txt'),
    );
    change(path.join(root, 'assets/scripts'));
    const apk = path.join(temp, `${name}.apk`);
    const zip = spawnSync(
      'python3',
      [
        '-I',
        '-c',
        'import pathlib,sys,zipfile\n' +
          'root = pathlib.Path(sys.argv[2])\n' +
          "with zipfile.ZipFile(sys.argv[1], 'w') as z:\n" +
          "    for f in root.rglob('*'):\n" +
          '        z.write(f, f.relative_to(root).as_posix())\n',
        apk,
        root,
      ],
      { encoding: 'utf8' },
    );
    expect(zip.stderr).toBe('');
    return spawnSync('python3', ['-I', tool, '--apk', apk], { encoding: 'utf8' });
  }

  it('accepts an APK with the packaged files', () => {
    const result = verify('whole');
    expect(result.stderr).toBe('');
    expect(result.status).toBe(0);
    expect(result.stdout).toContain(`${readdirSync(assets).length} script assets`);
  });

  it('rejects a missing or altered port notice', () => {
    for (const kind of ['missing', 'changed']) {
      const result = verify(`notice-${kind}`, (dir) => {
        const file = path.resolve(dir, '../flutter_assets/assets/PORTED-NOTICES.txt');
        if (kind === 'missing') rmSync(file);
        else writeFileSync(file, 'truncated');
      });
      expect(result.status).toBe(1);
      expect(result.stderr).toContain(`${kind}: assets/flutter_assets/assets/PORTED-NOTICES.txt`);
    }
  });

  it.each([
    ['missing', 'document-script-runtime.js', (file: string) => rmSync(file)],
    ['changed', 'document-canvas-text.wasm', (file: string) => writeFileSync(file, 'x')],
    ['extra', 'unknown-package.js', (file: string) => writeFileSync(file, 'x')],
  ])('refuses an APK with a %s script', (kind, file, change) => {
    const result = verify(kind, (dir) => change(path.join(dir, file)));
    expect(result.status).toBe(1);
    expect(result.stderr).toContain(`${kind}: assets/scripts/${file}`);
  });
});
