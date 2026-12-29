import { expect, test } from 'bun:test';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dir, '../..');

test('the first-send instructions name real conformance targets', () => {
  const doc = readFileSync(path.join(root, 'docs/development/first-send-acceptance.md'), 'utf8');
  const names = [...doc.matchAll(/--test\s+([\w-]+)/g)].map((match) => match[1]!);
  expect(names.length).toBeGreaterThan(0);
  for (const name of names) {
    const file = `crates/pirc-conformance/tests/${name}.rs`;
    expect(existsSync(path.join(root, file)), file).toBe(true);
  }
});
