/** A static server for a built Web bundle, and test-only copies of the bundle
 * (scripts/e2e/README.md).
 *
 * The server answers like the nginx of `nix/module.nix`: the same response
 * headers (read from the module, so they cannot drift), no validators, and
 * `index.html` for every path that names no file. It is used as the `fallback`
 * of `startAdapter`, so `/api/` and `/node/` never reach it.
 */
import { cpSync, existsSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { repoRoot } from './lib.mjs';

/** The production bundle `apps/app/tool/build_web.sh` writes. */
export const BUNDLE_DIR = path.join(repoRoot, 'apps/app/build/web');

const TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript',
  '.mjs': 'application/javascript',
  '.json': 'application/json',
  '.wasm': 'application/wasm',
  '.css': 'text/css',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.woff2': 'font/woff2',
  '.otf': 'font/otf',
  '.ttf': 'font/ttf',
  '.txt': 'text/plain; charset=utf-8',
};

/** The headers nginx sends with every static file: the `add_header` lines of
 * `staticHeaders` and `staticCaching` in nix/module.nix. */
export function staticHeaders() {
  const module = readFileSync(path.join(repoRoot, 'nix/module.nix'), 'utf8');
  const headers = {};
  for (const name of ['staticHeaders', 'staticCaching']) {
    const block = new RegExp(`\\n\\s*${name} = ''\\n([\\s\\S]*?)\\n\\s*'';`).exec(module);
    if (!block) throw new Error(`${name} not found in nix/module.nix`);
    const lines = [...block[1].matchAll(/add_header (\S+) "([^"]*)" always;/g)];
    if (lines.length === 0) throw new Error(`no add_header in ${name} of nix/module.nix`);
    for (const [, header, value] of lines) headers[header.toLowerCase()] = value;
  }
  return headers;
}

/** The request handler for the bundle in `dir`. `serve(dir)` puts another
 * build in its place, as a deploy does; `requests` lists the paths asked for. */
export function staticApp(dir) {
  const headers = staticHeaders();
  let root = path.resolve(dir);
  const requests = [];
  const fileOf = (pathname) => {
    let file;
    try {
      file = path.join(root, decodeURIComponent(pathname));
    } catch {
      return undefined;
    }
    if (file !== root && !file.startsWith(root + path.sep)) return undefined;
    if (existsSync(file) && statSync(file).isDirectory()) file = path.join(file, 'index.html');
    return existsSync(file) && statSync(file).isFile() ? file : undefined;
  };
  const handler = (req, res) => {
    const { pathname } = new URL(req.url, 'http://static.invalid');
    requests.push(pathname);
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      res.writeHead(405, headers);
      res.end();
      return;
    }
    const file = fileOf(pathname) ?? path.join(root, 'index.html');
    const body = readFileSync(file);
    res.writeHead(200, {
      ...headers,
      'content-type': TYPES[path.extname(file)] ?? 'application/octet-stream',
      'content-length': body.length,
    });
    res.end(req.method === 'HEAD' ? undefined : body);
  };
  return {
    handler,
    requests,
    serve(next) {
      root = path.resolve(next);
    },
  };
}

/** A copy of the bundle in `dest` with some files rewritten. `edits` maps a
 * file of the bundle to a function of its text. The source is never changed. */
export function copyBundle(source, dest, edits = {}) {
  cpSync(source, dest, { recursive: true });
  for (const [name, edit] of Object.entries(edits)) {
    const file = path.join(dest, name);
    const before = readFileSync(file, 'utf8');
    const after = edit(before);
    if (after === before) throw new Error(`the test edit of ${name} changed nothing`);
    writeFileSync(file, after);
  }
  return dest;
}
