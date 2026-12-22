/** A smoke test of the production Web bundle in a real browser.
 *
 * It serves an already built `apps/app/build/web` behind the local
 * trusted-proxy adapter, in front of a real pirc-gateway and pirc-node with
 * fresh state, and opens it in headless Chrome. It checks that the app boots
 * signed in with no CSP violation and no request to another origin, that its
 * event sockets connect with the `client=` query, and that the app shell's
 * service worker opens the app with the network off without ever storing an
 * API answer. Negative controls then run the same checks on copies of the
 * bundle with one planted fault each, so a check that cannot fail is noticed.
 *
 * Build the bundle first: `apps/app/tool/build_web.sh`.
 * Skipped (exit 0, or 1 with PIRC_E2E_REQUIRE_BROWSER=1) when no Chrome or
 * Chromium is installed; PIRC_E2E_CHROME names the executable.
 */
import { existsSync } from 'node:fs';
import { createServer } from 'node:http';
import path from 'node:path';
import {
  API_VERSION,
  Results,
  FakeLlm,
  binaries,
  buildCurrent,
  startStack,
  startAdapter,
  startIdleSession,
  makeTempDir,
  removeDir,
  stopAllProcesses,
  coverage,
  until,
  sleep,
  PROXY_SECRET,
} from './lib.mjs';
import { findChrome, launchChrome } from './browser.mjs';
import { BUNDLE_DIR, copyBundle, staticApp } from './web-static.mjs';

/** The whole run takes under a minute; a hang ends here. */
const RUN_LIMIT_MS = 5 * 60 * 1000;
/** How long one start of the app may take on a slow runner. */
const BOOT_MS = 60000;
const POT_NAME = 'Smoke pot';
const TABS = ['Chat', 'Work', 'Activity', 'Calendar'];

const results = new Results('web-bundle');

// ---------------------------------------------------------------------------
// The app in the browser

const BROWSER_ARGS = [
  '--lang=en-US',
  '--accept-lang=en-US',
  '--window-size=1200,900',
  // Nothing leaves the machine; a request to another host is still recorded.
  '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
];

/** One browser with a fresh profile on the bundle in `dir`, behind its own
 * adapter (so its own origin: no storage or worker carries over). */
async function openBundle({ chrome, stack, root, name, dir }) {
  const app = staticApp(dir);
  const opened = { app };
  opened.stop = async () => {
    await opened.browser?.close();
    await opened.adapter?.stop().catch(() => undefined);
  };
  try {
    opened.adapter = await startAdapter({
      gateway: stack.base,
      proxySecret: PROXY_SECRET,
      originOf: 'own',
      fallback: app.handler,
    });
    opened.browser = await launchChrome(chrome, path.join(root, `profile-${name}`), {
      args: BROWSER_ARGS,
    });
    opened.watch = await opened.browser.watch();
    opened.page = await opened.browser.newPage();
  } catch (error) {
    await opened.stop();
    throw error;
  }
  return opened;
}

/** The app paints on a canvas; what it shows is read from Flutter's semantics
 * tree, which a click on the engine's placeholder turns on. */
async function semantics(page) {
  await page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()");
  const { nodes } = await page.send('Accessibility.getFullAXTree');
  return nodes
    .filter((node) => !node.ignored && node.name?.value)
    .map((node) => ({ role: node.role?.value, name: String(node.name.value) }));
}

/** Wait until the semantics tree satisfies `test`. */
async function shown(page, test, what, ms = BOOT_MS) {
  let last = [];
  try {
    return await until(
      async () => {
        last = await semantics(page);
        return test(last) ? last : undefined;
      },
      what,
      ms,
    );
  } catch (error) {
    const names = last.map((node) => `${node.role}: ${node.name}`).slice(0, 40);
    throw new Error(`${error.message}; the page shows ${JSON.stringify(names)}`);
  }
}

/** The signed-in app: the four tabs, and the pot read from the Gateway. */
const signedIn = (nodes) =>
  TABS.every((tab) => nodes.some((node) => node.role === 'tab' && node.name === tab)) &&
  nodes.some((node) => node.name.includes(POT_NAME));

