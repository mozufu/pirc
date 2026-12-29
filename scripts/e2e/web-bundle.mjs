/** A smoke test of the production Web bundle in a real browser.
 *
 * It serves an already built `apps/app/build/web` behind the local
 * trusted-proxy adapter, in front of a real pirc-gateway and pirc-node with
 * fresh state, and opens it in headless Chrome. It checks that the app boots
 * signed in with no CSP violation and no request to another origin, that its
 * event sockets connect with the `client=` query, and that the app shell's
 * service worker opens the app with the network off without ever storing an
 * API answer. It then serves a second build in place of the first and sees one
 * **Reload** start it, delivers push messages to the worker through DevTools,
 * and turns Web Push on and off in the app's settings. It has the fake model
 * answer with addresses of the page's own server and elsewhere, and checks
 * what showing and tapping them asks. It frames the sandboxed page for agent
 * HTML with hostile documents (web-frame.mjs). It pairs a phone and grants it
 * management access through the two approval pages (web-pairing.mjs), and asks
 * Chrome whether the page can be installed. Negative controls run the same
 * checks on copies of the bundle with one planted fault each, or without the
 * step under test, so a check that cannot fail is noticed.
 *
 * Build the bundle first: `apps/app/tool/build_web.sh`.
 * Skipped (exit 0, or 1 with PIRC_E2E_REQUIRE_BROWSER=1) when no Chrome or
 * Chromium is installed; PIRC_E2E_CHROME names the executable. The frame takes
 * a document only in Chromium 157 and newer: PIRC_E2E_FRAME_CHROME names one
 * for web-frame.mjs where that executable is older.
 */
import { execFileSync } from 'node:child_process';
import { cpSync, existsSync, writeFileSync } from 'node:fs';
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
  repoRoot,
  PROXY_SECRET,
} from './lib.mjs';
import { findChrome, launchChrome, startChrome } from './browser.mjs';
import { checkFrame } from './web-frame.mjs';
import { checkPairing } from './web-pairing.mjs';
import { BUNDLE_DIR, copyBundle, staticApp } from './web-static.mjs';

/** The whole run takes four or five minutes; a hang ends here. */
const RUN_LIMIT_MS = 8 * 60 * 1000;
/** How long one start of the app may take on a slow runner. */
const BOOT_MS = 60000;
/** How long one Reload may take, the download of the new build included. */
const RELOAD_MS = 20000;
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

/** Keep notifications inside the browser. Handed to macOS, one that the system
 * does not put on screen (display off, a focus mode) drops out of
 * `getNotifications()` again. */
const OWN_NOTIFICATIONS = '--disable-features=NativeNotifications,SystemNotifications';

/** One browser with a fresh profile on the bundle in `dir`, behind its own
 * adapter (so its own origin: no storage or worker carries over). */
