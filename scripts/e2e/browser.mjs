/** A real headless Chrome or Chromium, driven over the DevTools protocol, for
 * the cross-layer checks that need a browser (scripts/e2e/README.md).
 *
 * No npm dependency: the browser is the one installed on the machine
 * (`PIRC_E2E_CHROME`, else a common macOS or Linux path), started with a fresh
 * profile directory and a debugging port the browser picks itself; the
 * protocol is spoken over the WebSocket built into Node (22 and later).
 */
import { spawn } from 'node:child_process';
import { existsSync, readFileSync, mkdirSync } from 'node:fs';
import path from 'node:path';
import { sleep, until } from './lib.mjs';

const CANDIDATES = [
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/Applications/Chromium.app/Contents/MacOS/Chromium',
  '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
  '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
  '/usr/bin/google-chrome',
  '/usr/bin/google-chrome-stable',
  '/usr/bin/chromium',
  '/usr/bin/chromium-browser',
  '/snap/bin/chromium',
];

/** The browser executable to use, or undefined when there is none. */
export function findChrome() {
  const chosen = process.env.PIRC_E2E_CHROME;
  if (chosen) return existsSync(chosen) ? chosen : undefined;
  return CANDIDATES.find((candidate) => existsSync(candidate));
}

/** One DevTools connection (the browser's, or a page's through `sessionId`). */
class Cdp {
  constructor(socket) {
    this.socket = socket;
    this.nextId = 1;
    this.pending = new Map();
    this.listeners = new Set();
    socket.addEventListener('message', (event) => {
      const message = JSON.parse(String(event.data));
      if (message.id !== undefined) {
        const waiting = this.pending.get(message.id);
        if (!waiting) return;
        this.pending.delete(message.id);
        if (message.error)
          waiting.reject(new Error(`${waiting.method}: ${JSON.stringify(message.error)}`));
        else waiting.resolve(message.result);
      } else {
        for (const listener of this.listeners) listener(message);
      }
    });
    socket.addEventListener('close', () => {
      for (const waiting of this.pending.values()) waiting.reject(new Error('connection closed'));
      this.pending.clear();
    });
  }
  send(method, params = {}, sessionId) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject, method });
      this.socket.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
    });
  }
  on(listener) {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }
}

/** A page of the browser: navigation, script evaluation and a log of every
 * request the page made (method, URL, headers, status, response body). */
class Page {
  constructor(cdp, sessionId) {
    this.cdp = cdp;
    this.sessionId = sessionId;
    this.requests = new Map();
    cdp.on((message) => {
      if (message.sessionId !== sessionId) return;
      const { method, params } = message;
      if (method === 'Network.requestWillBeSent') {
        this.requests.set(params.requestId, {
          id: params.requestId,
          method: params.request.method,
          url: params.request.url,
          type: params.type,
          headers: params.request.headers,
          postData: params.request.postData,
          done: false,
        });
      } else if (method === 'Network.requestWillBeSentExtraInfo') {
        const entry = this.requests.get(params.requestId);
        if (entry) entry.wireHeaders = params.headers;
      } else if (method === 'Network.responseReceived') {
        const entry = this.requests.get(params.requestId);
        if (entry) entry.status = params.response.status;
      } else if (method === 'Network.loadingFinished') {
        const entry = this.requests.get(params.requestId);
        if (entry) entry.done = true;
      } else if (method === 'Network.loadingFailed') {
        const entry = this.requests.get(params.requestId);
        if (entry) {
          entry.done = true;
          entry.failed = params.errorText;
        }
      }
    });
  }
  send(method, params) {
    return this.cdp.send(method, params, this.sessionId);
  }
  /** The requests made since `mark` (a value of `mark()`). */
  mark() {
    return this.requests.size;
  }
  since(mark) {
    return [...this.requests.values()].slice(mark);
  }
  /** Open `url` and wait for its load event (`wait: false`: only for the navigation to start). */
  async goto(url, { timeout = 15000, wait = true } = {}) {
    const loaded = new Promise((resolve) => {
      const stop = this.cdp.on((message) => {
        if (message.sessionId === this.sessionId && message.method === 'Page.loadEventFired') {
          stop();
          resolve();
        }
      });
    });
    const result = await this.send('Page.navigate', { url });
    if (result.errorText) throw new Error(`navigation to ${url} failed: ${result.errorText}`);
    // A page that submits a form at once may never reach its own load event.
    if (!wait) return;
    await Promise.race([
      loaded,
      sleep(timeout).then(() => {
        throw new Error(`timed out loading ${url}`);
      }),
    ]);
  }
  /** Reload the page and wait for its load event. */
  async reload({ timeout = 30000 } = {}) {
    const loaded = new Promise((resolve) => {
      const stop = this.cdp.on((message) => {
        if (message.sessionId === this.sessionId && message.method === 'Page.loadEventFired') {
          stop();
          resolve();
        }
      });
    });
    await this.send('Page.reload');
    await Promise.race([
      loaded,
      sleep(timeout).then(() => {
        throw new Error('timed out reloading the page');
      }),
    ]);
  }
  /** Wait for a request matching `predicate` (among those since `mark`) to finish. */
  async finished(mark, predicate, { timeout = 15000 } = {}) {
    const deadline = Date.now() + timeout;
    for (;;) {
      const hit = this.since(mark).find((entry) => entry.done && predicate(entry));
      if (hit) return hit;
      if (Date.now() > deadline) return undefined;
      await sleep(25);
    }
  }
  async body(entry) {
    try {
      const result = await this.send('Network.getResponseBody', { requestId: entry.id });
      return result.base64Encoded ? Buffer.from(result.body, 'base64').toString() : result.body;
    } catch {
      return undefined;
    }
  }
  /** Run an expression in the page; a promise is awaited; the value is returned. */
  async evaluate(expression) {
    const result = await this.send('Runtime.evaluate', {
      expression,
      awaitPromise: true,
      returnByValue: true,
    });
    if (result.exceptionDetails)
      throw new Error('page script failed: ' + JSON.stringify(result.exceptionDetails));
    return result.result.value;
  }
}