/** Wait for the worker to be active; `'none'` when it does not get there. */
const workerState = (page) =>
  page.evaluate(`Promise.race([
    navigator.serviceWorker.ready.then(async ({ active }) => {
      if (active.state !== 'activated')
        await new Promise((resolve) => active.addEventListener('statechange', resolve));
      return active.state;
    }),
    new Promise((resolve) => setTimeout(resolve, ${BOOT_MS}, 'none')),
  ])`);

// ---------------------------------------------------------------------------
// The checks, each shared with its negative control

/** Chrome's built-in pages and extensions are targets too, not the app's. */
const isApp = (target) => !/^chrome(-extension)?:/.test(target.url);
const ofApp = (entries) => entries.filter((entry) => isApp(entry.target));

const cspViolations = (watch) => ofApp(watch.violations).map((v) => `${v.target.type}: ${v.text}`);

/** Requests and sockets of the app that went to another origin than `origin`. */
function foreignRequests(watch, origin) {
  const own = new URL(origin).host;
  return ofApp([...watch.requests, ...watch.sockets])
    .filter(({ url }) => /^(https?|wss?):/.test(url) && new URL(url).host !== own)
    .map(({ target, url }) => `${target.type}: ${url}`);
}

/** API answers in Cache Storage, and how many entries it holds at all. */
async function cacheStorage(page) {
  const urls = await page.evaluate(`caches.keys().then(async (names) => {
    const found = [];
    for (const name of names) {
      for (const request of await (await caches.open(name)).keys()) found.push(request.url);
    }
    return found;
  })`);
  const paths = urls.map((url) => new URL(url).pathname);
  return { paths, api: paths.filter((p) => /^\/(api|node)\//.test(p)) };
}

/** Cache Storage after a page under the worker has made its API reads (those
 * of `watch.requests` from `before` on), so the worker saw them. */
async function storedBy(page, watch, before) {
  await until(
    () =>
      watch.requests
        .slice(before)
        .some((r) => r.target.type === 'page' && new URL(r.url).pathname === '/api/pots'),
    'the API reads of the controlled page',
    BOOT_MS,
  );
  // Let an answer the worker might keep reach the cache.
  await sleep(1000);
  return {
    controlled: await page.evaluate('navigator.serviceWorker.controller !== null'),
    ...(await cacheStorage(page)),
  };
}

const list = (items) => [...new Set(items)].slice(0, 5).join(' | ');

// ---------------------------------------------------------------------------
// The production bundle

async function checkBundle(context, sessionId) {
  const opened = await openBundle({ ...context, name: 'app', dir: BUNDLE_DIR });
  const { adapter, browser, watch, page } = opened;
  console.log(`browser: ${browser.executablePath} (${browser.version})`);
  try {
    await page.goto(adapter.url + '/', { timeout: BOOT_MS });
    await shown(page, signedIn, 'the signed-in app');
    results.add('the app boots and shows the signed-in app', 'pass', `tabs and "${POT_NAME}"`);

    // A conversation opens the session's event stream.
    await page.evaluate(`location.hash = '#/work?open=${encodeURIComponent(sessionId)}'`);
    const socketTo = (pathname) =>
      watch.sockets.find((s) => new URL(s.url).pathname === pathname && s.status !== undefined);
    await until(
      () => socketTo('/api/events') && socketTo('/api/hints'),
      'the /api/events and /api/hints sockets',
    ).catch(() => undefined);
    for (const pathname of ['/api/hints', '/api/events']) {
      const socket = socketTo(pathname);
      const client = socket && new URL(socket.url).searchParams.get('client');
      results.check(
        `the ${pathname} socket connects with the client= query`,
        socket?.status === 101 && client === `pirc-app/${API_VERSION}`,
        socket ? `status ${socket.status}, client=${client}` : 'no handshake seen',
      );
    }

    const state = await workerState(page);
    results.check('the service worker installs and activates', state === 'activated', state);

    // Back to the chat list, then load again: now the worker controls the page.
    await page.evaluate("location.hash = '#/chat'");
    const before = watch.requests.length;
    await page.reload({ timeout: BOOT_MS });
    await shown(page, signedIn, 'the app under the service worker');
    const stored = await storedBy(page, watch, before);
    results.check(
      'Cache Storage holds the app shell and no /api/ answer',
      stored.controlled && stored.paths.includes('/main.dart.js') && stored.api.length === 0,
      `controlled ${stored.controlled}, ${stored.paths.length} entries, API: ${list(stored.api) || 'none'}`,
    );

    // Network off: the adapter is the only way to the page's origin, for the
    // page and the worker alike, and the HTTP cache is emptied so only the
    // worker can still have the files.
    await adapter.stop();
    await page.send('Network.clearBrowserCache');
    await page.reload({ timeout: BOOT_MS });
    const api = await page.evaluate(
      "fetch('/api/capabilities').then(() => 'answered', () => 'unreachable')",
    );
    const offline = await shown(page, signedIn, 'the app with the network off').then(
      () => '',
      (error) => error.message,
    );
    results.check(
      'the app opens with the network off',
      api === 'unreachable' && !offline,
      offline || `/api/capabilities ${api}; tabs and "${POT_NAME}" from what the app saved`,
    );

    const violations = cspViolations(watch);
    results.check('no CSP violation', violations.length === 0, list(violations));
    const foreign = foreignRequests(watch, adapter.url);
    const workerRequests = ofApp(watch.requests).filter((r) => r.target.type === 'service_worker');
    const unwatched = watch.targets.filter((t) => isApp(t) && !t.watched);
    results.check(
      'no request to another origin, from the page, its workers or its sockets',
      foreign.length === 0 && workerRequests.length > 0 && unwatched.length === 0,
      foreign.length
        ? list(foreign)
        : `${ofApp(watch.requests).length} requests (${workerRequests.length} by the worker), ${watch.sockets.length} sockets, ${unwatched.length} targets unwatched`,
    );
    const errors = ofApp(watch.errors).map((e) => `${e.target.type}: ${e.text}`);
    results.check('no uncaught error', errors.length === 0, list(errors));
  } finally {
    await opened.stop();
  }
}

// ---------------------------------------------------------------------------
// Negative controls: the checks above must fail on a faulty bundle

const INLINE_SCRIPT = '<script>window.pircSmokeInline = true;</script>';

/** Appended to a copy of the worker: it answers API reads itself and keeps them. */
const STORES_API = `
self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== 'GET' || !url.pathname.startsWith('/api/')) return;
  event.respondWith(
    fetch(event.request).then(async (response) => {
      const cache = await caches.open('smoke-leak');
      await cache.put(event.request, response.clone());
      return response;
    }),
  );
});
`;

/** Appended to a copy of the worker: it calls another origin when it installs. */
const callsOut = (url) => `
self.addEventListener('install', (event) => {
  event.waitUntil(fetch('${url}', { mode: 'no-cors' }).catch(() => {}));
});
`;

async function control(context, id, name, edits, probe) {
  const dir = copyBundle(BUNDLE_DIR, path.join(context.root, `bundle-${name}`), edits);
  const opened = await openBundle({ ...context, name, dir });
  try {
    const { caught, evidence } = await probe(opened);
    results.check(`control: ${id}`, caught, evidence);
  } finally {
    await opened.stop();
    removeDir(dir);
  }
}

async function checkControls(context) {
  await control(
    context,
    'an inline script in index.html fails the CSP check',
    'inline',
    {
      'index.html': (html) =>
        html.replace(
          '<script src="flutter_bootstrap.js"',
          `${INLINE_SCRIPT}\n    <script src="flutter_bootstrap.js"`,
        ),
    },
    async ({ adapter, watch, page }) => {
      await page.goto(adapter.url + '/', { timeout: BOOT_MS });
      await shown(page, signedIn, 'the app with an inline script');
      const violations = cspViolations(watch);
      const ran = await page.evaluate('window.pircSmokeInline === true');
      return {
        caught: !ran && violations.some((v) => /script-src|inline script/i.test(v)),
        evidence: list(violations) || 'no violation seen',
      };
    },
  );

  await control(
    context,
    'a worker that stores an /api/ answer fails the cache check',
    'stores-api',
    { 'sw.js': (worker) => worker + STORES_API },
    async ({ adapter, watch, page }) => {
      await page.goto(adapter.url + '/', { timeout: BOOT_MS });
      await shown(page, signedIn, 'the signed-in app');
      await workerState(page);
      const before = watch.requests.length;
      await page.reload({ timeout: BOOT_MS });
      await shown(page, signedIn, 'the signed-in app after a reload');
      const stored = await storedBy(page, watch, before);
      return {
        caught: stored.controlled && stored.api.length > 0,
        evidence: list(stored.api) || 'no API answer stored',
      };
    },
  );

  const other = createServer((req, res) => res.end());
  await new Promise((resolve) => other.listen(0, '127.0.0.1', resolve));
  const beacon = `http://127.0.0.1:${other.address().port}/beacon`;
  try {
    await control(
      context,
      'a worker that calls another origin fails the origin check',
      'calls-out',
      { 'sw.js': (worker) => worker + callsOut(beacon) },
      async ({ adapter, watch, page }) => {
        await page.goto(adapter.url + '/', { timeout: BOOT_MS });
        await shown(page, signedIn, 'the app with a worker that calls out');
        await workerState(page);
        const foreign = foreignRequests(watch, adapter.url);
        return {
          caught: foreign.includes(`service_worker: ${beacon}`),
          evidence: list(foreign) || 'no foreign request seen',
        };
      },
    );
  } finally {
    other.closeAllConnections();
    other.close();
  }
}

// ---------------------------------------------------------------------------

const POT = {
  profile: { name: POT_NAME, avatarColor: 1, personality: 'Calm.' },
  work: { intro: 'Checks', description: 'Checks things.', responsibilities: [] },
  permissions: {
    reach: 'answer',
    observe: [],
    dm: { send: 'off', receive: 'off' },
    workLocations: [],
    maxConcurrentWorks: 1,
    budgetMoneyMonthMicros: 1_000_000,
    budgetTokensDay: 10_000,
  },
  models: { main: { provider: 'fake', model: 'fake-model' }, thinking: 'low' },
};

async function main() {
  console.log('web-bundle coverage:', JSON.stringify(coverage()));
  const chrome = findChrome();
  if (!chrome) {
    const required = process.env.PIRC_E2E_REQUIRE_BROWSER === '1';
    console.log(`no Chrome or Chromium found (PIRC_E2E_CHROME names one)`);
    process.exit(required ? 1 : 0);
  }
  if (!existsSync(path.join(BUNDLE_DIR, 'main.dart.js'))) {
    console.error(`no Web bundle in ${BUNDLE_DIR}; build it with apps/app/tool/build_web.sh`);
    process.exit(1);
  }
  const bins = process.env.PIRC_E2E_SKIP_BUILD ? binaries() : buildCurrent();
  const llm = await new FakeLlm().start();
  const root = makeTempDir('web');
  const started = Date.now();
  let stack;
  const watchdog = setTimeout(() => {
    console.error(`the run did not finish within ${RUN_LIMIT_MS / 1000}s`);
    // Exiting also kills the browser (browser.mjs).
    void stopAllProcesses().finally(() => process.exit(1));
  }, RUN_LIMIT_MS);
  try {
    stack = await startStack({ root, bins, llm, proxySecret: PROXY_SECRET });
    const sessionId = await startIdleSession(stack.client, 'test:test', 'e2e-web-first');
    const pot = await stack.client.call('POST', '/api/pots', { json: POT });
    if (pot.status !== 201) throw new Error(`pot create: ${pot.status} ${pot.text}`);
    const context = { chrome, stack, root };
    await checkBundle(context, sessionId);
    await checkControls(context);
  } catch (error) {
    results.add('the run completed', 'fail', error.stack ?? String(error));
    if (stack) console.log(stack.logs());
  } finally {
    clearTimeout(watchdog);
    await stack?.stop();
    await llm.stop();
    await stopAllProcesses();
    // Logs stay for a look after a failure.
    if (results.failed.length === 0) removeDir(root);
    else console.log(`kept ${root}`);
  }
  const passed = results.rows.filter((row) => row.status === 'pass').length;
  console.log(
    `web-bundle: ${passed} passed, ${results.failed.length} failed in ${((Date.now() - started) / 1000).toFixed(0)}s`,
  );
  process.exit(results.failed.length ? 1 : 0);
}

await main();
