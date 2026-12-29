import { expect, test } from 'bun:test';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dir, '../..');
const read = (file: string) => readFileSync(path.join(root, file), 'utf8');

test('the operator node probe declares the API version the Gateway accepts', () => {
  const source = read('crates/pirc-gateway/src/capabilities.rs');
  const version = /const API_VERSION: u32 = (\d+);/.exec(source)?.[1];
  expect(version).toBeDefined();
  const probe = read('docs/deploy/gateway.md')
    .split('\n')
    .find((line) => line.startsWith('curl ') && line.endsWith('/api/nodes'));
  expect(probe).toContain(`X-Pirc-Client: probe/${version}`);
});

test('the first-send instructions name real conformance targets', () => {
  const doc = readFileSync(path.join(root, 'docs/development/first-send-acceptance.md'), 'utf8');
  const names = [...doc.matchAll(/--test\s+([\w-]+)/g)].map((match) => match[1]!);
  expect(names.length).toBeGreaterThan(0);
  for (const name of names) {
    const file = `crates/pirc-conformance/tests/${name}.rs`;
    expect(existsSync(path.join(root, file)), file).toBe(true);
  }
});
