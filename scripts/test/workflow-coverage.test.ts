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

test('the client verifies the generated icons and both APKs; Check runs the frame host', () => {
  const build = client.jobs.build!.steps.map((step) => step.run).join('\n');
  expect(build).toContain('generate_icons.py --check');
  expect(build).toContain('verify_apk_scripts.py');
  expect(build).toContain('for flavor in standard tailscale');
  const release = check.jobs.release!.steps.map((step) => step.run).join('\n');
  expect(release).toContain('tool/frame_host_harness.dart');
  expect(release).toContain('node scripts/e2e/web-frame-host.mjs');
});

test('native Rust tests cover arm64 on Check and macOS before packaging', () => {
  const native = workflow('release').jobs.native!;
  expect(native.steps.findIndex((s) => s.run?.includes('cargo test --locked'))).toBeGreaterThan(-1);
  expect(native.steps.findIndex((s) => s.run?.includes('cargo test --locked'))).toBeLessThan(
    native.steps.findIndex((s) => s.run?.includes('package-release.ts')),
  );
  expect(check.jobs.arm64?.steps.some((s) => s.run?.includes('cargo test --locked'))).toBe(true);
});

test('weekly release builds check the actual unsigned APK without signing material', () => {
  const weekly = workflow('android-weekly');
  expect(weekly.on.schedule).toMatchObject([{ cron: '17 4 * * 2' }]);
  const build = weekly.jobs.standard!.steps.find((step) => step.run?.includes('flutter build apk'));
  expect(build?.env?.PIRC_ANDROID_UNSIGNED_CHECK).toBe('1');
  expect(build?.run).toContain('flutter build apk --release');
  expect(build?.run).toContain('verify_release.py --flavor standard --unsigned-check');
  expect(JSON.stringify(weekly)).not.toMatch(/android-signing|secrets\.|--cert-der/);
});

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
