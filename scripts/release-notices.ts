import { cpSync, lstatSync, mkdirSync } from 'node:fs';
import path from 'node:path';

/** Use the same offline collector in archives, Docker builds and Nix. */
export function verifyNotices(destination: string, lock: string, vendor?: string): void {
  const check = Bun.spawnSync([
    'python3',
    '-I',
    path.join(import.meta.dir, 'crate-notices.py'),
    lock,
    destination,
    ...(vendor ? ['--vendor', vendor] : []),
  ]);
  if (check.exitCode !== 0) throw new Error(check.stderr.toString());
}

export function copyNotices(source: string, destination: string, lock: string): void {
  verifyNotices(destination, lock, source);
}

/** The project's license accompanies both native and standalone web archives.
 * Keep it separate from dependencies' notices, whose original terms remain.
 */
export function copyProjectLicense(source: string, destination: string): void {
  const license = path.join(source, 'LICENSE');
  if (!lstatSync(license).isFile()) throw new Error('Project LICENSE must be a regular file');
  mkdirSync(destination, { recursive: true });
  cpSync(license, path.join(destination, 'LICENSE'));
}
