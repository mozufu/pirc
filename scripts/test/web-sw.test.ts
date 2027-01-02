// The Web app's service worker (apps/app/web/sw.js, filled in for a build by
// apps/app/tool/generate_web_sw.py): what it stores, what it never touches, when a
// new build takes over, and its Web Push part (what a push shows, what a click
// opens). The worker runs here in a small stand-in for the browser's worker scope (a
// cache store, a fetch that is told what to answer, timers that are fired by hand,
// windows and notifications).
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
  'fonts/notosanstc/v39/b.woff2',
  'fonts/LICENSE.txt',
  'fonts/SHA256SUMS',
  'sandbox.html',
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

type Listing = {
  precache: string[];
  lazy: string[];
  engine: Record<string, string[]>;
  hashes: Record<string, string>;
};
/** The bytes [name] has in the bundle the tests build. */
const bytesOf = (name: string) => `${name} one`;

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

const CHROME =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) ' +
  'Chrome/140.0.0.0 Safari/537.36';
const FIREFOX = 'Mozilla/5.0 (X11; Linux x86_64; rv:143.0) Gecko/20100101 Firefox/143.0';
const SAFARI =
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) ' +
  'Version/26.0 Safari/605.1.15';
/** An app added to the Home Screen: its user agent does not say "Safari". */
const HOME_SCREEN =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 ' +
  '(KHTML, like Gecko) Mobile/15E148';

type Reply = {
  ok: boolean;
  type: string;
  redirected: boolean;
  status: number;
  headers: Headers;
  body: string;
  clone(): Reply;
  arrayBuffer(): Promise<ArrayBufferLike>;
  text(): Promise<string>;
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
    arrayBuffer: async () => new TextEncoder().encode(response.body).buffer,
    text: async () => response.body,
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
    // A fresh copy each time, as a browser's cache gives one.
    for (const [stored, response] of this.items)
      if (strip(stored) === strip(url)) return response.clone();
    return undefined;
  }
  async keys() {
    return [...this.items.keys()].map((url) => ({ url }));
  }
  async delete(key: string | { url: string }) {
    return this.items.delete(typeof key === 'string' ? key : key.url);
  }
}

type Shown = { title: string; body?: string; tag?: string; data?: any; [key: string]: any };

/** A window of the origin, as the worker sees it, answering like the app. */
type FakeWindow = {
  url: string;
  focused: boolean;
  visibilityState: 'visible' | 'hidden';
  frameType: 'top-level' | 'nested';
  posted: any[];
  focus: () => Promise<void>;
  postMessage: (message: any, ports?: any[]) => void;
};

function appWindow(
  route: string | null,
  over: Partial<FakeWindow> & { focusFails?: boolean } = {},
): FakeWindow & { focusCalls: number } {
  const window = {
    // The address it was opened at: it does not follow the app's hash routes.
    url: `${ORIGIN}/`,
    focused: true,
    visibilityState: 'visible' as const,
    frameType: 'top-level' as const,
    posted: [] as any[],
    focusCalls: 0,
    focus: async () => {
      window.focusCalls++;
      if (over.focusFails) throw new Error('not allowed');
    },
    postMessage: (message: any, ports: any[] = []) => {
      if (message.type === 'pirc:where') {
        if (route !== null) ports[0].postMessage({ location: route });
      } else window.posted.push(message);
    },
    ...over,
  };
  return window;
}

/** A browser-like worker scope with the worker's code loaded into it, in a
 * browser that says it is `userAgent`. */