/** Everything the browser loads, from every target: pages, dedicated, shared
 * and service workers. Each target is attached before it runs its first script,
 * so no early request is missed. */
class Watch {
  constructor(cdp) {
    /** `{target, url}` of every HTTP request; `target` is an entry of `targets`. */
    this.requests = [];
    /** `{target, url, status, closed}` of every WebSocket. */
    this.sockets = [];
    /** `{target, text}` of every Content-Security-Policy violation. */
    this.violations = [];
    /** `{target, text}` of every uncaught exception. */
    this.errors = [];
    /** `{type, url, watched}` of every target seen. */
    this.targets = [];
    this.ready = new Map();
    const sessions = new Map();
    const sockets = new Map();
    const settled = (targetId) => {
      let entry = this.ready.get(targetId);
      if (!entry) {
        entry = {};
        entry.promise = new Promise((resolve) => (entry.resolve = resolve));
        this.ready.set(targetId, entry);
      }
      return entry;
    };
    this.settled = settled;
    cdp.on((message) => {
      const { method, params, sessionId } = message;
      if (method === 'Target.attachedToTarget') {
        const { sessionId: child, targetInfo, waitingForDebugger } = params;
        // A second session on a target the watch already has (`newPage`'s own).
        if (!waitingForDebugger && this.ready.has(targetInfo.targetId)) return;
        const target = { type: targetInfo.type, url: targetInfo.url, watched: false };
        sessions.set(child, target);
        this.targets.push(target);
        const entry = settled(targetInfo.targetId);
        const send = (name, args) => cdp.send(name, args, child);
        const optional = (name, args) => send(name, args).catch(() => undefined);
        // Sent together: a paused worker may answer only once it is resumed.
        void Promise.all([
          send('Network.enable').then(
            () => (target.watched = true),
            () => undefined,
          ),
          optional('Runtime.enable'),
          optional('Log.enable'),
          optional('Audits.enable'),
          optional('Target.setAutoAttach', {
            autoAttach: true,
            waitForDebuggerOnStart: true,
            flatten: true,
          }),
          optional('Runtime.runIfWaitingForDebugger'),
        ]).then(entry.resolve);
        return;
      }
      const target = sessions.get(sessionId);
      if (!target) return;
      if (method === 'Network.requestWillBeSent') {
        this.requests.push({ target, url: params.request.url });
      } else if (method === 'Network.webSocketCreated') {
        const socket = { target, url: params.url, status: undefined, closed: false };
        sockets.set(params.requestId, socket);
        this.sockets.push(socket);
      } else if (method === 'Network.webSocketHandshakeResponseReceived') {
        const socket = sockets.get(params.requestId);
        if (socket) socket.status = params.response.status;
      } else if (method === 'Network.webSocketClosed') {
        const socket = sockets.get(params.requestId);
        if (socket) socket.closed = true;
      } else if (method === 'Audits.issueAdded') {
        if (params.issue.code !== 'ContentSecurityPolicyIssue') return;
        const issue = params.issue.details.contentSecurityPolicyIssueDetails ?? {};
        const what = issue.blockedURL ?? issue.contentSecurityPolicyViolationType;
        this.violations.push({ target, text: `${issue.violatedDirective} blocked ${what}` });
      } else if (method === 'Log.entryAdded') {
        if (/Content Security Policy/i.test(params.entry.text))
          this.violations.push({ target, text: params.entry.text.slice(0, 200) });
      } else if (method === 'Runtime.exceptionThrown') {
        const details = params.exceptionDetails;
        const text = (details.exception?.description ?? details.text).slice(0, 300);
        this.errors.push({ target, text });
      }
    });
  }
}

/** Open the browser's DevTools socket. */
async function openSocket(url) {
  const socket = new WebSocket(url);
  await new Promise((resolve, reject) => {
    socket.addEventListener('open', resolve, { once: true });
    socket.addEventListener('error', () => reject(new Error('the debugging socket failed')), {
      once: true,
    });
  });
  return { cdp: new Cdp(socket), socket };
}