async function openBundle({
  chrome,
  stack,
  root,
  name,
  dir,
  args = [],
  frame,
  anonymousPairing = false,
}) {
  const app = staticApp(dir, { frame });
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
      anonymousPairing,
    });
    opened.browser = await launchChrome(chrome, path.join(root, `profile-${name}`), {
      args: [...BROWSER_ARGS, ...args],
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

/** What Chrome says about installing the page: the reasons it would not, those
 * it has against the manifest, and the manifest it read. */
async function installability(page) {
  const { installabilityErrors } = await page.send('Page.getInstallabilityErrors');
  const { url, errors, data } = await page.send('Page.getAppManifest');
  return {
    errors: [
      ...installabilityErrors.map((e) => e.errorId),
      ...errors.map((e) => e.message),
      ...(url ? [] : ['no manifest']),
    ],
    manifest: data ? JSON.parse(data) : {},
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

    const install = await installability(page);
    results.check(
      'Chrome finds the page installable, in any orientation',
      install.errors.length === 0 && !('orientation' in install.manifest),
      list(install.errors) ||
        `display ${install.manifest.display}, ${install.manifest.icons?.length} icons, ` +
          `orientation ${install.manifest.orientation ?? 'not set'}`,
    );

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
// What a browser keeps of the app, and a deployment under an open page

/** A copy of the bundle with another program, and the worker made for it. */
function nextBuild(root) {
  const dir = copyBundle(BUNDLE_DIR, path.join(root, 'shell-next'), {
    'main.dart.js': (code) => `${code}\n// next build\n`,
  });
  execFileSync('python3', ['-I', 'apps/app/tool/generate_web_sw.py', '--web', dir], {
    cwd: repoRoot,
  });
  return dir;
}

async function checkShellFiles(context) {
  const { root } = context;
  const opened = await openBundle({
    ...context,
    name: 'shell',
    dir: BUNDLE_DIR,
    args: ['--lang=zh-TW', '--accept-lang=zh-TW'],
  });
  const { app, adapter, page } = opened;
  try {
    await page.goto(adapter.url + '/', { timeout: BOOT_MS });
    await workerState(page);
    const saved = async () => (await cacheStorage(page)).paths;
    const chinese = (paths) => paths.filter((p) => p.startsWith('/fonts/notosanstc/'));
    await until(
      async () => chinese(await saved()).length >= 25,
      'the Chinese slices of the first visit in Cache Storage',
      BOOT_MS,
    ).catch(() => undefined);
    const paths = await saved();
    const roboto = paths.some((p) => p.startsWith('/fonts/roboto/'));
    results.check(
      'a first visit stores the first text font and the Chinese interface slices',
      roboto && chinese(paths).length >= 25,
      `Roboto ${roboto ? 'stored' : 'missing'}, ${chinese(paths).length} Chinese slices`,
    );
    const engine = paths.filter((p) => p.endsWith('/canvaskit.wasm'));
    results.check(
      'only the CanvasKit build the browser uses is stored',
      engine.length === 1 && engine[0] === '/canvaskit/chromium/canvaskit.wasm',
      `stored ${list(engine) || 'none'} of ${paths.length} files`,
    );

    const behind = [];
    for (const [theme, colour] of [
      ['dark', 'rgb(21, 21, 23)'],
      ['light', 'rgb(255, 255, 255)'],
    ]) {
      await page.send('Emulation.setEmulatedMedia', {
        features: [{ name: 'prefers-color-scheme', value: theme }],
      });
      const read = () => page.evaluate('getComputedStyle(document.body).backgroundColor');
      await until(async () => (await read()) === colour, `the ${theme} page`).catch(
        () => undefined,
      );
      behind.push([theme, await read(), colour]);
    }
    results.check(
      'the page behind the app has the colour of the theme, light and dark',
      behind.every(([, got, want]) => got === want),
      behind.map(([theme, got]) => `${theme} ${got}`).join(', '),
    );

    // sw.js of the next build before its program: the install must fail and
    // leave the build in use as it is.
    const next = nextBuild(root);
    const early = copyBundle(BUNDLE_DIR, path.join(root, 'shell-early'));
    cpSync(path.join(next, 'sw.js'), path.join(early, 'sw.js'));
    app.serve(early);
    const update = () =>
      page.evaluate(`navigator.serviceWorker.getRegistration().then(async (r) => {
        await r.update().catch(() => undefined);
        for (let i = 0; i < 600 && r.installing; i++)
          await new Promise((resolve) => setTimeout(resolve, 100));
        return { waiting: !!r.waiting, installing: !!r.installing };
      })`);
    const refused = await update();
    results.check(
      'a worker published before its files does not install',
      !refused.waiting && !refused.installing,
      JSON.stringify(refused),
    );

    app.serve(next);
    await update();
    const offered = await shown(
      page,
      (nodes) => nodes.some((n) => n.name.includes('新版本已經準備好')),
      'the offer of the new version',
    ).then(
      () => '',
      (error) => error.message,
    );
    results.check(
      'an open page offers the newly published build',
      !offered,
      offered || 'the banner shows, with Reload',
    );
  } finally {
    await opened.stop();
  }
}

// ---------------------------------------------------------------------------
// Reload starts the new build

/** A sentence of the "too old" page on the Web, and what the second build adds
 * to it, so what the screen says tells which build's code is running. */
const TOO_OLD = 'Reload it to get the version your Gateway serves.';
const NEXT = '(next build)';

/** Runs in the page: the `index.html` of both builds loads it. It tells the
 * server what it finds, as paths under /e2e/, and does what the server answers:
 * press Reload as a user would, or load the page again the plain way. It uses
 * nothing of this file but its two arguments. */
async function driveReload(tooOld, next) {
  const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  const tell = async (...words) =>
    (await fetch('/e2e/' + words.map(encodeURIComponent).join('/'))).text();
  const shellCaches = async () =>
    (await caches.keys()).filter((key) => key.startsWith('pirc-shell-')).join();
  // The app paints on a canvas; what it shows is read from Flutter's semantics
  // tree, which a click on the engine's placeholder turns on.
  const nodes = (selector) => [...document.querySelectorAll(selector)];
  const textOf = (node) => `${node.getAttribute('aria-label') ?? ''} ${node.textContent}`;
  const find = async (look) => {
    for (;;) {
      document.querySelector('flt-semantics-placeholder')?.click();
      const found = look();
      if (found) return found;
      await wait(250);
    }
  };
  const tooOldScreen = () =>
    find(() => {
      const screen = nodes('flt-semantics').map(textOf).join(' ');
      return screen.includes(tooOld) ? screen : undefined;
    });

  try {
    await navigator.serviceWorker.ready;
    // The first visit installs the worker; only the next load is under it.
    if (!navigator.serviceWorker.controller) return location.reload();
    const registration = await navigator.serviceWorker.getRegistration();
    const step = sessionStorage.getItem('e2e');
    if (step === 'report') {
      const screen = await tooOldScreen();
      await tell('after', screen.includes(next) ? 'next' : 'old', await shellCaches());
    } else if (step === 'again') {
      // Once more, so this load comes after the browser has found the new worker.
      while (!registration.waiting) await wait(250);
      sessionStorage.setItem('e2e', 'report');
      location.reload();
    } else {
      await tooOldScreen();
      if ((await tell('ready', await shellCaches())) === 'press') {
        const button = await find(() =>
          nodes('flt-semantics[role="button"]').find((n) => textOf(n).trim() === 'Reload'),
        );
        sessionStorage.setItem('e2e', 'report');
        button.click();
        // Says where the workers stand, should the page never load again.
        setInterval(() => {
          const { installing, waiting, active } = registration;
          tell('still', `${installing?.state} ${waiting?.state} ${active?.state}`);
        }, 5000);
      } else {
        sessionStorage.setItem('e2e', 'again');
        location.reload();
      }
    }
  } catch (error) {
    await tell('error', String(error));
  }
}

const DRIVER = `(${driveReload})(${JSON.stringify(TOO_OLD)}, ${JSON.stringify(NEXT)});\n`;

/** A copy of the bundle as the Reload check deploys it: `index.html` also loads
 * the driver, `edits` changes more of it, and it gets its own worker. */
function drivenBuild(root, name, edits = {}) {
  const dir = copyBundle(BUNDLE_DIR, path.join(root, name), {
    ...edits,
    'index.html': (html) =>
      html.replace(
        '<script src="flutter_bootstrap.js"',
        '<script src="e2e-drive.js" defer></script>\n    <script src="flutter_bootstrap.js"',
      ),
  });
  writeFileSync(path.join(dir, 'e2e-drive.js'), DRIVER);
  execFileSync('python3', ['-I', 'apps/app/tool/generate_web_sw.py', '--web', dir], {
    cwd: repoRoot,
  });
  return dir;
}

/** One browser with no DevTools on the first build, which the Gateway refuses
 * as too old (the proxy drops the header naming the client), and the second
 * build deployed in its place before the page does `action`. No debugger is
 * attached, so what is timed is what a user's browser does. Answers with what
 * the page said after it loaded again, and when the server was asked for what. */
async function reloadRun({ chrome, stack, root, builds }, action, ms) {
  const app = staticApp(builds.first);
  const told = [];
  const asked = [];
  const fallback = (req, res) => {
    if (!req.url.startsWith('/e2e/')) {
      asked.push({ at: Date.now(), path: new URL(req.url, 'http://x').pathname });
      return app.handler(req, res);
    }
    const [word, ...rest] = req.url.slice('/e2e/'.length).split('/').map(decodeURIComponent);
    told.push({ at: Date.now(), word, rest });
    if (word === 'ready') app.serve(builds.next);
    res.writeHead(200, { 'content-type': 'text/plain', 'cache-control': 'no-store' });
    res.end(action);
  };
  const adapter = await startAdapter({
    gateway: stack.base,
    proxySecret: PROXY_SECRET,
    originOf: 'own',
    fallback,
    dropHeaders: ['x-pirc-client'],
  });
  let browser;
  const said = async (word, limit) => {
    const find = () => told.find((t) => t.word === word || t.word === 'error');
    const found = await until(find, `the page to say "${word}"`, limit).catch(() => find());
    if (found?.word === word) return found;
    const paths = asked.filter((r) => r.at >= (told[0]?.at ?? 0)).map((r) => r.path);
    throw new Error(
      `the page did not say "${word}" (${action}); it said ` +
        `${JSON.stringify(told.map((t) => [t.word, ...t.rest].join(' ')))}; ` +
        `asked of the server since: ${JSON.stringify(paths.slice(0, 20))}`,
    );
  };
  try {
    browser = startChrome(chrome, path.join(root, `profile-${action}`), adapter.url + '/', {
      args: BROWSER_ARGS,
    });
    const ready = await said('ready', BOOT_MS);
    const after = await said('after', ms);
    /** Seconds from the action to the first request for `file`. */
    const sinceAction = (file) => {
      const request = asked.find((r) => r.at >= ready.at && r.path === file);
      return request ? ((request.at - ready.at) / 1000).toFixed(1) : 'never';
    };
    const [build, cachesAfter] = after.rest;
    return {
      build,
      before: ready.rest[0],
      after: cachesAfter,
      seconds: ((after.at - ready.at) / 1000).toFixed(1),
      sinceAction,
    };
  } finally {
    await browser?.close();
    await adapter.stop().catch(() => undefined);
  }
}

async function checkReload(context) {
  const pressed = await reloadRun(context, 'press', RELOAD_MS);
  results.check(
    'one Reload starts the newly deployed build',
    pressed.build === 'next' && !pressed.after.includes(',') && pressed.after !== pressed.before,
    `the ${pressed.build} build on screen ${pressed.seconds}s after the press (sw.js asked after ` +
      `${pressed.sinceAction('/sw.js')}s, the page after ${pressed.sinceAction('/')}s); ` +
      `caches ${pressed.before} then ${pressed.after}`,
  );

  const plain = await reloadRun(context, 'plain', BOOT_MS);
  results.check(
    'control: a plain reload keeps running the old build',
    plain.build === 'old',
    `the ${plain.build} build, with the worker of the second waiting`,
  );
}

// ---------------------------------------------------------------------------
// Push, delivered to the worker through DevTools. A test message: encryption is
// the Gateway's, and no push service is involved.

/** Run `expression` inside the origin's service worker. */
async function inWorker(page, expression) {
  const { targetInfos } = await page.cdp.send('Target.getTargets');
  const origin = await page.evaluate('location.origin');
  const target = targetInfos.find(
    (t) => t.type === 'service_worker' && t.url === `${origin}/sw.js`,
  );
  // A page that left the origin no longer says where the worker is.
  const worker = target ?? targetInfos.find((t) => t.type === 'service_worker');
  const { sessionId } = await page.cdp.send('Target.attachToTarget', {
    targetId: worker.targetId,
    flatten: true,
  });
  const result = await page.cdp.send(
    'Runtime.evaluate',
    { expression, awaitPromise: true, returnByValue: true },
    sessionId,
  );
  await page.cdp.send('Target.detachFromTarget', { sessionId });
  if (result.exceptionDetails)
    throw new Error('worker script failed: ' + JSON.stringify(result.exceptionDetails));
  return result.result.value;
}

/** What the browser says of the app's tab and of `other`: their own visibility,
 * the windows the worker sees, and which browser window each tab is in. */
async function tabFacts(page, other) {
  const tab = async (t) => ({
    targetId: (await t.send('Target.getTargetInfo')).targetInfo.targetId,
    visibilityState: await t.evaluate('document.visibilityState'),
  });
  const clients = await inWorker(
    page,
    `self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((all) =>
      all.map((c) => ({ url: c.url, visibilityState: c.visibilityState, focused: c.focused })))`,
  );
  const { targetInfos } = await page.cdp.send('Target.getTargets');
  const targets = [];
  for (const { targetId, type, url } of targetInfos) {
    if (type !== 'page') continue;
    const { windowId, bounds } = await page.cdp.send('Browser.getWindowForTarget', { targetId });
    targets.push({ targetId, url, windowId, windowState: bounds.windowState });
  }
  return JSON.stringify({ app: await tab(page), other: await tab(other), clients, targets });
}

/** Click the notification tagged `tag`, inside the worker: DevTools cannot
 * click one. A click made this way is not a user's gesture, so the browser
 * refuses to focus or open a window; the address the worker would open is
 * recorded instead. Answers with it, or null when the worker opened none. */
const click = (page, tag) =>
  inWorker(
    page,
    `(async () => {
      const all = await self.registration.getNotifications();
      const notification = all.find((n) => n.tag === ${JSON.stringify(tag)});
      const event = new NotificationEvent('notificationclick', { notification });
      let done;
      Object.defineProperty(event, 'waitUntil', { value: (p) => (done = p) });
      let opened = null;
      const real = self.clients.openWindow;
      self.clients.openWindow = async (url) => void (opened = url);
      self.dispatchEvent(event);
      await done;
      self.clients.openWindow = real;
      return opened;
    })()`,
  );

/** A conversation is open: the list of sessions alone has no message box. */
const composer = (nodes) =>
  nodes.some((node) => node.role === 'textbox' && node.name === 'Message…');

const notifications = (page) =>
  page.evaluate(`navigator.serviceWorker.ready.then((r) => r.getNotifications())
    .then((all) => all.map((n) => ({ title: n.title, tag: n.tag, silent: n.silent })))`);

/** Forgets which notifications the worker has shown, and notes the next ones
 * once the browser has finished showing them. Asking for the notifications
 * while one is being shown makes Chrome drop it from the list for good. */
const NOTE_SHOWN = `(() => {
  self.e2eShown = [];
  if (self.e2eNoting) return;
  self.e2eNoting = true;
  const show = ServiceWorkerRegistration.prototype.showNotification;
  ServiceWorkerRegistration.prototype.showNotification = async function (title, options) {
    await show.call(this, title, options);
    self.e2eShown.push(options?.tag);
  };
})()`;

async function checkPush(context, sessionId) {
  const opened = await openBundle({
    ...context,
    name: 'push',
    dir: BUNDLE_DIR,
    args: [OWN_NOTIFICATIONS],
  });
  const { adapter, browser, page } = opened;
  const origin = adapter.url;
  try {
    await page.cdp.send('Browser.grantPermissions', {
      origin,
      permissions: ['notifications'],
    });
    let registrationId;
    page.cdp.on((message) => {
      if (message.method !== 'ServiceWorker.workerRegistrationUpdated') return;
      for (const r of message.params.registrations)
        if (r.scopeURL === `${origin}/` && !r.isDeleted) registrationId = r.registrationId;
    });
    await page.send('ServiceWorker.enable');
    await page.goto(origin + '/', { timeout: BOOT_MS });
    await shown(page, signedIn, 'the signed-in app');
    await workerState(page);
    await until(() => registrationId, 'the registration id');
    const deliver = async (payload) => {
      await inWorker(page, NOTE_SHOWN);
      await page.send('ServiceWorker.deliverPushMessage', {
        origin,
        registrationId,
        data: JSON.stringify(payload),
      });
    };
    const displayed = async (tag, what) => {
      try {
        await until(() => inWorker(page, `self.e2eShown?.includes(${JSON.stringify(tag)})`), what);
      } catch (error) {
        // `shown` is missing when the browser restarted the worker meanwhile.
        const saw = await inWorker(
          page,
          `(async () => JSON.stringify({
            shown: self.e2eShown,
            windows: (await self.clients.matchAll({ type: 'window', includeUncontrolled: true }))
              .map((c) => c.visibilityState),
            notifications: (await self.registration.getNotifications()).map((n) => n.tag),
          }))()`,
        );
        throw new Error(`${error.message}; the worker: ${saw}`);
      }
    };
    const tagged = (tag) => async () => (await notifications(page)).find((n) => n.tag === tag);

    const language = await until(
      () =>
        page.evaluate(`caches.open('pirc-push-v1')
          .then((c) => c.match('__pirc_push__/language')).then((r) => r?.text())`),
      'the language the page tells the worker',
    );
    results.check('the page tells the worker its language', language === 'en', language);

    // Another tab in front, so no window of the app is visible.
    const other = await browser.newPage();
    await other.send('Page.bringToFront');
    await until(
      () =>
        inWorker(
          page,
          `self.clients.matchAll({ type: 'window', includeUncontrolled: true })
            .then((all) => all.every((client) => client.visibilityState !== 'visible'))`,
        ),
      'the window of the app to be hidden',
    ).catch(async (error) => {
      throw new Error(`${error.message}; ${await tabFacts(page, other)}`);
    });
    await deliver({ title: '', body: '', tag: 'session:gone', kind: 'interaction_refresh' });
    await displayed('pirc:background', 'the silent notification');
    const quiet = await until(tagged('pirc:background'), 'the silent notification');
    await until(async () => !(await tagged('pirc:background')()), 'it to close itself', 10000);
    results.check(
      'a push with nothing to show, unseen, leaves a silent notification that closes itself',
      quiet.silent === true,
      JSON.stringify(quiet),
    );
    await page.send('Page.bringToFront');

    const session = {
      title: 'Smoke session is waiting for you',
      body: 'It needs your answer to go on.',
      tag: `session:${sessionId}`,
      target: { sessionId },
      at: Date.now(),
    };
    const location = `#/work?open=${encodeURIComponent(sessionId)}`;
    await deliver(session);
    await displayed(session.tag, 'the notification');
    const first = await until(tagged(session.tag), 'the notification');
    results.check(
      'a delivered push is shown as a notification',
      first.title === session.title,
      JSON.stringify(first),
    );

    const openedWindow = await click(page, session.tag);
    await until(
      async () => (await page.evaluate('window.location.hash')) === location,
      'the clicked session on screen',
    ).catch(() => undefined);
    const hash = await page.evaluate('window.location.hash');
    results.check(
      'a click with the app open shows the target in that window',
      openedWindow === null && hash === location && !(await tagged(session.tag)()),
      `${hash}; no new window`,
    );

    // The session is now on screen, in a focused window.
    await deliver(session);
    await deliver({ title: 'Test', tag: 'test', target: { schedules: true } });
    await displayed('test', 'the second notification');
    await until(tagged('test'), 'the second notification').catch(async (error) => {
      throw new Error(`${error.message}; shown ${JSON.stringify(await notifications(page))}`);
    });
    await sleep(1500);
    const held = !(await tagged(session.tag)());
    results.check(
      'a push about the session on screen is not shown',
      held,
      held ? 'only the other notification' : 'it was shown',
    );

    // No window of the app: leave the page, then click a session's notification.
    await page.goto('about:blank');
    // The page it left stays listed for a moment.
    await until(
      () =>
        inWorker(
          page,
          "self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((w) => w.length === 0)",
        ),
      'no window of the app',
    );
    await deliver(session);
    await displayed(session.tag, 'the notification with no window open');
    await until(
      async () =>
        inWorker(
          page,
          `self.registration.getNotifications({ tag: ${JSON.stringify(session.tag)} }).then((n) => n.length > 0)`,
        ),
      'the notification with no window open',
    );
    const address = await click(page, session.tag);
    if (address !== `${origin}/${location}`)
      results.check('a click with no window opens the target', false, `opened ${address}`);
    else {
      // What a browser would load into the window it opens.
      await page.goto(address, { timeout: BOOT_MS });
      await shown(page, composer, 'the session opened by its address');
      results.check(
        'a click with no window opens the target',
        (await page.evaluate('window.location.hash')) === location,
        `${location}, and a fresh start there shows the session`,
      );
    }
  } finally {
    await opened.stop();
  }
}

// ---------------------------------------------------------------------------
// Turning Web Push on and off in the app. No push service is contacted: Chrome
// can resolve none, and where a subscription must be made the page's
// PushManager is a stand-in whose endpoint is a closed port of this machine.
// Nothing asks the Gateway to send a test.

const PUSH_SWITCH = 'Push notifications';
const SHARED_SWITCH = 'This is a shared computer';
const PUSH_ENDPOINT = 'https://127.0.0.1:9/e2e-push';

/** Runs in the page before the app: keeps the subscription in localStorage, as
 * a browser keeps it across a reload, and records how the permission was asked.
 * The permission starts undecided, so the app has to ask for it. */
function standInPush(endpoint) {
  const KEY = 'e2e-push';
  const random = (length) => [4, ...crypto.getRandomValues(new Uint8Array(length - 1))];
  const made = (state) => ({
    endpoint: state.endpoint,
    options: { applicationServerKey: new Uint8Array(state.key).buffer },
    getKey: (name) => new Uint8Array(state[name]).buffer,
    unsubscribe: async () => (localStorage.removeItem(KEY), true),
  });
  const held = () => JSON.parse(localStorage.getItem(KEY));
  PushManager.prototype.getSubscription = async () => (held() ? made(held()) : null);
  PushManager.prototype.subscribe = async ({ applicationServerKey }) => {
    const key = [...new Uint8Array(applicationServerKey)];
    const state = { endpoint, key, p256dh: random(65), auth: random(16) };
    localStorage.setItem(KEY, JSON.stringify(state));
    return made(state);
  };
  window.e2eAsked = [];
  Object.defineProperty(Notification, 'permission', {
    get: () => localStorage.getItem('e2e-permission') ?? 'default',
  });
  Notification.requestPermission = () => {
    // `window.event` is set only while an event is being handled.
    window.e2eAsked.push({
      event: window.event?.type ?? null,
      active: navigator.userActivation.isActive,
    });
    localStorage.setItem('e2e-permission', 'granted');
    return Promise.resolve('granted');
  };
}

/** The switch labelled `label`: where its middle is, whether it is on, and the
 * line under its label. Undefined until it is there and can be used. */
async function switchOf(page, label, on) {
  const find = `(() => {
    document.querySelector('flt-semantics-placeholder')?.click();
    const node = [...document.querySelectorAll('flt-semantics[role="switch"]')].find((n) =>
      (n.getAttribute('aria-label') ?? n.textContent).includes(${JSON.stringify(label)}),
    );
    if (!node || node.getAttribute('aria-disabled') === 'true') return null;
    const box = node.getBoundingClientRect();
    return {
      x: box.x + box.width / 2,
      y: box.y + box.height / 2,
      on: node.getAttribute('aria-checked') === 'true',
      line: node.getAttribute('aria-description') ?? '',
    };
  })()`;
  return until(
    async () => {
      const found = await page.evaluate(find);
      return found && (on === undefined || found.on === on) ? found : undefined;
    },
    `the switch "${label}"${on === undefined ? '' : on ? ', on' : ', off'}`,
    BOOT_MS,
  );
}

/** A click of the mouse, as the browser makes one for a user. */
async function mouseClick(page, { x, y }) {
  const button = { x, y, button: 'left', clickCount: 1 };
  await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...button });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...button });
}

