// The end-to-end checks start a real Gateway (scripts/e2e/lib.mjs). It must not
// ask GitHub for versions while they run.
import { afterAll, describe, expect, it } from 'bun:test';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const temp = mkdtempSync(path.join(os.tmpdir(), 'e2e-stack-'));
afterAll(() => rmSync(temp, { recursive: true, force: true }));

describe('startStack', () => {
  it('points the Gateway’s release requests at this machine', async () => {
    // Not a literal, so the type check does not ask for types of the .mjs file.
    const library = '../e2e/lib.mjs';
    const { startStack } = await import(library);
    // Stands for the Gateway: answers the health check and keeps what it was given.
    const gateway = path.join(temp, 'gateway');
    const seen = path.join(temp, 'release-base');
    writeFileSync(
      gateway,
      `#!/usr/bin/env node
require('node:fs').writeFileSync(${JSON.stringify(seen)}, process.env.PIRC_UPDATES_GITHUB_BASE ?? '');
require('node:http')
  .createServer((req, res) => res.end(JSON.stringify({ nodes: 0 })))
  .listen(Number(process.env.PIRC_PORT), '127.0.0.1');
`,
    );
    chmodSync(gateway, 0o755);
    const stack = await startStack({
      root: temp,
      bins: { gateway, node: gateway },
      llm: { baseUrl: 'http://127.0.0.1:9/v1' },
      nodes: [],
    });
    await stack.stop();
    expect(readFileSync(seen, 'utf8')).toBe('http://127.0.0.1:9');
  });
});