/** A new tab of the browser behind `cdp`, with the network log on. */
async function openPage(cdp) {
  const { targetId } = await cdp.send('Target.createTarget', { url: 'about:blank' });
  const { sessionId } = await cdp.send('Target.attachToTarget', { targetId, flatten: true });
  const page = new Page(cdp, sessionId);
  page.targetId = targetId;
  await page.send('Page.enable');
  await page.send('Network.enable');
  await page.send('Runtime.enable');
  return page;
}

/** A browser that is already running (a phone's, behind `adb forward`), by the
 * address of its DevTools socket. It is not ours: `close` only disconnects, and
 * `closePage` closes a tab this connection opened. */
export async function connectChrome(url) {
  const { cdp, socket } = await openSocket(url);
  const { product, userAgent } = await cdp.send('Browser.getVersion');
  return {
    cdp,
    version: product,
    userAgent,
    newPage: () => openPage(cdp),
    closePage: (page) => cdp.send('Target.closeTarget', { targetId: page.targetId }),
    async close() {
      socket.close();
    },
  };
}

/** A headless browser process with a fresh profile under `profileDir`. */
function spawnChrome(executablePath, profileDir, rest) {
  mkdirSync(profileDir, { recursive: true });
  const args = [
    '--headless=new',
    `--user-data-dir=${profileDir}`,
    '--no-first-run',
    '--no-default-browser-check',
    '--disable-extensions',
    '--disable-background-networking',
    '--disable-sync',
    '--disable-component-update',
    '--password-store=basic',
    '--use-mock-keychain',
    ...(process.getuid?.() === 0 ? ['--no-sandbox'] : []),
    ...rest,
  ];
  const child = spawn(executablePath, args, { stdio: 'ignore' });
  let exited = false;
  // A run that ends without `close` (a time limit, a signal) takes it along.
  const kill = () => child.kill('SIGKILL');
  process.once('exit', kill);
  child.on('exit', () => {
    exited = true;
    process.removeListener('exit', kill);
  });
  /** Resolves once the process is gone, killing it if it takes too long. */
  const gone = async () => {
    for (let i = 0; i < 100 && !exited; i++) await sleep(50);
    if (!exited) child.kill('SIGKILL');
  };
  return { child, exited: () => exited, gone };
}

/** Start the browser headless on `url` with no DevTools at all, for what a
 * debugger would change. Nothing can be asked of it: the page reports itself. */
export function startChrome(executablePath, profileDir, url, { args = [] } = {}) {
  const { child, gone } = spawnChrome(executablePath, profileDir, [...args, url]);
  return {
    async close() {
      child.kill();
      await gone();
    },
  };
}

/** Start the browser headless with a fresh profile under `profileDir`; `args`
 * are extra command line switches. */
export async function launchChrome(executablePath, profileDir, { args: extra = [] } = {}) {
  const { child, exited, gone } = spawnChrome(executablePath, profileDir, [
    '--remote-debugging-port=0',
    ...extra,
    'about:blank',
  ]);
  const portFile = path.join(profileDir, 'DevToolsActivePort');
  const deadline = Date.now() + 30000;
  // The file can be seen before the browser has written both of its lines.
  const lines = () =>
    existsSync(portFile) ? readFileSync(portFile, 'utf8').trim().split('\n') : [];
  let written = lines();
  while (written.length < 2) {
    if (exited()) throw new Error('the browser exited during startup');
    if (Date.now() > deadline) {
      child.kill('SIGKILL');
      throw new Error('the browser did not open its debugging port');
    }
    await sleep(50);
    written = lines();
  }
  const [port, socketPath] = written;
  const { cdp, socket } = await openSocket(`ws://127.0.0.1:${port}${socketPath}`);
  const { product } = await cdp.send('Browser.getVersion');
  // The browser can take commands before it has opened its first window. A tab
  // asked for by then gets a window of its own, the window the browser opens
  // next takes the later tabs, and none of them ever hides the first.
  await until(async () => {
    const { targetInfos } = await cdp.send('Target.getTargets');
    return targetInfos.some((t) => t.type === 'page' && t.url === 'about:blank');
  }, 'the first window of the browser');
  let watch;
  return {
    executablePath,
    version: product,
    cdp,
    /** Watch every target from now on; call it before the first `newPage`. */
    async watch() {
      watch = new Watch(cdp);
      await cdp.send('Target.setAutoAttach', {
        autoAttach: true,
        waitForDebuggerOnStart: true,
        flatten: true,
      });
      return watch;
    },
    /** A new tab with the network log on. */
    async newPage() {
      const { targetId } = await cdp.send('Target.createTarget', { url: 'about:blank' });
      if (watch) {
        await Promise.race([
          watch.settled(targetId).promise,
          sleep(10000).then(() => {
            throw new Error('the new tab was not attached to the watch');
          }),
        ]);
      }
      const { sessionId } = await cdp.send('Target.attachToTarget', { targetId, flatten: true });
      const page = new Page(cdp, sessionId);
      await page.send('Page.enable');
      await page.send('Network.enable');
      await page.send('Runtime.enable');
      return page;
    },
    async close() {
      try {
        await cdp.send('Browser.close');
      } catch {
        /* already gone */
      }
      socket.close();
      await gone();
    },
  };
}