/** Where the switch labelled `label` is once the page has stopped moving. */
async function settledSwitch(page, label, on) {
  let last = await switchOf(page, label, on);
  for (let since = Date.now(); Date.now() - since < 1000; ) {
    await sleep(100);
    const now = await switchOf(page, label, on);
    if (now.x !== last.x || now.y !== last.y) since = Date.now();
    last = now;
  }
  return last;
}

/** Press the switch labelled `label`. The page can move while it settles (a
 * banner above closes), so a press that did not land on the switch is made
 * again where the switch is now; one that did is never repeated. */
async function pressSwitch(page, label, on) {
  for (let left = 5; left > 0; left--) {
    const at = await switchOf(page, label, on);
    await page.evaluate(`addEventListener('pointerdown', (event) => {
      const node = event.target.closest?.('flt-semantics[role="switch"]');
      const name = node?.getAttribute('aria-label') ?? node?.textContent ?? '';
      window.e2eLanded = name.includes(${JSON.stringify(label)});
    }, { capture: true, once: true }), window.e2eLanded = undefined`);
    await mouseClick(page, at);
    const landed = await until(
      async () => {
        const hit = await page.evaluate('window.e2eLanded');
        return hit === undefined ? undefined : { hit };
      },
      `the press on "${label}"`,
      BOOT_MS,
    );
    if (landed.hit) return;
  }
  throw new Error(`the switch "${label}" kept moving away from the press`);
}

