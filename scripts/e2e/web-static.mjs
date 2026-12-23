/** A static server for a built Web bundle, and test-only copies of the bundle
 * (scripts/e2e/README.md).
 *
 * The server answers like the nginx of `nix/module.nix`: the same response
 * headers (read from the module, so they cannot drift), those of its own for
 * `sandbox.html`, no validators, and `index.html` for every other path that
 * names no file. It is used as the `fallback` of `startAdapter`, so `/api/` and
 * `/node/` never reach it.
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

/** The one file with headers of its own. */
const FRAME_PAGE = '/sandbox.html';

/** The headers nginx sends with a static file: the `add_header` lines of
 * `blocks` in nix/module.nix. */
function moduleHeaders(blocks) {
  const module = readFileSync(path.join(repoRoot, 'nix/module.nix'), 'utf8');
  const headers = {};
  for (const name of blocks) {
    const block = new RegExp(`\\n\\s*${name} = ''\\n([\\s\\S]*?)\\n\\s*'';`).exec(module);
    if (!block) throw new Error(`${name} not found in nix/module.nix`);
    const lines = [...block[1].matchAll(/add_header (\S+) "([^"]*)" always;/g)];
    if (lines.length === 0) throw new Error(`no add_header in ${name} of nix/module.nix`);
    for (const [, header, value] of lines) headers[header.toLowerCase()] = value;
  }
  return headers;
}

/** Those of every static file but [FRAME_PAGE]. */
export const staticHeaders = () => moduleHeaders(['staticHeaders', 'staticCaching']);

/** Those of the sandboxed page for agent HTML. */
export const frameHeaders = () => moduleHeaders(['sandboxHeaders', 'staticCaching']);

/** The request handler for the bundle in `dir`. `serve(dir)` puts another
 * build in its place, as a deploy does; `requests` lists the addresses asked
 * for. `frame` replaces the headers of the sandboxed page, as a server that is not
 * configured for it would. */
export function staticApp(dir, { frame = frameHeaders() } = {}) {
  const shared = staticHeaders();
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
    requests.push(req.url);
    const headers = pathname === FRAME_PAGE ? frame : shared;
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      res.writeHead(405, headers);
      res.end();
      return;
    }
    // nginx has no fallback for the frame's page.
    const file =
      fileOf(pathname) ?? (pathname === FRAME_PAGE ? undefined : path.join(root, 'index.html'));
    if (!file) {
      res.writeHead(404, headers);
      res.end();
      return;
    }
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
