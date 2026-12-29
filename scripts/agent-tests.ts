/**
 * Run the pirc-node tests that start a real agent. They need the built
 * `pirc-node`. The full suite builds it automatically, and this focused check
 * also verifies that all four are still present and ran.
 */
import path from 'node:path';
import { tally } from './conformance-accounting.js';

const root = path.join(import.meta.dir, '..');

export const cases = [
  'committed_clear_and_forget_survive_lost_ack_resend_and_confirmation',
  'parallel_resend_and_reversible_retry_rejection_preserve_unknown_original',
  'late_views_after_clear_forget_and_newer_unknown_ack_proofs_never_show_old_notes',
  'a_real_late_ptc_hook_keeps_its_execution_across_reused_parent_ids_and_restart',
];

export function problems(output: string, expected: number): string[] {
  const found = tally(output);
  if (expected > 0 && found.passed === expected && found.ignored === 0) return [];
  return [`${found.passed} passed and ${found.ignored} ignored, expected ${expected} to pass`];
}

async function run(): Promise<number> {
  const build = Bun.spawnSync(['cargo', 'build', '--locked', '-p', 'pirc-node'], {
    cwd: root,
    stdout: 'inherit',
    stderr: 'inherit',
  });
  if (build.exitCode !== 0) return build.exitCode ?? 1;

  const child = Bun.spawn(
    [
      'cargo',
      'test',
      '--locked',
      '-p',
      'pirc-node',
      '--lib',
      '--',
      '--exact',
      ...cases.map((name) => `workspace_memory::tests::${name}`),
    ],
    {
      cwd: root,
      stdout: 'pipe',
      stderr: 'inherit',
    },
  );
  const decoder = new TextDecoder();
  let output = '';
  for await (const chunk of child.stdout) {
    const text = decoder.decode(chunk, { stream: true });
    output += text;
    process.stdout.write(text);
  }
  const exitCode = await child.exited;
  if (exitCode !== 0) return exitCode;

  const wrong = problems(output, cases.length);
  for (const problem of wrong) console.error(`agent tests: ${problem}`);
  return wrong.length > 0 ? 1 : 0;
}

if (import.meta.main) process.exit(await run());
