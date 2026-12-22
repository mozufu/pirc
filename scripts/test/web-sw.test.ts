// The Web app shell's service worker (apps/app/web/sw.js, filled in for a build by
// apps/app/tool/generate_web_sw.py): what it stores, what it never touches, and when
// a new build takes over. The worker runs here in a small stand-in for the browser's
// worker scope (a cache store, a fetch that is told what to answer, timers that are
// fired by hand).
import { afterAll, beforeAll, describe, expect, it } from 'bun:test';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, '../..');
const tool = path.join(repo, 'apps/app/tool/generate_web_sw.py');
const ORIGIN = 'https://app.test';

const BUNDLE = [
  'index.html',
  'flutter_bootstrap.js',
  'flutter.js',
  'main.dart.js',
  'manifest.json',
  'version.json',
  'favicon.png',
  'canvaskit/canvaskit.js',
  'canvaskit/canvaskit.wasm',
  'canvaskit/chromium/canvaskit.js',
  'canvaskit/chromium/canvaskit.wasm',
  'canvaskit/skwasm.wasm',
  'canvaskit/canvaskit.js.symbols',
  'assets/AssetManifest.bin.json',
  'assets/fonts/MaterialIcons-Regular.otf',
  'icons/Icon-192.png',
  'fonts/roboto/v30/a.woff2',
  'fonts/LICENSE.txt',
  'fonts/SHA256SUMS',
];

function makeBundle(root: string, tag = 'one'): void {
  for (const name of BUNDLE) {
    const file = path.join(root, name);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(file, `${name} ${tag}`);
  }
}

function generate(web: string) {
  return spawnSync('python3', ['-I', tool, '--web', web], { encoding: 'utf8' });
}

type Listing = { precache: string[]; lazy: string[] };

/** Reads the generated worker's build id and manifest back out of its text. */
function describeWorker(source: string): { build: string; manifest: Listing } {
  const build = /^const BUILD = "([0-9a-f]+)";$/m.exec(source)?.[1];
  const manifest = /^const MANIFEST = (\{.*\});$/m.exec(source)?.[1];
  if (!build || !manifest) throw new Error('the worker has no build id or manifest');
  return { build, manifest: JSON.parse(manifest) as Listing };
}

let dir: string;
let source: string;
let listing: Listing;
let build: string;

beforeAll(() => {
  dir = mkdtempSync(path.join(os.tmpdir(), 'pirc-sw-'));
  makeBundle(dir);
  const result = generate(dir);
  expect(result.stderr).toBe('');
  expect(result.status).toBe(0);
  source = readFileSync(path.join(dir, 'sw.js'), 'utf8');
  ({ build, manifest: listing } = describeWorker(source));
});

afterAll(() => rmSync(dir, { recursive: true, force: true }));

/** The message of the error a promise ends with (a test of a refusal). */
async function refusal(promise: Promise<unknown> | undefined): Promise<string> {
  try {
    await promise;
  } catch (error) {
    return error instanceof Error ? error.message : String(error);
  }
  return '';
}

// ---- the worker scope -------------------------------------------------------

type Reply = {
  ok: boolean;
  type: string;
  redirected: boolean;
  status: number;
  headers: Headers;
  body: string;
  clone(): Reply;
};

function reply(body: string, over: Partial<Reply> = {}, contentType = 'text/plain'): Reply {
  const response: Reply = {
    ok: true,
    type: 'basic',
    redirected: false,
    status: 200,
    headers: new Headers({ 'content-type': contentType }),
    body,
    clone: () => response,
    ...over,
  };
  return response;
}

class FakeCache {
  items = new Map<string, Reply>();
  async put(key: string | { url: string }, response: Reply) {
    this.items.set(typeof key === 'string' ? key : key.url, response);
  }
  async match(key: string | { url: string }, options: { ignoreSearch?: boolean } = {}) {
    const url = typeof key === 'string' ? key : key.url;
    const strip = (value: string) => (options.ignoreSearch ? value.split('?')[0]! : value);
    for (const [stored, response] of this.items) if (strip(stored) === strip(url)) return response;
    return undefined;
  }
}

