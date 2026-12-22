// The app shell's service worker (plans/client.md, "Service worker").
//
// It keeps the static files of one build (the page, the bootstrap, the engine,
// the app, its assets) in a cache named after the build, so the app opens with
// no network or a bad one, and then paints from what the app itself saved
// (lib/src/cache). That is all it does:
//
//   - It never sees API calls, event sockets, pairing or sign-in: only a GET of
//     this origin for a file listed in the build's manifest, or a page
//     navigation, is answered here; every other request goes to the network as
//     if no worker existed.
//   - A page navigation goes to the network first (so the proxy in front of the
//     Gateway can still send a signed-out user to its login page); only when
//     the network fails or is too slow is the cached page served. A redirect or
//     an error page is never stored.
//   - A new build installs next to the old one and never takes over by itself:
//     it waits until the old build's pages are closed, or until the user presses
//     Reload, which sends the message below and then reloads the page (no
//     clients.claim). So a page starts from the files of one build.
//
// tool/generate_web_sw.py replaces the two placeholders below when the bundle
// is built; the build id differs for every build, so the browser sees a new
// worker file. Without them (flutter run) the worker does nothing and
// unregisters itself.
'use strict';

const BUILD = '__PIRC_BUILD__';
const MANIFEST = /* PIRC_MANIFEST */ null;

const CACHE_PREFIX = 'pirc-shell-';
const CACHE = CACHE_PREFIX + BUILD;
/** The page that is served for every navigation when the network is not there. */
const SHELL = 'index.html';
/** How long a navigation waits for the network before the cached page is used. */
const NAVIGATION_WAIT_MS = 3000;
/** What the Gateway and the proxy answer themselves: never intercepted. */
const NOT_OURS = ['api/', 'node/', '_pirc_auth'];

const configured = MANIFEST !== null;

const scopeUrl = () => new URL(self.registration.scope);
/** A path of the build, relative to the scope, as a URL. */
const urlOf = (path) => new URL(path, scopeUrl()).href;
/** The path of `url` relative to the scope, or null when it is outside it. */
const relative = (url) => {
  const base = scopeUrl().pathname;
  return url.pathname.startsWith(base) ? url.pathname.slice(base.length) : null;
};

/** A real file of this origin, not a login redirect or an error page. */
const storable = (response) => response.ok && response.type === 'basic' && !response.redirected;

const isPage = (response) =>
  storable(response) && (response.headers.get('content-type') ?? '').includes('text/html');

/** How many files are fetched at once while installing (a browser allows about six per host). */
const PRECACHE_PARALLEL = 6;

async function precache() {
  const cache = await caches.open(CACHE);
  const queue = [...MANIFEST.precache];
  const take = async () => {
    for (let path = queue.shift(); path !== undefined; path = queue.shift()) {
      const response = await fetch(new Request(urlOf(path), { cache: 'reload' }));
      // One bad file (signed out, a deploy in progress) fails the install, and
      // the build already running keeps its cache.
      if (!(path === SHELL ? isPage(response) : storable(response)))
        throw new Error(`not cached: ${path}`);
      await cache.put(urlOf(path), response);
    }
  };
  await Promise.all(Array.from({ length: PRECACHE_PARALLEL }, take));
}

self.addEventListener('install', (event) => {
  if (!configured) return;
  event.waitUntil(precache());
});

self.addEventListener('activate', (event) => {
  if (!configured) {
    event.waitUntil(self.registration.unregister());
    return;
  }
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(
        keys
          .filter(
            // Earlier builds' caches, and the old client's (`relay-*`).
            (key) => (key.startsWith(CACHE_PREFIX) && key !== CACHE) || key.startsWith('relay-'),
          )
          .map((key) => caches.delete(key)),
      ),
    ),
  );
});

// Reload (lib/src/updates/web_reload.dart) asks the build that waits to take
// over. Other open pages keep the code they have loaded; what they still ask for
// (an image, a font, a shader) comes from the new build.
self.addEventListener('message', (event) => {
  if (configured && event.data?.type === 'pirc:take-over') event.waitUntil(self.skipWaiting());
});

/** The cached page, for a start with no network. */
const shell = () => caches.open(CACHE).then((cache) => cache.match(urlOf(SHELL)));

async function navigate(request) {
  const network = fetch(request);
  // A late failure after the cached page was served is not an error to report.
  network.catch(() => undefined);
  let timer;
  const late = new Promise((resolve) => {
    timer = setTimeout(resolve, NAVIGATION_WAIT_MS, null);
  });
  try {
    const first = await Promise.race([network, late]);
    clearTimeout(timer);
    if (first) return first;
    // Slow: use the cached page unless the network answers while we look.
    const cached = await shell();
    return cached ?? (await network);
  } catch (error) {
    clearTimeout(timer);
    const cached = await shell();
    if (cached) return cached;
    throw error;
  }
}

async function file(request, path, lazy) {
  const cache = await caches.open(CACHE);
  const hit = await cache.match(urlOf(path), { ignoreSearch: true });
  if (hit) return hit;
  const response = await fetch(request);
  if (lazy && storable(response)) await cache.put(urlOf(path), response.clone());
  return response;
}

self.addEventListener('fetch', (event) => {
  if (!configured) return;
  const { request } = event;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  const path = relative(url);
  if (path === null || NOT_OURS.some((prefix) => path.startsWith(prefix))) return;
  if (request.mode === 'navigate') {
    event.respondWith(navigate(request));
    return;
  }
  // A range request (media) is the network's business.
  if (request.headers.has('range')) return;
  const own = MANIFEST.precache.includes(path);
  const lazy = MANIFEST.lazy.includes(path);
  if (own || lazy) event.respondWith(file(request, path, lazy));
});
