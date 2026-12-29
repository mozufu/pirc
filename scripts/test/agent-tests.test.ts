import { describe, expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { cases, problems } from '../agent-tests.js';

const root = path.join(import.meta.dir, '..', '..');
const read = (file: string) => readFileSync(path.join(root, file), 'utf8');
const source = read('crates/pirc-node/src/workspace_memory/tests.rs');
const starts = source.match(/AgentRun::start_with_node\(options, test_node\(\)\)/g)?.length ?? 0;

describe('node tests that need a built agent', () => {
  test('the check job runs them', () => {
    expect(JSON.parse(read('package.json')).scripts['check:base']).toContain(
      'bun scripts/agent-tests.ts',
    );
  });

  test('each requires a built agent, including in the default suite', () => {
    expect(starts).toBeGreaterThanOrEqual(4);
    expect(new Set(cases).size).toBe(starts);
    for (const name of cases) expect(source).toContain(`async fn ${name}()`);
    expect(source).not.toMatch(/AgentRun::start.*\.await else \{\s*return;/);
  });

  test('a run that skipped or lost one is not accepted', () => {
    const result = (passed: number) =>
      `test result: ok. ${passed} passed; 0 failed; 0 ignored; 0 measured; 9 filtered out;`;
    expect(problems(result(4), 4)).toEqual([]);
    expect(problems(result(3), 4)).not.toEqual([]);
    expect(problems(result(0), 0)).not.toEqual([]);
    expect(problems('', 4)).not.toEqual([]);
  });
});
