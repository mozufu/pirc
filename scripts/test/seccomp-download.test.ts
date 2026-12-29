import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

test('the smoke check retries a temporary profile download failure', async () => {
  const smoke = readFileSync(new URL('../../deploy/docker/smoke.sh', import.meta.url), 'utf8');
  const line = smoke.split('\n').find((s) => s.startsWith('curl ') && s.includes('"$profile_url"'));
  expect(line).toBeDefined();
  let requests = 0;
  const server = Bun.serve({
    hostname: '127.0.0.1',
    port: 0,
    fetch: () => (++requests === 1 ? new Response('busy', { status: 503 }) : new Response('{}')),
  });
  const work = mkdtempSync(path.join(tmpdir(), 'pirc-profile-'));
  try {
    const download = Bun.spawn(['bash', '-euc', line!], {
      env: { PATH: process.env.PATH, work, profile_url: server.url.href },
      stderr: 'pipe',
    });
    expect(await download.exited).toBe(0);
    expect(requests).toBe(2);
    expect(readFileSync(path.join(work, 'default.json'), 'utf8')).toBe('{}');
  } finally {
    server.stop(true);
    rmSync(work, { recursive: true, force: true });
  }
});
