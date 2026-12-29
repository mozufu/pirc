import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';

function workflow(name: string) {
  return Bun.YAML.parse(
    readFileSync(new URL(`../../.github/workflows/${name}.yml`, import.meta.url), 'utf8'),
  ) as {
    on: Record<string, { paths: string[] }>;
    jobs: Record<string, { steps: { run?: string; env?: Record<string, string> }[] }>;
  };
}

const check = workflow('check');
const client = workflow('client');

test('shared data changes run the Dart suite on pushes and pull requests', () => {
  for (const event of ['push', 'pull_request']) {
    for (const file of [
      'fixtures/mobile-parity/mermaid-flow-parser-expected.json',
      'fixtures/release-info/cases.json',
      'docs/design/data/pot-avatar.json',
    ]) {
      expect(
        client.on[event]!.paths.some((pattern) => new Bun.Glob(pattern).match(file)),
        file,
      ).toBe(true);
    }
  }
});

test('platform checks run in jobs with their prerequisites', () => {
  const steps = (job: string) => check.jobs[job]!.steps.map((step) => step.run ?? '').join('\n');
  expect(steps('check')).toContain('crates/pirc-llm/tests/feature-matrix.sh');
  expect(steps('sandbox-podman')).toContain('--test sandbox_linux_ssh_agent');
  const forms = check.jobs.release!.steps.find((step) =>
    step.run?.includes('run-all.mjs --only v1'),
  );
  expect(forms?.env?.PIRC_E2E_REQUIRE_BROWSER).toBe('1');
  expect(
    client.jobs.test!.steps.some(
      (step) =>
        step.run?.includes('--platform chrome') &&
        step.run.includes('snapshot_backend_web_test.dart'),
    ),
  ).toBe(true);
});