function scope(
  code: string,
  answers: (url: string, request: any) => Reply | Error,
  userAgent = CHROME,
) {
  const stores = new Map<string, FakeCache>();
  const fetched: string[] = [];
  const timers: { fn: (...a: unknown[]) => void; ms: number; args: unknown[] }[] = [];
  const listeners = new Map<string, (event: any) => void>();
  const calls: string[] = [];
  const notifications: Shown[] = [];
  /** Every showNotification call, closed ones included. */
  const shown: Shown[] = [];
  const windows: FakeWindow[] = [];
  const opened: string[] = [];
  const self: any = {
    location: { origin: ORIGIN },
    navigator: { userAgent },
    registration: {
      scope: `${ORIGIN}/`,
      unregister: async () => void calls.push('unregister'),
      showNotification: async (title: string, options: Record<string, unknown> = {}) => {
        const notification: Shown = {
          ...options,
          title,
          close: () => {
            const at = notifications.indexOf(notification);
            if (at >= 0) notifications.splice(at, 1);
          },
        };
        const same = notifications.findIndex((n) => options.tag && n.tag === options.tag);
        if (same >= 0) notifications.splice(same, 1);
        notifications.push(notification);
        shown.push(notification);
      },
      getNotifications: async ({ tag }: { tag?: string } = {}) =>
        notifications.filter((n) => tag === undefined || n.tag === tag),
    },
    skipWaiting: () => void calls.push('skipWaiting'),
    clients: {
      claim: () => void calls.push('claim'),
      matchAll: async () => [...windows],
      openWindow: async (url: string) => void opened.push(url),
    },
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
    Response,
    Headers,
    // Only V8 has the break iterator by which flutter.js knows Chromium.
    Intl: {
      Segmenter: Intl.Segmenter,
      ...(userAgent === CHROME && { v8BreakIterator: class {} }),
    },
    TextEncoder,
    Uint8Array,
    crypto,
    btoa,
    MessageChannel,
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

  /** A push with [payload] as its JSON; a string is sent as it is. */
  const push = (payload: unknown) =>
    dispatch('push', {
      data:
        payload === null
          ? null
          : {
              json: () =>
                typeof payload === 'string' ? JSON.parse(payload) : structuredClone(payload),
            },
    });

  const click = (notification: Shown) => dispatch('notificationclick', { notification });

  /** Fires (once) every timer set for `ms`. */
  async function fire(ms: number) {
    for (const timer of timers.filter((t) => t.ms === ms)) {
      timers[timers.indexOf(timer)] = { fn: () => {}, ms: 0, args: [] };
      await timer.fn(...timer.args);
    }
  }

  const evaluate = (expression: string) => vm.runInContext(expression, context);

  return {
    stores,
    fetched,
    timers,
    calls,
    notifications,
    shown,
    windows,
    opened,
    dispatch,
    request,
    push,
    click,
    fire,
    evaluate,
  };
}

const files = (url: string) => {
  const name = new URL(url).pathname.slice(1);
  return reply(BUNDLE.includes(name) ? bytesOf(name) : `network /${name}`);
};
const shellPage = (body = 'shell') => reply(body, {}, 'text/html; charset=utf-8');

/** Answers every file of the bundle (the page as a page) and nothing else. */
function server(over: Record<string, Reply | Error> = {}) {
  return (url: string): Reply | Error => {
    const pathname = new URL(url).pathname;
    if (pathname in over) return over[pathname]!;
    if (pathname === '/index.html') return shellPage(bytesOf('index.html'));
    if (pathname === '/chat') return shellPage('the page from the network');
    return files(url);
  };
}

// ---- tests ------------------------------------------------------------------

describe('the generated worker', () => {
  it('lists the static files of the build, with the page first, and the fonts to load on demand', () => {
    expect(listing.precache[0]).toBe('index.html');
    expect(listing.precache).toContain('main.dart.js');
    expect(listing.engine.chromium).toContain('canvaskit/chromium/canvaskit.wasm');
    expect(listing.engine.other).toContain('canvaskit/canvaskit.wasm');
    expect(listing.precache).toContain('assets/AssetManifest.bin.json');
    expect(listing.precache).toContain('icons/Icon-192.png');
    // The engine's own font is there before the first text is drawn.
    expect(listing.precache).toContain('fonts/roboto/v30/a.woff2');
    expect(listing.lazy).toEqual(['fonts/notosanstc/v39/b.woff2']);
  });

  it('leaves out what the build does not use', () => {
    const all = [...listing.precache, ...listing.lazy, ...Object.values(listing.engine).flat()];
    expect(all).not.toContain('canvaskit/skwasm.wasm');
    expect(all).not.toContain('canvaskit/canvaskit.js.symbols');
    expect(all).not.toContain('fonts/LICENSE.txt');
    expect(all).not.toContain('sw.js');
    // The frame for agent HTML has headers of its own from the server.
    expect(all).not.toContain('sandbox.html');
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
      expect({ ...next.manifest, hashes: listing.hashes }).toEqual(listing);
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
    await s.push({ title: 'x', tag: 'test', target: {} });
    expect(s.fetched).toEqual([]);
    expect(s.shown).toEqual([]);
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
    const listed = [...listing.precache, ...listing.engine.chromium!];
    expect(s.fetched.sort()).toEqual(listed.map((name) => `${ORIGIN}/${name}`).sort());
    expect(s.stores.get(`pirc-shell-${build}`)!.items.size).toBe(listed.length);
  });

  it('stores only the CanvasKit its browser uses', async () => {
    for (const [agent, used, unused] of [
      [CHROME, 'canvaskit/chromium/canvaskit.wasm', 'canvaskit/canvaskit.wasm'],
      [FIREFOX, 'canvaskit/canvaskit.wasm', 'canvaskit/chromium/canvaskit.wasm'],
    ] as const) {
      const s = scope(source, server(), agent);
      await s.dispatch('install');
      expect(s.fetched).toContain(`${ORIGIN}/${used}`);
      expect(s.fetched).not.toContain(`${ORIGIN}/${unused}`);
    }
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

  it("does not keep a file of another build, or a page in a file's place", async () => {
    for (const bad of [
      reply('main.dart.js two'),
      reply(bytesOf('main.dart.js'), {}, 'text/html'),
    ]) {
      const s = scope(source, server({ '/main.dart.js': bad }));
      expect(await refusal(s.dispatch('install'))).toContain('main.dart.js');
    }
  });

  it('drops the caches of earlier builds and of the old client, and keeps its own', async () => {
    const s = scope(source, server());
    await s.dispatch('install');
    for (const name of ['pirc-shell-0000', 'relay-static-v1', 'relay-shell-v1', 'unrelated'])
      s.stores.set(name, new FakeCache());
    await s.dispatch('activate');
    expect([...s.stores.keys()].sort()).toEqual([`pirc-shell-${build}`, 'unrelated']);
  });

  it('keeps the font slices an earlier build stored', async () => {
    const s = scope(source, server());
    const earlier = new FakeCache();
    const slice = bytesOf('fonts/notosanstc/v39/b.woff2');
    await earlier.put(`${ORIGIN}/fonts/notosanstc/v39/b.woff2`, reply(slice));
    await earlier.put(`${ORIGIN}/fonts/notosanstc/v38/gone.woff2`, reply('old'));
    s.stores.set('pirc-shell-earlier', earlier);
    await s.dispatch('install');
    const kept = s.stores.get(`pirc-shell-${build}`)!;
    expect((await kept.match(`${ORIGIN}/fonts/notosanstc/v39/b.woff2`))?.body).toBe(slice);
    expect(await kept.match(`${ORIGIN}/fonts/notosanstc/v38/gone.woff2`)).toBeUndefined();
  });

  it('does not carry over a slice that is not the file of this build', async () => {
    for (const bad of [reply('<html>sign in</html>', {}, 'text/html'), reply('other bytes')]) {
      const s = scope(source, server());
      const earlier = new FakeCache();
      await earlier.put(`${ORIGIN}/fonts/notosanstc/v39/b.woff2`, bad);
      s.stores.set('pirc-shell-earlier', earlier);
      await s.dispatch('install');
      const kept = s.stores.get(`pirc-shell-${build}`)!;
      expect(await kept.match(`${ORIGIN}/fonts/notosanstc/v39/b.woff2`)).toBeUndefined();
    }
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
    expect((await answered)!.body).toBe(bytesOf('main.dart.js'));
    expect(s.fetched).toEqual([]);
  });

  it('stores the slices a page says it already loaded, and nothing else', async () => {
    const s = await installed();
    await s.dispatch('message', {
      data: { type: 'pirc:keep', paths: ['fonts/notosanstc/v39/b.woff2', 'api/me'] },
    });
    expect(s.fetched).toEqual([`${ORIGIN}/fonts/notosanstc/v39/b.woff2`]);
    const cache = s.stores.get(`pirc-shell-${build}`)!;
    expect((await cache.match(`${ORIGIN}/fonts/notosanstc/v39/b.woff2`))!.body).toBe(
      bytesOf('fonts/notosanstc/v39/b.woff2'),
    );
  });

  it('answers with a slice it has no room to store', async () => {
    const s = await installed();
    s.stores.get(`pirc-shell-${build}`)!.put = async () => {
      throw new Error('QuotaExceededError');
    };
    const { answered } = await s.dispatch('fetch', {
      request: s.request('/fonts/notosanstc/v39/b.woff2'),
    });
    expect((await answered)!.body).toBe(bytesOf('fonts/notosanstc/v39/b.woff2'));
  });

  it('has the hash of every file it may store later', () => {
    const later = [...listing.lazy, ...Object.values(listing.engine).flat()];
    for (const name of later)
      expect(Object.keys(describeWorker(source).manifest.hashes!)).toContain(name);
  });

  it('answers with, and does not store, what is no file of this build', async () => {
    const slice = 'fonts/notosanstc/v39/b.woff2';
    for (const bad of [
      reply(bytesOf(slice), {}, 'text/html'),
      reply('<html>sign in</html>', {}, 'text/html'),
      reply(`${slice} two`),
    ]) {
      const s = scope(source, server({ [`/${slice}`]: bad }));
      await s.dispatch('install');
      const cache = s.stores.get(`pirc-shell-${build}`)!;
      await s.dispatch('message', { data: { type: 'pirc:keep', paths: [slice] } });
      expect(await cache.match(`${ORIGIN}/${slice}`)).toBeUndefined();
      const { answered } = await s.dispatch('fetch', { request: s.request(`/${slice}`) });
      expect((await answered)!.body).toBe(bad.body);
      expect(await cache.match(`${ORIGIN}/${slice}`)).toBeUndefined();
    }
  });

  it('stores a font slice the first time it is asked for, then serves it', async () => {
    const s = await installed();
    const first = await s.dispatch('fetch', {
      request: s.request('/fonts/notosanstc/v39/b.woff2'),
    });
    expect((await first.answered)!.body).toBe(bytesOf('fonts/notosanstc/v39/b.woff2'));
    expect(s.fetched).toEqual([`${ORIGIN}/fonts/notosanstc/v39/b.woff2`]);
    const second = await s.dispatch('fetch', {
      request: s.request('/fonts/notosanstc/v39/b.woff2'),
    });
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

  it('never answers the frame page, online or offline', async () => {
    const s = await installed();
    const offline = scope(source, () => new TypeError('Failed to fetch'));
    for (const [name, cache] of s.stores) offline.stores.set(name, cache);
    for (const worker of [s, offline]) {
      for (const request of [
        worker.request('/sandbox.html', { mode: 'navigate' }),
        worker.request('/sandbox.html?x=1', { mode: 'navigate' }),
        worker.request('/sandbox.html'),
      ])
        expect((await worker.dispatch('fetch', { request })).handled).toBe(false);
      expect(worker.fetched).toEqual([]);
    }
  });

  it('opens a page from the network first, and does not store what it got', async () => {
    const s = await installed();
    const { answered } = await s.dispatch('fetch', {
      request: s.request('/chat', { mode: 'navigate' }),
    });
    expect((await answered)!.body).toBe('the page from the network');
    expect(s.fetched).toEqual([`${ORIGIN}/chat`]);
    const cache = s.stores.get(`pirc-shell-${build}`)!;
    expect((await cache.match(`${ORIGIN}/index.html`))!.body).toBe(bytesOf('index.html'));
    expect(await cache.match(`${ORIGIN}/chat`)).toBeUndefined();
  });

  it('opens the page of its own build while a newer one is being published', async () => {
    const newer = shellPage('<script src="flutter_bootstrap.js"></script> two');
    const s = scope(source, server({ '/chat': newer }));
    await s.dispatch('install');
    const { answered } = await s.dispatch('fetch', {
      request: s.request('/chat', { mode: 'navigate' }),
    });
    expect((await answered)!.body).toBe(bytesOf('index.html'));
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
    expect((await answered)!.body).toBe(bytesOf('index.html'));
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
    expect((await answered)!.body).toBe(bytesOf('index.html'));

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

// ---- Web Push ---------------------------------------------------------------

const hex = (text: string) => Buffer.from(text).toString('hex');
const questionTag = (session: string, epoch: string, interaction: string) =>
  `interaction:${hex(session)}:${epoch}:${hex(interaction)}`;

/** A question as the Gateway pushes it. */
function question(over: Record<string, unknown> = {}) {
  return {
    title: 'Fix the build is waiting for you',
    body: 'It needs your answer to go on.',
    tag: questionTag('s1', '3', 'q1'),
    target: { sessionId: 's1' },
    at: 1766400000000,
    category: 'needs_you',
    lockScreen: 'title',
    kind: 'interaction_created',
    sessionId: 's1',
    interactionId: 'q1',
    interactionEpoch: '3',
    sessionName: 'Fix the build',
    ...over,
  };
}
const answered = (over: Record<string, unknown> = {}) =>
  question({ title: '', body: '', kind: 'interaction_answered', ...over });
const refresh = () => ({
  title: '',
  body: '',
  tag: 'session:s1',
  target: { sessionId: 's1' },
  at: 1,
  kind: 'interaction_refresh',
  sessionId: 's1',
});
const potReply = (over: Record<string, unknown> = {}) => ({
  title: 'Butler replied',
  body: 'Open the thread to read it.',
  tag: 'thread:t1',
  target: { potId: 'p1', threadId: 't1' },
  at: 2,
  category: 'done',
  text: { key: 'potReplied', args: { pot: 'Butler' } },
  ...over,
});

const chinese = { data: { type: 'pirc:language', language: 'zh-TW' } };
/** A window that is visible and shows nothing about any session. */
const elsewhere = () => appWindow('/chat', { focused: false });

describe('a push', () => {
  it('shows a question under its exact tag, in English as sent', async () => {
    const s = scope(source, server());
    await s.push(question());
    expect(s.notifications).toHaveLength(1);
    const [shown] = s.notifications;
    expect(shown!.title).toBe('Fix the build is waiting for you');
    expect(shown!.body).toBe('It needs your answer to go on.');
    expect(shown!.tag).toBe(questionTag('s1', '3', 'q1'));
    expect(shown!.silent).toBe(false);
    expect(shown!.renotify).toBe(true);
    expect(shown!.timestamp).toBe(1766400000000);
    expect(shown!.icon).toBe(`${ORIGIN}/icons/Icon-192.png`);
    expect(shown!.data).toEqual({
      open: { type: 'question', sessionId: 's1', interactionId: 'q1', epoch: '3' },
    });
    expect(s.fetched).toEqual([]);
  });

  it('shows a pot target and a schedule target', async () => {
    const s = scope(source, server());
    await s.push(potReply());
    await s.push({
      title: 'Nightly was missed',
      body: 'Allow it to run it now, or dismiss it.',
      tag: 'run:r1',
      target: { schedules: true, scheduleId: 'c1', runId: 'r1' },
      at: 3,
    });
    expect(s.notifications.map((n) => [n.title, n.data.open])).toEqual([
      ['Butler replied', { type: 'thread', potId: 'p1', threadId: 't1' }],
      ['Nightly was missed', { type: 'run', scheduleId: 'c1', runId: 'r1', action: 'view' }],
    ]);
  });

  it('is shown without sound during quiet hours', async () => {
    const s = scope(source, server());
    await s.push(potReply({ silent: true, lockScreen: 'hidden' }));
    expect(s.notifications[0]!.silent).toBe(true);
    expect(s.notifications[0]!.renotify).toBe(false);
  });

  it('is worded in Traditional Chinese once the page said so, and remembers it', async () => {
    const s = scope(source, server());
    await s.dispatch('message', chinese);
    await s.push(question({ sessionName: 'New session' }));
    await s.push(potReply());
    await s.push({
      title: 'Event reminder: Review',
      body: 'This event starts at 2026-12-22 09:00 (Asia/Taipei).',
      tag: 'calendar:e1',
      target: { calendar: true, eventId: 'e1' },
      text: {
        key: 'calendarStarts',
        args: { event: 'Review', when: '2026-12-22 09:00', timezone: 'Asia/Taipei' },
      },
    });
    await s.push({
      title: '2 new updates',
      body: 'a, b',
      tag: 'summary',
      target: { activity: true, summary: { count: 2 } },
    });
    await s.push({
      title: '80% of the space for files is used',
      body: 'Nothing is removed by itself. Delete files you no longer need, or allow more space.',
      tag: 'chat-files',
      target: { files: true },
      text: { key: 'filesNearly', args: { percent: '80%' } },
    });
    await s.push({
      title: 'pirc notifications work',
      body: 'Scheduled runs and anything waiting for you will show up here.',
      tag: 'test',
      target: { schedules: true },
    });
    expect(s.notifications.map((n) => [n.title, n.body])).toEqual([
      ['新對話 正在等你回覆', '需要你的回答才能繼續。'],
      ['Butler 回覆了', '開啟對話閱讀。'],
      ['事件提醒：Review', '這個事件將於 2026-12-22 09:00 開始（Asia/Taipei）。'],
      ['2 則新動態', 'a, b'],
      ['檔案空間已使用 80%', '不會自動移除任何檔案。請刪除不再需要的檔案，或調高上限。'],
      ['pirc 通知正常運作', '排程執行和等你處理的事都會顯示在這裡。'],
    ]);

    // The browser stopped the worker and started it again: only the caches stay.
    const later = scope(source, server());
    for (const [name, cache] of s.stores) later.stores.set(name, cache);
    await later.push(potReply());
    expect(later.notifications[0]!.title).toBe('Butler 回覆了');
    await later.dispatch('message', { data: { type: 'pirc:language', language: 'en' } });
    await later.push(potReply({ tag: 'thread:t2' }));
    expect(later.notifications[1]!.title).toBe('Butler replied');
  });

  it('words a confirmation by its key and the digest title by title', async () => {
    const s = scope(source, server());
    await s.dispatch('message', chinese);
    await s.push(
      question({
        body: 'Change the schedule “CI”?',
        text: { key: 'confirmScheduleChange', args: { schedule: 'CI' } },
      }),
    );
    const digest = (items: unknown[], tag = 'summary') => ({
      title: '3 new updates',
      body: 'As sent',
      tag,
      target: { activity: true, summary: { count: 3 } },
      text: { key: 'summary', args: { count: '3', more: '1' }, items },
    });
    await s.push(
      digest([
        { key: 'potReplied', args: { pot: 'Butler' } },
        { key: 'scheduleWaiting', args: { schedule: 'New session' } },
        { key: 'asSent', args: { title: 'A pot noticed something' } },
      ]),
    );
    expect(s.notifications.map((n) => n.body)).toEqual([
      '要變更排程「CI」嗎？',
      'Butler 回覆了 · 新對話 正在等你回覆 · 有個 pot 注意到一件事 …',
    ]);
    // A title without words leaves the list as sent (in the same notification).
    await s.push(digest([{ key: 'later', args: {} }]));
    expect(s.notifications.map((n) => n.body)).toEqual(['要變更排程「CI」嗎？', 'As sent']);
  });

  it('keeps the English words for a key or an argument it does not have', async () => {
    const s = scope(source, server());
    await s.dispatch('message', chinese);
    for (const [tag, text] of [
      ['1', { key: 'potDidSomethingNew', args: { pot: 'Butler' } }],
      ['2', { key: 'potReplied', args: {} }],
      ['3', { key: 'toString', args: {} }],
      ['4', { key: 'potReplied', args: { pot: { nested: true } } }],
    ] as const)
      await s.push({ title: 'As sent', body: 'Also as sent', tag, target: {}, text });
    expect(s.notifications.map((n) => `${n.title}/${n.body}`)).toEqual(
      Array(4).fill('As sent/Also as sent'),
    );
  });

  it('keeps its language when a message holds another value', async () => {
    const s = scope(source, server());
    await s.dispatch('message', chinese);
    for (const language of [undefined, 'fr', 7, { zh: true }])
      await s.dispatch('message', { data: { type: 'pirc:language', language } });
    await s.push(potReply());
    expect(s.notifications[0]!.title).toBe('Butler 回覆了');
  });
});

describe('an answer and a refresh', () => {
  it('closes the question that was answered elsewhere, and no other', async () => {
    const s = scope(source, server());
    s.windows.push(elsewhere());
    await s.push(question());
    await s.push(
      question({ tag: questionTag('s1', '3', 'q2'), interactionId: 'q2', title: 'Another' }),
    );
    await s.push(answered());
    expect(s.notifications.map((n) => n.title)).toEqual(['Another']);
  });

  it('does not ask a question that was answered before its push arrived', async () => {
    const s = scope(source, server());
    s.windows.push(elsewhere());
    await s.push(answered());
    await s.push(question());
    expect(s.shown).toEqual([]);
    // Another epoch of the same question is another question.
    await s.push(question({ tag: questionTag('s1', '4', 'q1'), interactionEpoch: '4' }));
    expect(s.notifications).toHaveLength(1);
  });

  it('handles an answer that arrives while its question is being shown', async () => {
    const s = scope(source, server());
    s.windows.push(elsewhere());
    await Promise.all([s.push(question()), s.push(answered())]);
    expect(s.notifications).toEqual([]);
  });

  it('shows nothing for a refresh, and leaves the questions on screen', async () => {
    const s = scope(source, server());
    await s.push(question());
    await s.push(refresh());
    expect(s.shown).toHaveLength(1);
    expect(s.notifications).toHaveLength(1);
  });

  it('remembers IDs and times only, at most 500 answers of the last two days', async () => {
    const s = scope(source, server());
    s.windows.push(elsewhere());
    await s.dispatch('message', chinese);
    await s.push(question());
    await s.push(answered());
    const memory = s.stores.get('pirc-push-v1')!;
    for (const [url, response] of memory.items)
      expect(`${url} ${await (response as unknown as Response).clone().text()}`).toMatch(
        /^https:\/\/app\.test\/__pirc_push__\/(language zh-TW|answered\/interaction\/[0-9a-f]+\/\d+\/[0-9a-f]+ \d+)$/,
      );

    const prefix = `${ORIGIN}/__pirc_push__/answered/`;
    const old = `${prefix}interaction/00/0/00`;
    const stored = (body: string) => new Response(body) as unknown as Reply;
    memory.items.set(old, stored('1'));
    for (let i = 0; i < 520; i++)
      memory.items.set(`${prefix}fill/${i}`, stored(String(Date.now() - 1000 - i)));
    await s.push(answered({ interactionId: 'q9', tag: questionTag('s1', '3', 'q9') }));
    expect([...memory.items.keys()].filter((key) => key.startsWith(prefix))).toHaveLength(500);
    expect(memory.items.has(old)).toBe(false);
    // The answer just given is among those kept, and so is the language.
    expect(memory.items.has(`${prefix}interaction/${hex('s1')}/3/${hex('q9')}`)).toBe(true);
    expect(memory.items.has(`${ORIGIN}/__pirc_push__/language`)).toBe(true);
  });

  it('keeps what it remembers across a new build', async () => {
    const s = scope(source, server());
    await s.dispatch('message', chinese);
    await s.dispatch('activate');
    expect(s.stores.has('pirc-push-v1')).toBe(true);
  });
});

describe('a push that shows nothing', () => {
  it('leaves a silent notification for a moment when no window is visible', async () => {
    for (const payload of [answered(), refresh(), null, 'not JSON']) {
      const s = scope(source, server());
      s.windows.push(appWindow('/chat', { visibilityState: 'hidden', focused: false }));
      await s.push(payload);
      expect(s.notifications.map((n) => [n.title, n.tag, n.silent])).toEqual([
        ['pirc', 'pirc:background', true],
      ]);
      // It is still there when the push is handled, which is when Chrome looks.
      await s.fire(2000);
      expect(s.notifications).toEqual([]);
    }
  });

  it('does not while a window is visible, or a notification is on screen', async () => {
    const visible = scope(source, server());
    visible.windows.push(elsewhere());
    await visible.push(answered());
    expect(visible.shown).toEqual([]);

    const busy = scope(source, server());
    await busy.push(potReply());
    await busy.push(refresh());
    expect(busy.shown).toHaveLength(1);
  });
});

describe('a push that shows nothing, in WebKit', () => {
  const quiet = (s: ReturnType<typeof scope>) => s.shown.filter((n) => n.tag === 'pirc:background');

  /** A push that must take its quiet notification away before it is done. */
  async function handled(s: ReturnType<typeof scope>, payload: unknown) {
    const pushed = s.push(payload);
    let done = false;
    void pushed.then(() => (done = true));
    while (!s.timers.some((t) => t.ms === 2000))
      await new Promise((resolve) => setImmediate(resolve));
    // The worker may be stopped once the push is handled.
    expect(done).toBe(false);
    await s.fire(2000);
    await pushed;
  }

  for (const [name, agent] of [
    ['Safari', SAFARI],
    ['a Home Screen app', HOME_SCREEN],
  ] as const)
    it(`still shows a notification and takes it away, in ${name}`, async () => {
      for (const window of [null, appWindow('/chat')]) {
        for (const payload of [answered(), refresh(), null, 'not JSON']) {
          const s = scope(source, server(), agent);
          if (window) s.windows.push(window);
          await handled(s, payload);
          expect(quiet(s).map((n) => [n.title, n.body, n.silent])).toEqual([
            ['pirc', 'Nothing new to show.', true],
          ]);
          expect(s.notifications).toEqual([]);
        }
      }
    });

  it('does so for the session on screen and a question answered before', async () => {
    const onScreen = scope(source, server(), SAFARI);
    onScreen.windows.push(appWindow('/work?open=s1'));
    await handled(onScreen, question());
    expect(onScreen.shown.map((n) => n.tag)).toEqual(['pirc:background']);

    const late = scope(source, server(), SAFARI);
    await late.dispatch('message', chinese);
    await handled(late, answered());
    await handled(late, question());
    expect(quiet(late).map((n) => n.body)).toEqual(['沒有新內容。', '沒有新內容。']);
  });

  it('shows the quiet one when showing the real one fails', async () => {
    const s = scope(source, server(), SAFARI);
    s.evaluate(`(() => {
      const real = self.registration.showNotification;
      self.registration.showNotification = (title, options) =>
        options.tag === 'pirc:background' ? real(title, options) : Promise.reject(new Error('no'));
    })()`);
    const failed = s.push(question()).then(
      () => 'handled',
      (error: Error) => error.message,
    );
    while (!s.timers.some((t) => t.ms === 2000))
      await new Promise((resolve) => setImmediate(resolve));
    await s.fire(2000);
    expect(await failed).toBe('no');
    expect(quiet(s)).toHaveLength(1);
  });

  it('adds nothing to a push that shows its notification', async () => {
    const s = scope(source, server(), SAFARI);
    await s.push(question());
    await s.push(potReply());
    expect(s.shown).toHaveLength(2);
    expect(quiet(s)).toEqual([]);
  });

  it('leaves other engines as they were', async () => {
    for (const agent of [CHROME, FIREFOX]) {
      const s = scope(source, server(), agent);
      s.windows.push(elsewhere());
      await s.push(answered());
      await s.push(refresh());
      expect(s.shown).toEqual([]);
    }
  });
});

describe('the session on screen', () => {
  /** Whether a push for session s1 is held back while `window` is open. */
  async function heldBack(window: FakeWindow, payload: unknown = question()) {
    const s = scope(source, server());
    s.windows.push(window);
    await s.push(payload);
    return s.shown.every((n) => n.tag === 'pirc:background');
  }

  it('is not notified about, by the page the window says it shows', async () => {
    expect(await heldBack(appWindow('/work?open=s1'))).toBe(true);
    expect(await heldBack(appWindow('/work?open=s1&side=panel%3Afiles'))).toBe(true);
    expect(await heldBack(appWindow('/notification?session=s1&interaction=q0&epoch=1'))).toBe(true);
    // A run of a schedule that waits for an answer names its session too.
    const run = {
      title: 'Nightly is waiting for you',
      tag: 'session:s1',
      target: { sessionId: 's1' },
    };
    expect(await heldBack(appWindow('/work?open=s1'), run)).toBe(true);
  });

  it('is notified about when the user is not looking at it', async () => {
    for (const window of [
      appWindow('/work?open=s2'),
      appWindow('/work'),
      appWindow('/chat?open=s1'),
      appWindow('/work?open=s1', { focused: false }),
      appWindow('/work?open=s1', { visibilityState: 'hidden' }),
      // The window's address alone says nothing about the app's page.
      appWindow('', { url: `${ORIGIN}/#/work?open=s1` }),
    ])
      expect(await heldBack(window)).toBe(false);
  });

  it('is notified about when the window does not answer', async () => {
    const s = scope(source, server());
    s.windows.push(appWindow(null));
    const pushed = s.push(question());
    while (!s.timers.some((t) => t.ms === 1000))
      await new Promise((resolve) => setImmediate(resolve));
    await s.fire(1000);
    await pushed;
    expect(s.notifications).toHaveLength(1);
  });
});

describe('a click', () => {
  async function clicked(windows: FakeWindow[], payload: unknown = question()) {
    const s = scope(source, server());
    await s.push(payload);
    s.windows.push(...windows);
    await s.click(s.notifications[0]!);
    expect(s.notifications).toEqual([]);
    return s;
  }
  const target = { type: 'question', sessionId: 's1', interactionId: 'q1', epoch: '3' };

  it('focuses an open window and posts it the target', async () => {
    const hidden = appWindow('/chat', { focused: false, visibilityState: 'hidden' });
    const front = appWindow('/chat');
    const s = await clicked([hidden, front]);
    expect(front.focusCalls).toBe(1);
    expect(front.posted).toEqual([{ type: 'pirc:open', target: JSON.stringify(target) }]);
    expect(hidden.posted).toEqual([]);
    expect(s.opened).toEqual([]);
  });

  it('posts the target even when the browser does not let it focus', async () => {
    const window = appWindow('/chat', { focused: false, focusFails: true });
    await clicked([window]);
    expect(window.posted).toHaveLength(1);
  });

  it('opens a window at the location when there is none to use', async () => {
    const others = [
      // The two approval pages, a frame and an address the worker never handles.
      appWindow('/', { url: `${ORIGIN}/?pair=abc` }),
      appWindow('/', { url: `${ORIGIN}/?nativeManagement=abc` }),
      appWindow('/', { frameType: 'nested' }),
      appWindow(null, { url: `${ORIGIN}/api/export` }),
    ];
    for (const windows of [[], others]) {
      const s = await clicked(windows);
      expect(s.opened).toEqual([`${ORIGIN}/#/notification?session=s1&interaction=q1&epoch=3`]);
    }
    expect(others.flatMap((w) => w.posted)).toEqual([]);
  });

  it('only opens the app for a target it does not know', async () => {
    const unknown = { title: 'Something', tag: 'new', target: { url: 'https://elsewhere.test/' } };
    const window = appWindow('/chat', { focused: false });
    const s = await clicked([window], unknown);
    expect(window.focusCalls).toBe(1);
    expect(window.posted).toEqual([]);
    expect(s.opened).toEqual([]);
    expect((await clicked([], unknown)).opened).toEqual([`${ORIGIN}/`]);
  });

  it("only ever opens the app's own pages, whatever a notification holds", async () => {
    for (const data of [
      undefined,
      null,
      'https://elsewhere.test/',
      { open: 'https://elsewhere.test/' },
      { open: { type: 'session', sessionId: '//elsewhere.test/?a=1#b' } },
      { open: { type: '../..', location: 'https://elsewhere.test/' } },
      { open: { type: 'session', sessionId: '\ud800' } },
    ]) {
      const s = scope(source, server());
      await s.click({ title: 'x', data, close: () => {} });
      expect(s.opened).toHaveLength(1);
      const opened = new URL(s.opened[0]!);
      expect(`${opened.origin}${opened.pathname}${opened.search}`).toBe(`${ORIGIN}/`);
    }
  });
});

describe('a malformed payload', () => {
  it('does not throw', async () => {
    for (const payload of [
      null,
      'not JSON',
      '7',
      '"text"',
      '[1,2]',
      {},
      { title: 7, tag: 3, target: 'x', at: 'now' },
      { title: 'x', tag: 'x', target: null, text: { key: { toString: 1 }, args: 'no' } },
      { title: 'x', tag: 'x', at: 1e300, target: { sessionId: ['s1'] } },
      { title: 'x', target: { summary: null }, tag: 'summary' },
      question({ sessionId: { toString: 1 } }),
      question({ interactionEpoch: { toString: 1 } }),
      question({ sessionId: 'x'.repeat(600) }),
      { ...answered(), tag: 'thread:t1' },
    ]) {
      const s = scope(source, server());
      await s.dispatch('message', chinese);
      await s.push(payload);
      for (const shown of s.notifications)
        expect(shown.data?.open?.type === 'question').toBe(false);
    }
  });

  it('does not show a question whose tag disagrees with its IDs', async () => {
    const s = scope(source, server());
    await s.push(question({ tag: 'interaction:00:3:00' }));
    expect(s.notifications.map((n) => n.tag)).toEqual(['pirc:background']);
  });
});

describe('the table shared with the app and the Android app', () => {
  const table = JSON.parse(
    readFileSync(path.join(repo, 'fixtures/push-targets/targets.json'), 'utf8'),
  ) as { cases: { name: string; push: unknown; open: unknown; location: string | null }[] };

  it('is not empty', () => expect(table.cases.length).toBeGreaterThan(10));

  for (const entry of table.cases)
    it(`opens ${entry.name}`, async () => {
      const s = scope(source, server());
      await s.push(entry.push);
      const [notification] = s.notifications;
      expect(notification!.data.open).toEqual(entry.open);
      await s.click(notification!);
      expect(s.opened).toEqual([
        entry.location === null ? `${ORIGIN}/` : `${ORIGIN}/#${entry.location}`,
      ]);
    });
});

describe('the Traditional Chinese words', () => {
  const read = (file: string) => readFileSync(path.join(repo, file), 'utf8');
  // Every `pub const` of the Gateway's push words: the keys of `text` (one
  // word) and the fixed titles and bodies (sentences).
  const gateway = read('crates/pirc-gateway/src/push/text.rs');
  const constants = [...gateway.matchAll(/pub const \w+: &str =\s*"([^"]*)";/g)].map((m) => m[1]!);
  const keys = constants.filter((value) => /^\w+$/.test(value));
  const fixed = constants.filter((value) => !/^\w+$/.test(value));
  const strings = (folder: string) =>
    new Map(
      [
        ...read(`apps/app/android/app/src/main/res/${folder}/strings.xml`).matchAll(
          /<string name="(\w+)">([^<]*)<\/string>/g,
        ),
      ].map((m) => [m[1]!, m[2]!.replaceAll("\\'", "'")]),
    );
  const english = strings('values');
  const android = strings('values-zh-rTW');
  const table = <T>(name: string) => scope(source, server()).evaluate(name) as T;

  it('has every key of the Gateway, and no other', () => {
    expect(constants.length).toBe(gateway.match(/pub const /g)!.length);
    expect(keys.length).toBeGreaterThan(10);
    expect(Object.keys(table<object>('ZH_WORDS')).sort()).toEqual([...keys].sort());
  });

  it('words each key as the Android app does', () => {
    const resource = (template: string) =>
      template
        .replace(/\{(pot|schedule|event|when|percent)\}/g, '%1$$s')
        .replace('{timezone}', '%2$$s');
    const words = table<Record<string, { title?: string; body?: string }>>('ZH_WORDS');
    for (const [key, entry] of Object.entries(words)) {
      // The digest's title is a plural; a title as sent has no words.
      if (key === 'summary' || key === 'asSent') continue;
      const name = key.replace(/[A-Z]/g, (c) => `_${c.toLowerCase()}`);
      if (key.startsWith('confirm')) {
        expect(entry.title).toBeUndefined();
        expect(resource(entry.body!)).toBe(android.get(`push_${name}_body`)!);
        continue;
      }
      const calendar = key.startsWith('calendar');
      expect(resource(entry.title!)).toBe(
        android.get(calendar ? 'push_calendar_title' : `push_${name}_title`)!,
      );
      if (calendar) expect(resource(entry.body!)).toBe(android.get(`push_${name}_body`)!);
      else expect(entry.body).toBeUndefined();
    }
  });

  it('words each fixed sentence of the Gateway and the agent as the Android app does', () => {
    const protocol = read('crates/pirc-protocol/src/lib.rs');
    const approvals = ['AUTO_MODE_APPROVAL_TITLE', 'READ_ONLY_APPROVAL_TITLE'].map(
      (name) => new RegExp(`${name}: &str =\\s*"([^"]*)"`).exec(protocol)![1]!,
    );
    const words = table<Record<string, string>>('ZH_FIXED');
    expect(Object.keys(words).sort()).toEqual([...fixed, ...approvals].sort());
    for (const [sentence, translation] of Object.entries(words)) {
      const name = [...english].find(([, value]) => value === sentence)?.[0];
      expect(name).toBeDefined();
      expect(translation).toBe(android.get(name!)!);
    }
    expect(table<string>('ZH_WAITING')).toBe(
      android.get('notification_waiting_title')!.replace('%1$s', '{name}'),
    );
    expect(table<string>("ZH_UNTITLED['New session']")).toBe(android.get('session_untitled')!);
    expect(read('apps/app/android/app/src/main/res/values-zh-rTW/strings.xml')).toContain(
      `<item quantity="other">${table<string>('ZH_WORDS.summary.title').replace('{count}', '%d')}</item>`,
    );
  });
});