const says = (text) => (nodes) => nodes.some((node) => node.name.includes(text));

/** The browsers the Gateway sends to. */
const pushTargets = async (stack) =>
  (await stack.client.call('GET', '/api/push')).json.subscriptions;

/** A browser on Settings → Notifications: allowed to notify, or with
 * [standInPush] in place of its push. */
async function openPushSettings(context, name, { standIn } = {}) {
  const opened = await openBundle({ ...context, name, dir: BUNDLE_DIR, args: [OWN_NOTIFICATIONS] });
  try {
    const { adapter, page } = opened;
    if (standIn) await page.send('Page.addScriptToEvaluateOnNewDocument', { source: standIn });
    else
      await page.cdp.send('Browser.grantPermissions', {
        origin: adapter.url,
        permissions: ['notifications'],
      });
    await page.goto(`${adapter.url}/#/settings/notifications`, { timeout: BOOT_MS });
    await workerState(page);
  } catch (error) {
    await opened.stop();
    throw error;
  }
  return opened;
}

/** Chrome's own subscribe, with no push service to reach. */
async function checkNoPushService(context) {
  const opened = await openPushSettings(context, 'no-push-service');
  const { page } = opened;
  try {
    await pressSwitch(page, PUSH_SWITCH);
    const failure = 'could not register with its push service';
    // The app gives its worker 15 s and the browser 30 s before it says so.
    await shown(page, says(failure), 'the failure in words', 60000);
    const targets = await pushTargets(context.stack);
    results.check(
      'without a push service, turning push on says so and registers nothing',
      targets.length === 0 && !(await switchOf(page, PUSH_SWITCH, false)).on,
      `"${failure}", the switch can be used again, ${targets.length} targets`,
    );
  } finally {
    await opened.stop();
  }
}