/** A browser-like worker scope with the worker's code loaded into it. */
function scope(code: string, answers: (url: string, request: any) => Reply | Error) {
  const stores = new Map<string, FakeCache>();
  const fetched: string[] = [];
  const timers: { fn: (...a: unknown[]) => void; ms: number; args: unknown[] }[] = [];
  const listeners = new Map<string, (event: any) => void>();
  const calls: string[] = [];
  const self: any = {
    location: { origin: ORIGIN },
    registration: {
      scope: `${ORIGIN}/`,
      unregister: async () => void calls.push('unregister'),
    },
    skipWaiting: () => void calls.push('skipWaiting'),
    clients: { claim: () => void calls.push('claim') },
    addEventListener: (type: string, fn: (event: any) => void) => void listeners.set(type, fn),
  };
  const caches = {
    open: async (name: string) => {
      if (!stores.has(name)) stores.set(name, new FakeCache());
      return stores.get(name)!;
    },
    keys: async () => [...stores.keys()],
    delete: async (name: string) => stores.delete(name),
  };
  const fetchImpl = async (input: any) => {
    const url = typeof input === 'string' ? input : input.url;
    fetched.push(url);
    const answer = answers(url, input);
    if (answer instanceof Error) throw answer;
    return answer;
  };
  const context = vm.createContext({
    self,
    caches,
    fetch: fetchImpl,
    URL,
    Request,
    Headers,
    Promise,
    Error,
    setTimeout: (fn: (...a: unknown[]) => void, ms: number, ...args: unknown[]) => {
      timers.push({ fn, ms, args });
      return timers.length;
    },
    clearTimeout: (id: number) => void (timers[id - 1] = { fn: () => {}, ms: 0, args: [] }),
  });
  vm.runInContext(code, context);

  async function dispatch(type: string, extra: Record<string, unknown> = {}) {
    const waits: Promise<unknown>[] = [];
    let answered: Promise<Reply> | undefined;
    const event = {
      ...extra,
      waitUntil: (p: Promise<unknown>) => void waits.push(p),
      respondWith: (p: Promise<Reply>) => void (answered = p),
    };
    listeners.get(type)!(event);
    await Promise.all(waits);
    return { answered, handled: answered !== undefined };
  }

  const request = (url: string, over: Record<string, unknown> = {}) => ({
    method: 'GET',
    url: url.startsWith('http') ? url : `${ORIGIN}${url}`,
    mode: 'cors',
    headers: new Headers(),
    ...over,
  });

  return { stores, fetched, timers, calls, dispatch, request };
}

const files = (url: string) => reply(`network ${new URL(url).pathname}`);
const shellPage = (body = 'shell') => reply(body, {}, 'text/html; charset=utf-8');

/** Answers every file of the bundle (the page as a page) and nothing else. */
function server(over: Record<string, Reply | Error> = {}) {
  return (url: string): Reply | Error => {
    const pathname = new URL(url).pathname;
    if (pathname in over) return over[pathname]!;
    if (pathname === '/index.html') return shellPage('the stored page');
    if (pathname === '/chat') return shellPage('the page from the network');
    return files(url);
  };
}

// ---- tests ------------------------------------------------------------------

describe('the generated worker', () => {
  it('lists the static files of the build, with the page first, and the fonts to load on demand', () => {
    expect(listing.precache[0]).toBe('index.html');
    expect(listing.precache).toContain('main.dart.js');
    expect(listing.precache).toContain('canvaskit/chromium/canvaskit.wasm');
    expect(listing.precache).toContain('canvaskit/canvaskit.wasm');
    expect(listing.precache).toContain('assets/AssetManifest.bin.json');
    expect(listing.precache).toContain('icons/Icon-192.png');
    expect(listing.lazy).toEqual(['fonts/roboto/v30/a.woff2']);
  });

  it('leaves out what the build does not use', () => {
    const all = [...listing.precache, ...listing.lazy];
    expect(all).not.toContain('canvaskit/skwasm.wasm');
    expect(all).not.toContain('canvaskit/canvaskit.js.symbols');
    expect(all).not.toContain('fonts/LICENSE.txt');
    expect(all).not.toContain('sw.js');
    // Nothing of the Gateway is a file of the build.
    expect(all.some((name) => name.startsWith('api/') || name.startsWith('node/'))).toBe(false);
  });

  it('has a build id that follows the files', () => {
    const other = mkdtempSync(path.join(os.tmpdir(), 'pirc-sw-'));
    try {
      makeBundle(other, 'two');
      expect(generate(other).status).toBe(0);
      const next = describeWorker(readFileSync(path.join(other, 'sw.js'), 'utf8'));
      expect(next.build).not.toBe(build);
      expect(next.manifest).toEqual(listing);
      // The same files give the same worker.
      makeBundle(other, 'one');
      expect(generate(other).status).toBe(0);
      expect(readFileSync(path.join(other, 'sw.js'), 'utf8')).toBe(source);
    } finally {
      rmSync(other, { recursive: true, force: true });
    }
  });

  it('is refused for a bundle without its core files', () => {
    const other = mkdtempSync(path.join(os.tmpdir(), 'pirc-sw-'));
    try {
      makeBundle(other);
      rmSync(path.join(other, 'main.dart.js'));
      const result = generate(other);
      expect(result.status).not.toBe(0);
      expect(result.stderr).toContain('main.dart.js');
    } finally {
      rmSync(other, { recursive: true, force: true });
    }
  });
});

