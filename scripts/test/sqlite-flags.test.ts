import { expect, it } from 'bun:test';
import { readFileSync } from 'node:fs';
import path from 'node:path';

const repo = path.resolve(import.meta.dir, '../..');
const read = (file: string) => readFileSync(path.join(repo, file), 'utf8');

// Every build of the servers compiles the bundled SQLite the same way: cargo in the
// repository reads .cargo/config.toml, the Docker build copies it, and the Nix
// build, which does not read it, sets the same value.
it('every build compiles SQLite with the same flags', () => {
  const flags = read('.cargo/config.toml').match(/^LIBSQLITE3_FLAGS = "([^"]+)"$/m)?.[1];
  expect(flags).toBe('-DSQLITE_DEFAULT_MEMSTATUS=0');
  expect(read('nix/package.nix')).toContain(`env.LIBSQLITE3_FLAGS = "${flags}";`);
  expect(read('deploy/docker/Containerfile')).toContain(
    'COPY .cargo/config.toml .cargo/config.toml',
  );
  expect(read('deploy/docker/Containerfile.dockerignore')).toContain('!.cargo/config.toml');
});