async function checkWebPush(context) {
  await checkNoPushService(context);

  const standIn = `(${standInPush})(${JSON.stringify(PUSH_ENDPOINT)});`;
  const opened = await openPushSettings(context, 'web-push', { standIn });
  const { adapter, page } = opened;
  const { stack } = context;
  const held = () => page.evaluate("localStorage.getItem('e2e-push') !== null");
  const asked = () => page.evaluate('window.e2eAsked.at(-1) ?? null');
  const listed = (count) =>
    until(async () => (await pushTargets(stack)).length === count, `${count} push targets`);
  try {
    // Where the switch is, then the page again with no semantics tree, so the
    // click takes the way of a user without a screen reader.
    const at = await settledSwitch(page, PUSH_SWITCH, false);
    const mark = page.mark();
    await page.reload({ timeout: BOOT_MS });
    await page.finished(mark, (r) => new URL(r.url).pathname === '/api/push', { timeout: BOOT_MS });
    // Nothing says where the switch is now: a press that reached it asks for
    // the permission at once, one that asked nothing fell beside it.
    let first = null;
    for (let left = 5; left > 0 && !first; left--) {
      await sleep(2000);
      await mouseClick(page, at);
      first = await until(asked, 'the permission to be asked', 2000).catch(() => null);
    }
    await listed(1);
    results.check(
      'the permission is asked while the tap is being handled',
      first?.event === 'pointerup' && first.active === true,
      JSON.stringify(first),
    );
    const on = await switchOf(page, PUSH_SWITCH, true);
    const [target] = await pushTargets(stack);
    results.check(
      'turning push on registers this browser at the Gateway',
      target.kind === 'web' &&
        /^Chrome · \S/.test(target.name) &&
        on.line.includes('This browser gets notifications') &&
        (await held()),
      `${target.kind}, "${target.name}", ${target.host}; "${on.line}"`,
    );

    await pressSwitch(page, PUSH_SWITCH, true);
    await listed(0);
    const off = await switchOf(page, PUSH_SWITCH, false);
    const after = await held();
    results.check(
      'turning push off ends the subscription and its entry',
      !after,
      after ? 'the browser still holds it' : 'no subscription, no target',
    );

    // With the semantics tree on, a click reaches the app as a tap action.
    await page.evaluate("localStorage.removeItem('e2e-permission'); window.e2eAsked = []");
    await pressSwitch(page, PUSH_SWITCH, false);
    await listed(1);
    const second = await asked();
    results.check(
      'the permission is asked inside the tap of a screen reader too',
      second?.event === 'click' && second.active === true,
      JSON.stringify(second),
    );
    await switchOf(page, PUSH_SWITCH, true);

    await page.evaluate("location.hash = '#/settings/account'");
    await pressSwitch(page, SHARED_SWITCH, false);
    await listed(0);
    await until(async () => !(await held()), 'the subscription to end').catch(() => undefined);
    const kept = await held();
    results.check(
      'choosing "This is a shared computer" ends the subscription and its entry',
      !kept,
      kept ? 'the browser still holds it' : 'no subscription, no target',
    );
    const violations = cspViolations(opened.watch);
    const foreign = foreignRequests(opened.watch, adapter.url);
    results.check(
      'turning push on and off violates no CSP and calls no other origin',
      violations.length === 0 && foreign.length === 0,
      list([...violations, ...foreign]) || 'none',
    );
  } finally {
    await opened.stop();
  }
}