describe('the worker file of a plain development run', () => {
  it('does nothing and unregisters itself', async () => {
    const template = readFileSync(path.join(repo, 'apps/app/web/sw.js'), 'utf8');
    const s = scope(template, server());
    await s.dispatch('install');
    await s.dispatch('message', { data: { type: 'pirc:take-over' } });
    expect(s.fetched).toEqual([]);
    await s.dispatch('activate');
    expect(s.calls).toEqual(['unregister']);
    expect((await s.dispatch('fetch', { request: s.request('/main.dart.js') })).handled).toBe(
      false,
    );
  });
});

describe('install and activate', () => {
  it('stores every listed file, fresh from the network, in a cache named after the build', async () => {
    const s = scope(source, server());
    await s.dispatch('install');
    expect([...s.stores.keys()]).toEqual([`pirc-shell-${build}`]);
    expect(s.fetched.sort()).toEqual(listing.precache.map((name) => `${ORIGIN}/${name}`).sort());
    expect(s.stores.get(`pirc-shell-${build}`)!.items.size).toBe(listing.precache.length);
  });

  it('fails to install when the proxy answers with a login redirect', async () => {
    const s = scope(
      source,
      server({ '/main.dart.js': reply('login', { redirected: true, type: 'basic' }) }),
    );
    expect(await refusal(s.dispatch('install'))).toContain('main.dart.js');
  });

  it('does not keep an error page as the page', async () => {
    const s = scope(
      source,
      server({ '/index.html': reply('<html>sign in</html>', { ok: false }) }),
    );
    expect(await refusal(s.dispatch('install'))).toContain('index.html');
  });

  it('does not keep a file that is not a page as the page', async () => {
    const s = scope(source, server({ '/index.html': reply('x') }));
    expect(await refusal(s.dispatch('install'))).toContain('index.html');
  });

  it('drops the caches of earlier builds and of the old client, and keeps its own', async () => {
    const s = scope(source, server());
    await s.dispatch('install');
    for (const name of ['pirc-shell-0000', 'relay-static-v1', 'relay-shell-v1', 'unrelated'])
      s.stores.set(name, new FakeCache());
    await s.dispatch('activate');
    expect([...s.stores.keys()].sort()).toEqual([`pirc-shell-${build}`, 'unrelated']);
  });

  it('never takes over by itself, and claims no page', async () => {
    const s = scope(source, server());
    await s.dispatch('install');
    await s.dispatch('activate');
    expect(s.calls).toEqual([]);
    expect(source.replace(/\/\/.*/g, '')).not.toContain('clients.claim');
  });

  it('takes over when Reload asks it to, and on no other message', async () => {
    const s = scope(source, server());
    await s.dispatch('install');
    for (const data of [undefined, null, 'pirc:take-over', 7, {}, { type: 'skipWaiting' }])
      await s.dispatch('message', { data });
    expect(s.calls).toEqual([]);
    await s.dispatch('message', { data: { type: 'pirc:take-over' } });
    expect(s.calls).toEqual(['skipWaiting']);
  });
});

