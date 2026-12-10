/** Run the cross-layer checks (V2): `node scripts/e2e/run-all.mjs`.
 *
 *   --only v2           run a subset (V2 is the only group left)
 *
 * Builds the current Gateway and Node once (cargo build --locked), runs each
 * script as a child process, prints a summary and exits non-zero if any failed.
 * Every run uses fresh temporary directories and stops every process it starts.
 */
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildCurrent, coverage } from './lib.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const value = (flag) => (args.includes(flag) ? args[args.indexOf(flag) + 1] : undefined);
const only = (value('--only') ?? 'v2').split(',');
const steps = [
  ['v2', 'v2-proxy.mjs'],
  ['v2', 'v2-proxy-config.mjs'],
].filter(([group]) => only.includes(group));

console.log('coverage:', JSON.stringify(coverage(), null, 1));
buildCurrent();
const env = { ...process.env, PIRC_E2E_SKIP_BUILD: '1' };
const summary = [];
for (const [, script] of steps) {
  console.log(`\n=== ${script} ===`);
  const started = Date.now();
  const result = spawnSync(process.execPath, [path.join(here, script)], { stdio: 'inherit', env });
  summary.push([
    script,
    result.status === 0 ? 'passed' : `FAILED (exit ${result.status})`,
    ((Date.now() - started) / 1000).toFixed(0) + 's',
  ]);
}
console.log('\n=== summary ===');
for (const [script, outcome, took] of summary)
  console.log(`${outcome.padEnd(18)} ${script} (${took})`);
process.exit(summary.some(([, outcome]) => outcome !== 'passed') ? 1 : 0);