// ---------------------------------------------------------------------------
// Addresses written in message content (plans/client.md, Rendering). The app
// shares its origin with the Gateway, so nothing of a message may make the
// browser ask the Gateway for it, and a remote picture opens in a tab of its
// own.

/** No route of the Gateway: whatever asks for it got the address from content. */
const PROBE = '/api/e2e-content-';
const REMOTE_PICTURE = 'https://img.example.test/e2e-picture.png';
const REMOTE_CLIP = 'https://media.example.test/e2e-clip.mp4';
const OPENS = 'Tap to open in a new tab';
const REFUSED = 'This address cannot be opened here';

/** Pictures that name the page's own server, by their alternative text. */
const OWN_PICTURES = [
  'relative picture',
  'protocol picture',
  'own picture',
  'html picture',
  'set picture',
  'source picture',
  'cell picture',
];

/** A reply that names the page's own server in every way content can, and two
 * addresses elsewhere. */
function contentReply(origin) {
  const svg =
    '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20">' +
    `<image href="${origin}${PROBE}data-svg" width="20" height="20"/></svg>`;
  return [
    `![relative picture](${PROBE}relative)`,
    `![protocol picture](//${new URL(origin).host}${PROBE}protocol)`,
    `![own picture](${origin}${PROBE}own)`,
    `<img src="${PROBE}html" alt="html picture">`,
    `<img srcset="${PROBE}set 1x, ${PROBE}set2 2x" alt="set picture">`,
    `<picture><source srcset="${PROBE}source"><img src="${PROBE}fallback" alt="source picture"></picture>`,
    `| table |\n| --- |\n| ![cell picture](${PROBE}cell) |`,
    `<div style="background:url(${PROBE}background);height:20px">background</div>`,
    `<svg width="20" height="20" xmlns="http://www.w3.org/2000/svg"><image href="${PROBE}svg" width="20" height="20"/></svg>`,
    `![svg data](data:image/svg+xml;base64,${Buffer.from(svg).toString('base64')})`,
    `![remote picture](${REMOTE_PICTURE})`,
    `<video controls poster="${PROBE}poster" src="${REMOTE_CLIP}"></video>`,
  ].join('\n\n');
}

