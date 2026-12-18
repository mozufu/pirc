import { expect, it } from 'bun:test';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const repo = path.resolve(import.meta.dir, '../..');
const tool = path.join(repo, 'apps/app/tool/mirror_web_fonts.py');
const sums = path.join(repo, 'apps/app/web/fonts/SHA256SUMS');
const mirrored = readFileSync(sums, 'utf8')
  .trimEnd()
  .split('\n')
  .map((line) => line.split('  ')[1]!);

function check(names: string[]) {
  const dir = mkdtempSync(path.join(os.tmpdir(), 'pirc-web-fonts-'));
  try {
    const mainJs = path.join(dir, 'main.dart.js');
    writeFileSync(mainJs, names.map((name) => `const f = "${name}";`).join('\n'));
    return spawnSync('python3', ['-I', tool, '--check', '--main-js', mainJs], {
      encoding: 'utf8',
    });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

it('the engine name list accepts the mirrored fallback slices', () => {
  const result = check(mirrored);
  expect(result.stderr).toBe('');
  expect(result.status).toBe(0);
  expect(result.stdout).toContain(`${mirrored.length} fallback font slices mirrored`);
});

it('a selected partial-family slice missing from the engine fails the check', () => {
  const names = mirrored.filter((name) => !name.endsWith('.99.woff2'));
  const result = check(names);
  expect(result.status).not.toBe(0);
  expect(result.stderr).toContain('names no unique notosanskr slice ending in .99.woff2');
});

it('an unmirrored slice in a complete family fails the check', () => {
  const result = check([...mirrored, 'roboto/v32/missing.woff2']);
  expect(result.status).not.toBe(0);
  expect(result.stderr).toContain('not mirrored: roboto/v32/missing.woff2');
});

it('other slices of a partially mirrored family stay optional', () => {
  const result = check([...mirrored, 'notosanshk/v32/unmirrored.0.woff2']);
  expect(result.stderr).toBe('');
  expect(result.status).toBe(0);
});