describe('what it answers', () => {
  async function installed() {
    const s = scope(source, server());
    await s.dispatch('install');
    s.fetched.length = 0;
    return s;
  }

  it('answers a file of the build from the cache, without the network', async () => {
    const s = await installed();
    const { answered, handled } = await s.dispatch('fetch', {
      request: s.request('/main.dart.js?v=1'),
    });
    expect(handled).toBe(true);
    expect((await answered)!.body).toBe('network /main.dart.js');
    expect(s.fetched).toEqual([]);
  });

  it('stores a font slice the first time it is asked for, then serves it', async () => {
    const s = await installed();
    const first = await s.dispatch('fetch', { request: s.request('/fonts/roboto/v30/a.woff2') });
    expect((await first.answered)!.body).toBe('network /fonts/roboto/v30/a.woff2');
    expect(s.fetched).toEqual([`${ORIGIN}/fonts/roboto/v30/a.woff2`]);
    const second = await s.dispatch('fetch', { request: s.request('/fonts/roboto/v30/a.woff2') });
    await second.answered;
    expect(s.fetched).toHaveLength(1);
  });

  it('leaves the Gateway, the proxy and every other request to the network', async () => {
    const s = await installed();
    const untouched = [
      s.request('/api/sessions'),
      s.request('/api/hints', { mode: 'websocket' }),
      s.request('/node/connect'),
      s.request('/_pirc_auth'),
      s.request('/api/threads', { method: 'POST' }),
      s.request('/main.dart.js', { method: 'POST' }),
      s.request('/canvaskit/skwasm.wasm'),
      s.request('/sw.js'),
      s.request('/some/other/file.txt'),
      s.request('https://elsewhere.test/main.dart.js'),
      s.request('/main.dart.js', { headers: new Headers({ range: 'bytes=0-9' }) }),
      s.request('/api/export', { mode: 'navigate' }),
      s.request('/node/connect', { mode: 'navigate' }),
    ];
    for (const request of untouched)
      expect((await s.dispatch('fetch', { request })).handled).toBe(false);
    expect(s.fetched).toEqual([]);
  });

  it('opens a page from the network first, and does not store what it got', async () => {
    const s = await installed();
    const { answered } = await s.dispatch('fetch', {
      request: s.request('/chat', { mode: 'navigate' }),
    });
    expect((await answered)!.body).toBe('the page from the network');
    expect(s.fetched).toEqual([`${ORIGIN}/chat`]);
    const cache = s.stores.get(`pirc-shell-${build}`)!;
    expect((await cache.match(`${ORIGIN}/index.html`))!.body).toBe('the stored page');
    expect(await cache.match(`${ORIGIN}/chat`)).toBeUndefined();
  });

  it('passes a login redirect of the proxy on as it is', async () => {
    const login = reply('', { type: 'opaqueredirect', ok: false, status: 0 });
    const s = scope(source, server({ '/chat': login }));
    await s.dispatch('install');
    const { answered } = await s.dispatch('fetch', {
      request: s.request('/chat', { mode: 'navigate' }),
    });
    expect(await answered).toBe(login);
  });

  it('opens the cached page when the network fails', async () => {
    const s = scope(source, server());
    await s.dispatch('install');
    const offline = scope(source, () => new TypeError('Failed to fetch'));
    // Move the stored build into the offline scope: the same browser, no network.
    for (const [name, cache] of s.stores) offline.stores.set(name, cache);
    const { answered } = await offline.dispatch('fetch', {
      request: offline.request('/chat?open=x', { mode: 'navigate' }),
    });
    expect((await answered)!.body).toBe('the stored page');
  });

  it('opens the cached page when the network is too slow, and the network page when it answers in time', async () => {
    const s = scope(source, server());
    await s.dispatch('install');
    const slow = scope(source, () => new Promise(() => {}) as unknown as Reply);
    for (const [name, cache] of s.stores) slow.stores.set(name, cache);
    const pending = slow.dispatch('fetch', {
      request: slow.request('/chat', { mode: 'navigate' }),
    });
    const { answered } = await pending;
    // The wait is three seconds; fire it by hand.
    const timer = slow.timers.find((t) => t.ms === 3000);
    expect(timer).toBeDefined();
    timer!.fn(...timer!.args);
    expect((await answered)!.body).toBe('the stored page');

    const quick = scope(source, server());
    await quick.dispatch('install');
    const fast = await quick.dispatch('fetch', {
      request: quick.request('/chat', { mode: 'navigate' }),
    });
    expect((await fast.answered)!.body).toBe('the page from the network');
  });

  it('fails a page with no network and nothing stored', async () => {
    const s = scope(source, () => new TypeError('Failed to fetch'));
    s.stores.set(`pirc-shell-${build}`, new FakeCache());
    const { answered } = await s.dispatch('fetch', {
      request: s.request('/chat', { mode: 'navigate' }),
    });
    expect(await refusal(answered)).toContain('Failed to fetch');
  });
});