/** A conversation whose first message is sent for real and answered by the
 * fake model with `reply`. Returns the session id. */
async function answeredSession({ client, llm }, operationId, reply) {
  const step = async (route, json) => {
    const answer = await client.call('POST', route, json === undefined ? {} : { json });
    if (answer.status < 200 || answer.status > 299)
      throw new Error(`POST ${route}: ${answer.status} ${answer.text}`);
    return answer.json;
  };
  const submission = `/api/conversation-submissions/${encodeURIComponent(operationId)}`;
  const prepared = await step('/api/conversation-submissions/prepare', {
    operationId,
    submission: { workspaceId: 'test:test', message: 'Show me.', attachments: [] },
  });
  const sessionId = prepared.preparation.sessionId;
  await step(`${submission}/accept`);
  await step(`${submission}/materialize`);
  const clientId = 'e2e';
  const lease = await step(`/api/sessions/${encodeURIComponent(sessionId)}/control/acquire`, {
    clientId,
  });
  const asked = llm.requests.length;
  llm.push({ text: reply });
  await step(`${submission}/dispatch`, { clientId, generation: lease.lease.generation });
  await until(() => llm.requests.length > asked, 'the fake model to be asked');
  return sessionId;
}

/** Where the middle of the smallest node naming `text` is; undefined until
 * there is one. */
const placeOf = (page, text) =>
  page.evaluate(`(() => {
    document.querySelector('flt-semantics-placeholder')?.click();
    const boxes = [...document.querySelectorAll('flt-semantics')]
      .filter((n) =>
        (n.getAttribute('aria-label') ?? n.textContent).includes(${JSON.stringify(text)}),
      )
      .map((n) => n.getBoundingClientRect())
      .filter((box) => box.width > 0 && box.height > 0)
      .sort((a, b) => a.width * a.height - b.width * b.height);
    return boxes[0] && { x: boxes[0].x + boxes[0].width / 2, y: boxes[0].y + boxes[0].height / 2 };
  })()`);

/** A click of the mouse on what names `text`, pressed again when the press
 * landed beside it: a check that a tap does nothing must not pass because the
 * tap missed. */
async function clickOn(page, text) {
  for (let left = 5; left > 0; left--) {
    const at = await until(() => placeOf(page, text), `"${text}" on screen`);
    await page.evaluate(`addEventListener('pointerdown', (event) => {
      const node = event.target.closest?.('flt-semantics');
      const name = node?.getAttribute('aria-label') ?? node?.textContent ?? '';
      window.e2eLanded = name.includes(${JSON.stringify(text)});
    }, { capture: true, once: true }), window.e2eLanded = undefined`);
    await mouseClick(page, at);
    const landed = await until(
      async () => {
        const hit = await page.evaluate('window.e2eLanded');
        return hit === undefined ? undefined : { hit };
      },
      `the press on "${text}"`,
      BOOT_MS,
    );
    if (landed.hit) return;
  }
  throw new Error(`the press on "${text}" kept landing beside it`);
}

/** What of content the Gateway was asked for: as the server saw it, from the
 * page and its worker alike, and as the browser reports it. */
function probed({ adapter, watch }) {
  return [
    ...adapter.log.filter((r) => r.path.startsWith(PROBE)).map((r) => `server: ${r.path}`),
    ...ofApp(watch.requests)
      .filter(({ url }) => url.startsWith('http') && new URL(url).pathname.startsWith(PROBE))
      .map((r) => `${r.target.type}: ${new URL(r.url).pathname}`),
  ];
}

/** Runs in the page before the app: keeps what each `window.open` was asked,
 * since the browser does not report `noreferrer` among a window's features. */
function recordOpens() {
  const open = window.open.bind(window);
  window.e2eOpens = [];
  window.open = (...call) => {
    window.e2eOpens.push(call.map(String));
    return open(...call);
  };
}

/** A browser on the reply, tall enough that nothing of it is folded away.
 * `before` runs in the page ahead of the app. */
async function openContent(context, name, before) {
  const opened = await openBundle({
    ...context,
    name,
    dir: BUNDLE_DIR,
    args: ['--window-size=1200,3200'],
  });
  try {
    const { adapter, page } = opened;
    opened.tabs = [];
    page.cdp.on((message) => {
      if (message.sessionId === page.sessionId && message.method === 'Page.windowOpen')
        opened.tabs.push(message.params);
    });
    await page.send('Page.enable');
    await page.send('Page.addScriptToEvaluateOnNewDocument', { source: `(${recordOpens})();` });
    if (before) await page.send('Page.addScriptToEvaluateOnNewDocument', { source: before });
    await page.goto(adapter.url + '/', { timeout: BOOT_MS });
    await workerState(page);
    // Loaded again, so the worker is between the page and the Gateway.
    await page.reload({ timeout: BOOT_MS });
    const sessionId = await answeredSession(
      context.stack,
      `e2e-web-${name}`,
      contentReply(adapter.url),
    );
    await page.evaluate(`location.hash = '#/work?open=${encodeURIComponent(sessionId)}'`);
    // A reply this long is folded at first.
    await shown(page, says('Show full message'), 'the folded reply');
    await clickOn(page, 'Show full message');
    await shown(page, says('remote picture'), 'the reply with its pictures');
  } catch (error) {
    await opened.stop();
    throw error;
  }
  return opened;
}

