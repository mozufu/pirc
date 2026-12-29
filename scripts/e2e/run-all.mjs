/** Run the cross-layer checks (V1, V2): `node scripts/e2e/run-all.mjs`.
 *
 *   --only v1,v2        run a subset (v1 needs a local Chrome or Chromium)
 *   --only web          the Web bundle smoke test: needs Chrome or Chromium and
 *                       a built apps/app/build/web, so it is not run by default
 *   --only frame-host   the host of the frame for agent HTML: needs Chrome or
 *                       Chromium and the harness build (scripts/e2e/README.md)
 *
 * Builds the current Gateway and Node once (cargo build --locked), runs each
 * script as a child process, prints a summary and exits non-zero if any failed.
 * Every run uses fresh temporary directories and stops every process it starts.
 */
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildCurrent, coverage } from './lib.mjs';
import { findChrome } from './browser.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const value = (flag) => (args.includes(flag) ? args[args.indexOf(flag) + 1] : undefined);
const only = (value('--only') ?? 'v1,v2').split(',');
const steps = [
  ['v1', 'v1-hostile-forms.mjs', { browser: true }],
  ['v2', 'v2-proxy.mjs'],
  ['v2', 'v2-proxy-config.mjs'],
  ['v2', 'v2-pairing.mjs'],
  ['web', 'web-bundle.mjs', { browser: true }],
  ['frame-host', 'web-frame-host.mjs', { browser: true }],
].filter(([group]) => only.includes(group));

console.log('coverage:', JSON.stringify(coverage(), null, 1));
buildCurrent();
const env = { ...process.env, PIRC_E2E_SKIP_BUILD: '1' };
const summary = [];
for (const [, script, { browser } = {}] of steps) {
  console.log(`\n=== ${script} ===`);
  if (browser && !findChrome() && process.env.PIRC_E2E_REQUIRE_BROWSER !== '1') {
    console.log('no Chrome or Chromium found (PIRC_E2E_CHROME names one): skipped');
    summary.push([script, 'SKIPPED (no browser)', '0s']);
    continue;
  }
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
process.exit(summary.some(([, outcome]) => outcome.startsWith('FAILED')) ? 1 : 0);
