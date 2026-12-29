import { expect, test } from 'bun:test';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dir, '../..');
const read = (file: string) => readFileSync(path.join(root, file), 'utf8');

test('the recovery probes run read-only against both complete schema fixtures', () => {
  const doc = read('docs/deploy/backup-and-recovery.md');
  const probes = [
    ...doc.matchAll(/sqlite3 -readonly -bail (\w+)\.sqlite <<'SQL'\n([\s\S]+?)\nSQL/g),
  ];
  expect(probes.map((m) => m[1])).toEqual(['gateway', 'node']);
  for (const [, role, sql] of probes) {
    const check = Bun.spawnSync(
      [
        'python3',
        '-I',
        '-c',
        `
from pathlib import Path
import sqlite3, sys, tempfile
fixtures = Path("fixtures/schema") / sys.argv[1]
fixture = max(fixtures.glob("full-*.sql"), key=lambda f: int(f.stem.split("-")[1]))
with tempfile.TemporaryDirectory() as tmp:
    source = sqlite3.connect(":memory:")
    source.executescript(fixture.read_text())
    file = Path(tmp) / "copy.sqlite"
    copy = sqlite3.connect(file)
    source.backup(copy)
    copy.close()
    db = sqlite3.connect(file.as_uri()+"?mode=ro", uri=True)
    results = [db.execute(s).fetchall() for s in sys.argv[2].split(";") if s.strip()]
    assert results[:4] == [[], [(1,)], [("ok",)], []], results
    assert results[4], "missing session"
`,
        role!,
        sql!,
      ],
      { cwd: root },
    );
    expect(check.exitCode, check.stderr.toString()).toBe(0);
  }
});

test('the release guide uses the repository and symbol retention in the release job', () => {
  const guide = read('docs/development/releasing.md');
  const workflow = read('.github/workflows/release.yml');
  const days = /name: release-android-symbols[\s\S]*?retention-days: (\d+)/.exec(workflow)?.[1];
  expect(guide.includes(`artifact for ${days} days`)).toBe(true);
  for (const [, repo] of guide.matchAll(/--repo ([\w-]+\/pirc)/g)) expect(repo).toBe('mozufu/pirc');
});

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