async function checkContent(context) {
  const opened = await openContent(context, 'content');
  const { adapter, watch, page, tabs } = opened;
  try {
    const nodes = await semantics(page);
    const named = (alt) => nodes.find((node) => node.name.startsWith(`${alt}. `));
    const missed = OWN_PICTURES.filter((alt) => !named(alt)?.name.endsWith(REFUSED));
    results.check(
      "a picture of the page's own server says it cannot be opened",
      missed.length === 0,
      missed.length
        ? `${list(missed)}; shown ${list(nodes.map((node) => node.name).filter((n) => /picture/.test(n)))}`
        : `${OWN_PICTURES.length} ways of naming it`,
    );
    const foreign = foreignRequests(watch, adapter.url);
    results.check(
      'showing a reply asks nothing of its addresses',
      probed(opened).length === 0 && foreign.length === 0 && tabs.length === 0,
      list([...probed(opened), ...foreign]) || 'no request, no tab',
    );

    for (const alt of OWN_PICTURES) await clickOn(page, `${alt}. `);
    await sleep(1500);
    results.check(
      'a tap on one asks the Gateway for nothing and opens no tab',
      probed(opened).length === 0 && tabs.length === 0,
      list([...probed(opened), ...tabs.map((tab) => tab.url)]) || 'no request, no tab',
    );

    for (const [what, text, address] of [
      ['remote picture', 'remote picture. ', REMOTE_PICTURE],
      ['remote clip', 'Remote media from media.example.test', REMOTE_CLIP],
    ]) {
      const before = tabs.length;
      await clickOn(page, text);
      await until(() => tabs.length > before, `the tab of the ${what}`, 10000).catch(
        () => undefined,
      );
      const tab = tabs[before];
      const asked = (await page.evaluate('window.e2eOpens')).at(-1);
      results.check(
        `a tap on the ${what} opens it in a new tab, with no opener or referrer`,
        tabs.length === before + 1 &&
          tab.url === address &&
          tab.userGesture === true &&
          tab.windowFeatures.includes('noopener') &&
          asked?.join(' ') === `${address} _blank noopener,noreferrer`,
        tab ? `${tab.url}, in the tap ${tab.userGesture}; open(${list(asked ?? [])})` : 'no tab',
      );
    }
    const violations = cspViolations(watch);
    results.check(
      'the reply and its taps violate no CSP and reach no /api/ address of content',
      violations.length === 0 && probed(opened).length === 0,
      list([...violations, ...probed(opened)]) || 'none',
    );
  } finally {
    await opened.stop();
  }
  await checkContentControl(context);
}

/** Runs in the page before the app: the browser's URL parser answers as if
 * every reference were whole and of another server. The app decides by that
 * parser, so now it lets the page's own addresses through. */
function lenientUrls() {
  const Real = URL;
  let hosts = 0;
  window.URL = class extends Real {
    constructor(address, base) {
      super(address, base ?? document.baseURI);
    }
    get hostname() {
      return `other-${hosts++}.invalid`;
    }
  };
}

/** The check above must fail when the app does take an address of its own
 * server: the same tap then reaches the Gateway. */
async function checkContentControl(context) {
  const opened = await openContent(context, 'content-control', `(${lenientUrls})();`);
  try {
    await clickOn(opened.page, 'relative picture. ');
    // The browser reports the request before the server has logged it.
    const atGateway = `server: ${PROBE}relative`;
    await until(() => probed(opened).includes(atGateway), 'the request', 15000).catch(
      () => undefined,
    );
    const caught = probed(opened);
    results.check(
      'control: a tap on a picture the app wrongly takes is seen at the Gateway',
      caught.includes(atGateway),
      list(caught) ||
        `no request seen; the app opened ${JSON.stringify(await opened.page.evaluate('window.e2eOpens'))}, ` +
          `tabs ${list(opened.tabs.map((tab) => tab.url)) || 'none'}`,
    );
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

  await control(
    context,
    'a manifest that asks for a plain browser tab fails the install check',
    'no-install',
    { 'manifest.json': (manifest) => manifest.replace('"standalone"', '"browser"') },
    async ({ adapter, page }) => {
      await page.goto(adapter.url + '/', { timeout: BOOT_MS });
      await shown(page, signedIn, 'the signed-in app');
      await workerState(page);
      const { errors } = await installability(page);
      return { caught: errors.length > 0, evidence: list(errors) || 'no error reported' };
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
    const builds = {
      first: drivenBuild(root, 'bundle-first'),
      next: drivenBuild(root, 'bundle-next', {
        'main.dart.js': (code) => code.replace(TOO_OLD, `${TOO_OLD} ${NEXT}`),
      }),
    };
    const context = { chrome, stack, root, builds };
    await checkBundle(context, sessionId);
    await checkReload(context);
    await checkShellFiles(context);
    await checkPush(context, sessionId);
    await checkWebPush(context);
    await checkContent(context);
    await checkPairing(context, { results, openBundle, shown, signedIn, bootMs: BOOT_MS });
    const frameChrome = process.env.PIRC_E2E_FRAME_CHROME || chrome;
    await checkFrame(
      { ...context, chrome: frameChrome, appChrome: chrome },
      {
        results,
        openBundle,
        shown,
        signedIn,
        workerState,
        list,
        bootMs: BOOT_MS,
      },
    );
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
