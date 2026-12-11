import { expect, it } from 'bun:test';
import { readFileSync } from 'node:fs';
import path from 'node:path';

const repo = path.resolve(import.meta.dir, '../..');

/** The text of the first fenced block under `heading`, without the list indentation. */
function fencedBlockUnder(markdown: string, heading: string): string {
  const lines = markdown.split('\n');
  const start = lines.findIndex((line) => line.trim() === heading);
  expect(start).toBeGreaterThanOrEqual(0);
  const open = lines.findIndex((line, index) => index > start && /^\s*```/.test(line));
  expect(open).toBeGreaterThan(start);
  const indent = lines[open].match(/^\s*/)![0].length;
  const close = lines.findIndex((line, index) => index > open && /^\s*```\s*$/.test(line));
  expect(close).toBeGreaterThan(open);
  return `${lines
    .slice(open + 1, close)
    .map((line) => line.slice(indent))
    .join('\n')}\n`;
}

it('documents the AppArmor profile for bubblewrap exactly as the file CI loads', () => {
  const file = readFileSync(path.join(repo, 'docs/deploy/apparmor/pirc-bwrap-native'), 'utf8');
  const doc = readFileSync(path.join(repo, 'docs/deploy/sandbox-and-browser.md'), 'utf8');
  const documented = fencedBlockUnder(
    doc,
    '#### Ubuntu 23.10 and later: an AppArmor profile for bubblewrap',
  );
  expect(documented).toBe(file);
  expect(file).toContain('profile pirc-bwrap-native /usr/bin/bwrap flags=(unconfined) {');
  expect(file).toContain('userns,');
});

it('names the profile differently from the Docker one, which has another purpose', () => {
  const file = readFileSync(path.join(repo, 'docs/deploy/apparmor/pirc-bwrap-native'), 'utf8');
  expect(file).not.toMatch(/profile pirc-bwrap /);
});
