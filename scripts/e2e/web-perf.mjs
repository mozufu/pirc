/** Web performance of the release bundle: `node scripts/e2e/web-perf.mjs`
 * (scripts/e2e/README.md, "Web performance"; plans/roadmap.md, M11 step 14).
 *
 *   --target desktop    Chrome of this machine, a 1280x800 window (default)
 *   --target emulated   the same Chrome with a phone's viewport, touch, user
 *                       agent and a slowed CPU: a stand-in, not a phone
 *   --target android    Chrome on the Android phone connected over adb
 *   --runs 3            passes per language
 *   --locales zh-TW,en
 *   --cpu 4             slow-down factor of the emulated target
 *   --busy 100          CPU of other programs (100 is one core) above which a
 *                       pass is waited for and measured again
 *   --out <dir>         where results.json, summary.md and traces go
 *   --build             rebuild the bundle first
 *   --bundle <dir>      measure another built bundle, for a comparison
 *
 * It serves `apps/app/build/web` (built when missing) behind the proxy adapter
 * in front of a real Gateway and nodes, seeds two conversations of 44 messages,
 * and records for each language the start (cold and warm), the bytes sent, and
 * the frames while scrolling, typing, opening and closing the keyboard, while a
 * reply streams and while the language switches. What the numbers mean is at
 * the top of web-perf-frames.mjs. It measures and reports; it fails only when
 * a step could not be carried out.
 */
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { gzipSync } from 'node:zlib';
import {
  FakeLlm,
  PROXY_SECRET,
  binaries,
  buildCurrent,
  headSha,
  makeTempDir,
  removeDir,
  repoRoot,
  sleep,
  startAdapter,
  stopAllProcesses,
  until,
} from './lib.mjs';
import { findChrome, launchChrome } from './browser.mjs';
import { BUNDLE_DIR, staticApp } from './web-static.mjs';
import { PhoneError, openPhone } from './web-perf-android.mjs';
import {
  LIMITS,
  PROBE_URL,
  analyzeTrace,
  intervals,
  missed,
  passLine,
  spread,
  stats,
} from './web-perf-frames.mjs';
import {
  WORK_MARKER,
  seedChat,
  seedWork,
  sessionIdle,
  startPerfStack,
  streamChunks,
} from './web-perf-fixture.mjs';

// ---------------------------------------------------------------------------
// Options

const args = process.argv.slice(2);
const option = (flag, fallback) => (args.includes(flag) ? args[args.indexOf(flag) + 1] : fallback);
const TARGET = option('--target', 'desktop');
const RUNS = Number(option('--runs', '3'));
const LOCALES = option('--locales', 'zh-TW,en').split(',');
const CPU = Number(option('--cpu', '4'));
const BUNDLE = path.resolve(option('--bundle', BUNDLE_DIR));
const OUT = path.resolve(
  option(
    '--out',
    path
      .join(os.tmpdir(), `pirc-web-perf-${TARGET}-${new Date().toISOString().slice(0, 19)}`)
      .replaceAll(':', ''),
  ),
);

/** A phone like the one of the Android profile check (plans/app-ui-f.md). */
const PHONE = { width: 384, height: 760, scale: 3.75, keyboard: 330 };
const PHONE_AGENT =
  'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) ' +
  'Chrome/{major}.0.0.0 Mobile Safari/537.36';
const DESKTOP = { width: 1280, height: 800, scale: 2 };

/** Other programs using more CPU than this (100 is one core) make a pass
 * unreliable: it is measured again. */
const BUSY_PERCENT = Number(option('--busy', '100'));
const BOOT_MS = 90000;
/** No request for this long: the app has what it is going to fetch. */
const QUIET_MS = 2000;

/** Less common characters than the app's own copy holds, as a user's message
 * may: each block of them not yet loaded is a font file. */
const NEW_CHARACTERS = '螃蟹蘿蔔鸚鵡鰻魚檸檬薑黃窯燒麵糰鑰匙蠟燭';

/** What is typed, and sent to start the reply that streams. */
const draftOf = (number) =>
  `turn-${number} 請幫我確認部署腳本 check the logs of node 3，然後回報。`;

// ---------------------------------------------------------------------------
// The machine

/** CPU used by programs that this run did not start, in percent of one core. */
function otherCpu() {
  if (process.platform === 'win32') return { total: 0, top: [] };
  const rows = execFileSync('ps', ['-A', '-o', 'pid=,ppid=,pcpu=,comm='], { encoding: 'utf8' })
    .split('\n')
    .map((line) => /^\s*(\d+)\s+(\d+)\s+([\d.]+)\s+(.*)$/.exec(line))
    .filter(Boolean)
    .map(([, pid, parent, cpu, name]) => ({
      pid: Number(pid),
      parent: Number(parent),
      cpu: Number(cpu),
      name,
    }));
  const ours = new Set([process.pid]);
  for (let grown = true; grown; ) {
    grown = false;
    for (const row of rows) {
      if (ours.has(row.parent) && !ours.has(row.pid)) {
        ours.add(row.pid);
        grown = true;
      }
    }
  }
  const others = rows.filter((row) => !ours.has(row.pid));
  return {
    total: Math.round(others.reduce((sum, row) => sum + row.cpu, 0)),
    top: others
      .sort((a, b) => b.cpu - a.cpu)
      .slice(0, 3)
      .map((row) => `${path.basename(row.name)} ${row.cpu}%`),
  };
}

async function waitForQuietMachine() {
  const deadline = Date.now() + 120000;
  let load = otherCpu();
  while (load.total > BUSY_PERCENT && Date.now() < deadline) {
    console.log(`  waiting: other programs use ${load.total}% CPU (${load.top.join(', ')})`);
    await sleep(5000);
    load = otherCpu();
  }
  return load;
}

const machine = () => ({
  cpu: os.cpus()[0]?.model,
  cores: os.cpus().length,
  memoryGb: Math.round(os.totalmem() / 2 ** 30),
  system: `${process.platform} ${os.release()}`,
});

// ---------------------------------------------------------------------------
// The server side: the bundle as the Web image serves it, and what was sent

const COMPRESSED =
  /^(application\/(javascript|json|wasm)|font\/(otf|ttf)|image\/svg|text\/(css|plain|html))/;

/** The static bundle with the gzip of deploy/docker/web.nginx.conf, counting
 * what goes out. */
function countedBundle(log) {
  const app = staticApp(BUNDLE);
  const cache = new Map();
  return (req, res) => {
    let status;
    let headers;
    app.handler(req, {
      writeHead(code, given) {
        status = code;
        headers = { ...given };
      },
      end(body) {
        const raw = body?.length ?? 0;
        if (
          body &&
          COMPRESSED.test(headers['content-type'] ?? '') &&
          /\bgzip\b/.test(req.headers['accept-encoding'] ?? '')
        ) {
          if (!cache.has(req.url)) cache.set(req.url, gzipSync(body, { level: 1 }));
          body = cache.get(req.url);
          headers['content-encoding'] = 'gzip';
          headers['content-length'] = body.length;
          headers.vary = 'Accept-Encoding';
        }
        log.push({
          path: req.url.split('?')[0],
          bytes: body?.length ?? 0,
          // The app shell's worker copies the build after the first frame,
          // past the HTTP cache (`cache: 'reload'` in web/sw.js).
          copy: req.headers.pragma === 'no-cache',
        });
        res.writeHead(status, headers);
        res.end(body);
      },
    });
  };
}

const KINDS = ['main.dart.js', 'CanvasKit', 'fallback fonts', 'app fonts', 'other files', 'API'];
function kindOf(file) {
  if (file.startsWith('/api/')) return 'API';
  if (file === '/main.dart.js') return 'main.dart.js';
  if (file.startsWith('/canvaskit/')) return 'CanvasKit';
  if (file.startsWith('/fonts/')) return 'fallback fonts';
  if (/\.(ttf|otf|woff2?)$/.test(file)) return 'app fonts';
  return 'other files';
}

/** Bytes of the answers' bodies by kind, of the requests so far. */
function sent(staticLog, apiLog) {
  const by = Object.fromEntries(KINDS.map((kind) => [kind, 0]));
  for (const entry of staticLog) by[kindOf(entry.path)] += entry.bytes;
  for (const entry of apiLog) by.API += entry.bytes;
  by.total = Object.values(by).reduce((sum, value) => sum + value, 0);
  by.workerCopy = staticLog.reduce((sum, entry) => sum + (entry.copy ? entry.bytes : 0), 0);
  return by;
}

async function quiet(server, { limit = 30000 } = {}) {
  const deadline = Date.now() + limit;
  let seen = -1;
  let since = Date.now();
  while (Date.now() < deadline) {
    const now = server.staticLog.length + server.adapter.log.length;
    if (now !== seen) {
      seen = now;
      since = Date.now();
    } else if (Date.now() - since >= QUIET_MS) {
      return true;
    }
    await sleep(100);
  }
  return false;
}

// ---------------------------------------------------------------------------
// The page

/** Turn Flutter's semantics tree on. A phone's engine accepts only a click in
 * the middle of its placeholder, gives up after twenty others, and then waits
 * 300 ms before the tree is on (web_ui semantics_helper.dart), which is inside
 * "first usable" on a phone and on the emulated target. */
const ENABLE_SEMANTICS = `(() => {
  const at = document.querySelector('flt-semantics-placeholder');
  const box = at?.getBoundingClientRect();
  at?.dispatchEvent(new MouseEvent('click',
    { bubbles: true, clientX: box.x + box.width / 2, clientY: box.y + box.height / 2 }));
})()`;

/** Records when the first frame was drawn and when the conversation could be
 * used: its message box and newest message (`marker` is in it) are in the
 * semantics tree, which the loading cover of the Chinese UI keeps them out of. */
const startupProbe = (marker) => `(() => {
  const perf = (window.__perf = {});
  addEventListener('flutter-first-frame', () => {
    perf.firstFrame = performance.now();
    const look = () => {
      ${ENABLE_SEMANTICS};
      const host = document.querySelector('flt-semantics-host');
      const said = () => [...host.querySelectorAll('[aria-label]')]
        .map((n) => n.getAttribute('aria-label')).join(' ') + host.textContent;
      if (host?.querySelector('textarea') && said().includes(${JSON.stringify(marker)})) {
        perf.usable = performance.now();
      } else setTimeout(look, 50);
    };
    look();
  }, { once: true });
})()`;

const FRAME_PROBE = `(() => {
  performance.mark('pirc-perf-begin');
  const stamps = [];
  let on = true;
  window.__frames = () => { on = false; performance.mark('pirc-perf-end'); return stamps; };
  const frame = (now) => { if (!on) return; stamps.push(now); requestAnimationFrame(frame); };
  requestAnimationFrame(frame);
})()
//# sourceURL=${PROBE_URL}`;

const TRACE = [
  'devtools.timeline',
  'disabled-by-default-devtools.timeline',
  'disabled-by-default-devtools.timeline.frame',
  'blink.user_timing',
];

/** Run `action` with a trace and the frame probe on. */
async function measure(context, name, action) {
  const { page, browser } = context;
  const events = [];
  let complete;
  const done = new Promise((resolve) => (complete = resolve));
  const stop = browser.cdp.on((message) => {
    if (message.sessionId !== page.sessionId) return;
    if (message.method === 'Tracing.dataCollected')
      for (const event of message.params.value) events.push(event);
    if (message.method === 'Tracing.tracingComplete') complete();
  });
  await page.send('Tracing.start', {
    transferMode: 'ReportEvents',
    traceConfig: { includedCategories: TRACE, excludedCategories: ['*'] },
  });
  await page.evaluate(FRAME_PROBE);
  let extra;
  let stamps;
  try {
    extra = await action();
  } finally {
    stamps = await page.evaluate('window.__frames()');
    await page.send('Tracing.end');
    await done;
    stop();
  }
  const trace = analyzeTrace(events, { begin: 'pirc-perf-begin', end: 'pirc-perf-end' });
  if (!trace) throw new Error(`${name}: the trace holds no marks`);
  if (trace.work.length === 0) throw new Error(`${name}: the app drew no frame`);
  const { work, ...rest } = trace;
  const result = {
    name,
    work: stats(work),
    interval: stats(intervals(stamps)),
    missed: missed(intervals(stamps)),
    ...rest,
    ...extra,
  };
  result.pass = passLine(result);
  // Keep the trace of a window with a slow task, to find its cause.
  if (result.longestTask > LIMITS[2]) {
    result.trace = `trace-${context.pass}-${name.replaceAll(' ', '-')}.json.gz`;
    writeFileSync(path.join(OUT, result.trace), gzipSync(JSON.stringify(events)));
  }
  console.log(
    `  ${name}: work mean ${result.work.mean} max ${result.work.max} ms, ` +
      `interval mean ${result.interval.mean} max ${result.interval.max} ms, ` +
      `longest task ${result.longestTask} ms`,
  );
  return result;
}

const picture = async (page) => {
  const shot = await page.send('Page.captureScreenshot', { format: 'jpeg', quality: 40 });
  return createHash('sha256').update(shot.data).digest('hex');
};

/** Where the message box and the language rows are, read from the semantics
 * tree of a page that has it on; the measured pages have it off. */
const rectOf = (page, selector, text) =>
  page.evaluate(`(() => {
    ${ENABLE_SEMANTICS};
    const found = [...document.querySelectorAll(${JSON.stringify(selector)})]
      .filter((n) => ${text === undefined ? 'true' : `(n.getAttribute('aria-label') || n.textContent).trim() === ${JSON.stringify(text)}`})
      .map((n) => n.getBoundingClientRect())
      .filter((r) => r.width > 0 && r.height > 0 && r.height < innerHeight / 2)
      .sort((a, b) => a.width * a.height - b.width * b.height)[0];
    return found && { x: found.x + found.width / 2, y: found.y + found.height / 2 };
  })()`);

async function place(page, what, selector, text) {
  return until(() => rectOf(page, selector, text), what, 30000);
}

const go = (page, hash) => page.evaluate(`location.hash = ${JSON.stringify(hash)}`);

/** Where the field, and the send button when `send` names it, are once a draft
 * is typed and the keyboard closed: a message box grows and moves with the
 * focus and the text, so it is found that way. The field is emptied again. */
async function scoutDraft(target, device, box, draft, send) {
  const { page } = device;
  if (target.mobile) await device.openKeyboard(box, device);
  else await device.tap(box);
  await sleep(800);
  await page.send('Input.insertText', { text: draft });
  await sleep(300);
  if (target.mobile) await device.closeKeyboard();
  await sleep(800);
  const found = {
    field: await place(page, 'the field with the draft', 'flt-semantics-host textarea'),
    send: send && (await place(page, 'the send button', 'flt-semantics[role="button"]', send)),
  };
  if (target.mobile) await device.openKeyboard(found.field, device);
  await sleep(800);
  await page.evaluate('document.activeElement.select?.()');
  await sleep(300);
  for (const type of ['rawKeyDown', 'keyUp'])
    await page.send('Input.dispatchKeyEvent', {
      type,
      key: 'Backspace',
      code: 'Backspace',
      windowsVirtualKeyCode: 8,
      nativeVirtualKeyCode: 8,
    });
  // A slow machine takes a while to hand the key to the app.
  await until(
    async () => (await page.evaluate('document.activeElement.value')) === '',
    'the composer to empty after the draft typed to find it',
    15000,
  );
  if (target.mobile) await device.closeKeyboard();
  await sleep(500);
  return found;
}

// ---------------------------------------------------------------------------
// The targets: how each one is opened and touched

/** Chrome of this machine, as a desktop or dressed as a phone. */
function localTarget(chrome, root) {
  const emulated = TARGET === 'emulated';
  const size = emulated ? PHONE : DESKTOP;
  return {
    mobile: emulated,
    async open(locale, pass) {
      const browser = await launchChrome(chrome, path.join(root, `profile-${pass}`), {
        args: [
          `--lang=${locale}`,
          `--accept-lang=${locale}`,
          '--window-size=1400,1000',
          '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
        ],
      });
      const page = await browser.newPage();
      const version = await browser.cdp.send('Browser.getVersion');
      const metrics = (height) =>
        page.send('Emulation.setDeviceMetricsOverride', {
          width: size.width,
          height,
          deviceScaleFactor: size.scale,
          mobile: emulated,
        });
      await metrics(size.height);
      const major = /\/(\d+)\./.exec(version.product)?.[1];
      await page.send('Network.setUserAgentOverride', {
        userAgent: emulated ? PHONE_AGENT.replace('{major}', major) : version.userAgent,
        acceptLanguage: locale,
        ...(emulated ? { platform: 'Linux armv81' } : {}),
      });
      if (emulated) {
        await page.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
        await page.send('Emulation.setCPUThrottlingRate', { rate: CPU });
      }
      const touch = (type, points) =>
        page.send('Input.dispatchTouchEvent', { type, touchPoints: points });
      return {
        browser,
        page,
        async tap(point) {
          if (emulated) {
            await touch('touchStart', [point]);
            await sleep(60);
            await touch('touchEnd', []);
            return;
          }
          for (const type of ['mousePressed', 'mouseReleased'])
            await page.send('Input.dispatchMouseEvent', {
              type,
              ...point,
              button: 'left',
              clickCount: 1,
            });
        },
        /** Scroll the list under `x`: positive `by` shows older messages. */
        scroll: (x, by) =>
          page.send('Input.synthesizeScrollGesture', {
            x,
            y: Math.round(size.height * 0.45),
            yDistance: by,
            speed: emulated ? 1500 : 2000,
            preventFling: false,
            gestureSourceType: emulated ? 'touch' : 'mouse',
          }),
        // An on-screen keyboard is stood in for by a lower viewport while a
        // field has the focus: the engine takes that as the keyboard's inset.
        openKeyboard: async (point, api) => {
          await api.tap(point);
          // A keyboard rises for a field that has the focus; a slow page that
          // got the new height first would see the tap on a moved layout.
          await until(
            () => page.evaluate('["TEXTAREA", "INPUT"].includes(document.activeElement?.tagName)'),
            'the field to take the focus',
            15000,
          );
          await sleep(100);
          await metrics(size.height - PHONE.keyboard);
        },
        closeKeyboard: () => metrics(size.height),
        keyboardShown: async () =>
          (await page.evaluate('visualViewport.height')) < size.height - 100,
        async close() {
          await browser.close();
          removeDir(path.join(root, `profile-${pass}`));
        },
      };
    },
  };
}

/** Chrome on the phone: a new tab per pass, closed and cleared afterwards. */
function phoneTarget(phone) {
  let browser;
  return {
    mobile: true,
    async open(locale, _pass, server) {
      browser ??= await phone.connect();
      phone.reverse(server.adapter.port);
      const page = await browser.newPage();
      await page.send('Network.setUserAgentOverride', {
        userAgent: browser.userAgent,
        acceptLanguage: locale,
      });
      await page.goto(`${server.adapter.url}/e2e-blank`);
      await phone.calibrate(page);
      const full = () => page.evaluate('[innerWidth, innerHeight]');
      return {
        browser,
        page,
        tap: async (point) => phone.tap(point),
        async scroll(x, by) {
          const [, height] = await full();
          const middle = height * 0.45;
          const half = Math.min(Math.abs(by), height * 0.5) / 2;
          const sign = Math.sign(by);
          phone.swipe({ x, y: middle - sign * half }, { x, y: middle + sign * half }, 160);
          await sleep(350);
        },
        openKeyboard: async (point) => phone.tap(point),
        closeKeyboard: async () => {
          if (phone.keyboardShown()) phone.back();
        },
        keyboardShown: async () => phone.keyboardShown(),
        async close() {
          await page
            .send('Storage.clearDataForOrigin', {
              origin: server.adapter.url,
              storageTypes: 'all',
            })
            .catch(() => undefined);
          await browser.closePage(page).catch(() => undefined);
          phone.unreverse(server.adapter.port);
        },
      };
    },
  };
}

// ---------------------------------------------------------------------------
// One pass: one language, every scenario once

async function startServer(stack) {
  const staticLog = [];
  const counted = countedBundle(staticLog);
  const adapter = await startAdapter({
    gateway: stack.base,
    proxySecret: PROXY_SECRET,
    originOf: 'own',
    fallback: (req, res) => {
      if (req.url !== '/e2e-blank') return counted(req, res);
      res.writeHead(200, { 'content-type': 'text/html' });
      res.end('<!doctype html><meta name="viewport" content="width=device-width"><title>.</title>');
    },
  });
  return { adapter, staticLog };
}

/** One load of the conversation, timed from the navigation. */
async function start(device, server, load) {
  const { page } = device;
  server.staticLog.length = 0;
  server.adapter.log.length = 0;
  await load();
  const times = await until(
    async () => {
      const perf = await page.evaluate('window.__perf').catch(() => undefined);
      return perf?.usable !== undefined ? perf : undefined;
    },
    'the first usable screen',
    BOOT_MS,
  );
  const atUsable = sent(server.staticLog, server.adapter.log);
  await quiet(server);
  // The app shell's worker copies the build after the first frame.
  await page.evaluate(
    'Promise.race([navigator.serviceWorker.ready, new Promise((r) => setTimeout(r, 20000))]).then(() => 0)',
  );
  await quiet(server);
  return {
    firstFrameMs: Math.round(times.firstFrame),
    usableMs: Math.round(times.usable),
    bytesAtUsable: atUsable,
    bytesSettled: sent(server.staticLog, server.adapter.log),
  };
}

async function pass(target, stack, llm, seeds, locale, label, number) {
  const draft = draftOf(number);
  const server = await startServer(stack);
  let device;
  try {
    device = await target.open(locale, label, server);
    const { page, browser } = device;
    const workHash = `#/work?open=${seeds.work.sessionId}`;
    const warnings = [];
    const listen = browser.cdp.on((message) => {
      if (message.sessionId !== page.sessionId || message.method !== 'Runtime.consoleAPICalled')
        return;
      const text = message.params.args.map((a) => a.value ?? '').join(' ');
      if (/CPU-only|WebGL/i.test(text)) warnings.push(text.slice(0, 200));
    });

    // Start: cold on an origin the browser has never seen, then warm.
    const { identifier } = await page.send('Page.addScriptToEvaluateOnNewDocument', {
      source: startupProbe(seeds.work.marker),
    });
    const cold = await start(device, server, () =>
      page.goto(`${server.adapter.url}/${workHash}`, { timeout: BOOT_MS }),
    );
    const warm = await start(device, server, () => page.reload({ timeout: BOOT_MS }));

    // Where things are, from pages whose semantics tree is turned on once they
    // have loaded: on a phone, a tree that was on from the first frame gives one
    // textarea over the whole screen instead of the message box.
    await page.send('Page.removeScriptToEvaluateOnNewDocument', { identifier });
    const load = async (hash) => {
      await go(page, hash);
      await page.reload({ timeout: BOOT_MS });
      await quiet(server);
      await sleep(1000);
    };
    const sendLabel = locale === 'en' ? 'Send' : '送出';
    // Where to tap to start typing. On a phone the box at rest is one row with
    // the send button, and its semantics node is not its size then (it covers
    // the screen), so the row is read from the button.
    const restingBox = async (what) => {
      if (!target.mobile) return place(page, what, 'flt-semantics-host textarea');
      await page.evaluate('document.activeElement?.blur()');
      await sleep(2000);
      const send = await place(page, what, 'flt-semantics[role="button"]', sendLabel);
      // Right of the middle: should the box have grown again, its second row
      // has the model and approval buttons on the left.
      return { x: (await page.evaluate('innerWidth')) * 0.65, y: send.y };
    };
    const spots = {};
    await load(workHash);
    spots.workBox = await restingBox("the session's message box");
    spots.work = await scoutDraft(target, device, spots.workBox, draft, sendLabel);
    await load(`#/chat?open=pot:${seeds.chat.potId}`);
    spots.chatBox = await restingBox("the pot's message box");
    spots.chat = await scoutDraft(target, device, spots.chatBox, draft);
    await load('#/settings/general');
    const other = locale === 'en' ? '繁體中文' : 'English';
    spots.language = await place(page, `the ${other} row`, 'flt-semantics', other);
    await load(workHash);

    const renderer = await page.evaluate(`(() => {
      const gl = document.createElement('canvas').getContext('webgl2');
      const info = gl?.getExtension('WEBGL_debug_renderer_info');
      return info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : 'no WebGL';
    })()`);
    const screen = await page.evaluate(
      '({ width: innerWidth, height: innerHeight, scale: devicePixelRatio, language: navigator.language })',
    );

    const context = { ...device, server, pass: label };
    const scenarios = [];
    const changed = async (name, before) => {
      if ((await picture(page)) === before) throw new Error(`${name}: the screen did not change`);
    };

    const scrolling = async (name, box) => {
      const before = await picture(page);
      scenarios.push(
        await measure(context, name, async () => {
          for (const by of [500, 500, 500]) {
            await device.scroll(box.x, by);
            await sleep(200);
          }
          await changed(name, before);
          for (const by of [-500, -500, -500]) {
            await device.scroll(box.x, by);
            await sleep(200);
          }
          await sleep(400);
        }),
      );
      // Back to the newest message.
      for (let i = 0; i < 2; i++) await device.scroll(box.x, -900);
      await sleep(800);
    };

    const typing = async (name, box) => {
      if (target.mobile) await device.openKeyboard(box, device);
      else await device.tap(box);
      await sleep(800);
      if (target.mobile && !(await device.keyboardShown()))
        throw new Error(`${name}: the keyboard did not open`);
      scenarios.push(
        await measure(context, name, async () => {
          for (const character of draft) {
            await page.send('Input.insertText', { text: character });
            await sleep(60);
          }
          await sleep(400);
          const typed = await page.evaluate('document.activeElement?.value ?? ""');
          if (!typed.includes(draft)) throw new Error(`${name}: the draft did not arrive`);
        }),
      );
    };

    const keyboard = async (name, box) => {
      if (!target.mobile) return;
      scenarios.push(
        await measure(context, name, async () => {
          let closed = 0;
          let opened = 0;
          for (let cycle = 0; cycle < 3; cycle++) {
            await device.closeKeyboard();
            await sleep(700);
            if (!(await device.keyboardShown())) closed++;
            await device.openKeyboard(box, device);
            await sleep(700);
            if (await device.keyboardShown()) opened++;
          }
          if (closed !== 3 || opened !== 3)
            throw new Error(`${name}: it closed ${closed} and opened ${opened} times of 3`);
          return { cycles: 3 };
        }),
      );
      await device.closeKeyboard();
      await sleep(700);
    };

    // The Work session.
    await scrolling('work scroll', spots.workBox);
    await typing('work typing', spots.workBox);
    await keyboard('work keyboard', spots.work.field);

    // Send the draft: the reply streams into the conversation.
    let before = await picture(page);
    llm.push({ chunks: streamChunks(number), everyMs: 40 });
    const asked = llm.requests.length;
    scenarios.push(
      await measure(context, 'reply streams', async () => {
        await device.tap(spots.work.send);
        await until(() => llm.requests.length > asked, 'the draft to be sent', 20000);
        await sessionIdle(stack.client, seeds.work.sessionId);
        await sleep(600);
        await changed('reply streams', before);
      }),
    );
    // The newest message of the next pass's start.
    seeds.work.marker = draft;

    // Characters the page may not have loaded a font for yet.
    const focused = await page.evaluate('document.activeElement?.tagName === "TEXTAREA"');
    const field = focused ? spots.work.field : spots.workBox;
    if (target.mobile) await device.openKeyboard(field, device);
    else if (!focused) await device.tap(field);
    await sleep(800);
    scenarios.push(
      await measure(context, 'typing new characters', async () => {
        for (const character of NEW_CHARACTERS) {
          await page.send('Input.insertText', { text: character });
          await sleep(120);
        }
        await sleep(600);
        const typed = await page.evaluate('document.activeElement?.value ?? ""');
        if (!typed.includes(NEW_CHARACTERS))
          throw new Error('typing new characters: the text did not arrive');
      }),
    );
    if (target.mobile) await device.closeKeyboard();
    await sleep(500);

    // The pot's thread.
    await go(page, `#/chat?open=pot:${seeds.chat.potId}`);
    await quiet(server);
    await scrolling('chat scroll', spots.chatBox);
    await typing('chat typing', spots.chatBox);
    await keyboard('chat keyboard', spots.chat.field);

    // The language: from the settings row, and back to the session.
    await go(page, '#/settings/general');
    await sleep(1500);
    before = await picture(page);
    scenarios.push(
      await measure(context, 'language switch', async () => {
        await device.tap(spots.language);
        await quiet(server);
        await changed('language switch', before);
        await go(page, workHash);
        await sleep(1500);
      }),
    );
    listen();
    const version = browser.version;
    return { locale, label, version, renderer, screen, warnings, cold, warm, scenarios };
  } finally {
    await device?.close();
    await server.adapter.stop().catch(() => undefined);
  }
}

// ---------------------------------------------------------------------------
// The report

const range = (values) => {
  const s = spread(values);
  if (!s) return '-';
  return s.min === s.max ? `${s.median}` : `${s.median} (${s.min}..${s.max})`;
};
const table = (head, rows) =>
  [head, head.map(() => '---'), ...rows].map((row) => `| ${row.join(' | ')} |`).join('\n');
const MB = (bytes) => Math.round(bytes / 1e4) / 100;

function summarize(meta, passes, discarded) {
  const lines = [
    `# Web performance, target ${meta.target}`,
    '',
    ...Object.entries(meta).map(
      ([key, value]) => `- ${key}: ${typeof value === 'object' ? JSON.stringify(value) : value}`,
    ),
    `- passes discarded for a busy machine: ${discarded}`,
  ];
  for (const locale of [...new Set(passes.map((p) => p.locale))]) {
    const own = passes.filter((p) => p.locale === locale);
    const over = own.filter((p) => p.busy).length;
    lines.push(
      '',
      `## ${locale}, ${own.length} passes${over ? ` (${over} on a busy machine)` : ''}`,
      '',
      'Median (lowest..highest) over the passes; the counts "over 16.7/33/50" are sums of all passes.',
      'Times in ms, bytes in MB of response bodies (static files gzipped as the Web image sends them).',
      '',
      table(
        [
          'start',
          'first frame',
          'first usable',
          ...KINDS,
          'total at usable',
          'total settled',
          'of it, the worker copy',
        ],
        ['cold', 'warm'].map((kind) => [
          kind,
          range(own.map((p) => p[kind].firstFrameMs)),
          range(own.map((p) => p[kind].usableMs)),
          ...KINDS.map((name) => range(own.map((p) => MB(p[kind].bytesAtUsable[name])))),
          range(own.map((p) => MB(p[kind].bytesAtUsable.total))),
          range(own.map((p) => MB(p[kind].bytesSettled.total))),
          range(own.map((p) => MB(p[kind].bytesSettled.workerCopy))),
        ]),
      ),
      '',
      table(
        [
          'scenario',
          'frames',
          'work mean',
          'work p95',
          'work max',
          'GPU per frame',
          'interval mean',
          'interval p50',
          'interval p95',
          'interval max',
          'missed refreshes',
          `intervals over ${LIMITS.join('/')}`,
          `tasks over ${LIMITS.join('/')}`,
          'longest task',
          'font fetches',
          'passes: work',
          'passes: interval',
        ],
        [...new Set(own.flatMap((p) => p.scenarios.map((s) => s.name)))].map((name) => {
          const all = own.map((p) => p.scenarios.find((s) => s.name === name)).filter(Boolean);
          const sum = (pick) => LIMITS.map((_, i) => all.reduce((n, s) => n + pick(s)[i], 0));
          const passed = (reading) => `${all.filter((s) => s.pass[reading]).length}/${all.length}`;
          return [
            name,
            range(all.map((s) => s.work.count)),
            range(all.map((s) => s.work.mean)),
            range(all.map((s) => s.work.p95)),
            range(all.map((s) => s.work.max)),
            range(all.map((s) => s.gpuPerFrame)),
            range(all.map((s) => s.interval.mean)),
            range(all.map((s) => s.interval.p50)),
            range(all.map((s) => s.interval.p95)),
            range(all.map((s) => s.interval.max)),
            range(all.map((s) => s.missed)),
            sum((s) => s.interval.over).join('/'),
            sum((s) => s.longTaskCounts).join('/'),
            range(all.map((s) => s.longestTask)),
            range(all.map((s) => s.fonts.length)),
            passed('work'),
            passed('interval'),
          ];
        }),
      ),
    );
    const slow = own.flatMap((p) =>
      p.scenarios.flatMap((s) =>
        s.longTasks
          .filter((t) => t.ms > LIMITS[1])
          .map((t) => `- ${p.label} ${s.name}: ${t.ms} ms at ${t.at} ms: ${t.what}`),
      ),
    );
    if (slow.length) lines.push('', `Tasks over ${LIMITS[1]} ms:`, '', ...slow);
  }
  return lines.join('\n') + '\n';
}

// ---------------------------------------------------------------------------

async function main() {
  if (!['desktop', 'emulated', 'android'].includes(TARGET))
    throw new Error(`unknown --target ${TARGET}: desktop, emulated or android`);
  // The phone first: nothing is built for a run that cannot happen.
  const phone = TARGET === 'android' ? await openPhone() : undefined;
  const chrome = phone ? undefined : findChrome();
  if (!phone && !chrome) throw new Error('no Chrome or Chromium found (PIRC_E2E_CHROME names one)');

  if (args.includes('--build') || !existsSync(path.join(BUNDLE, 'main.dart.js')))
    execFileSync('apps/app/tool/build_web.sh', [], { cwd: repoRoot, stdio: 'inherit' });
  const bins = process.env.PIRC_E2E_SKIP_BUILD ? binaries() : buildCurrent();
  mkdirSync(OUT, { recursive: true });

  const llm = await new FakeLlm().start();
  const root = makeTempDir('perf');
  let stack;
  const passes = [];
  let discarded = 0;
  try {
    stack = await startPerfStack({ root, bins, llm });
    const seeds = {
      work: { ...(await seedWork(stack)), marker: WORK_MARKER },
      chat: await seedChat(stack),
    };
    console.log(`seeded ${seeds.work.messages} session and ${seeds.chat.messages} thread messages`);
    const target = phone ? phoneTarget(phone) : localTarget(chrome, root);
    let count = 0;
    for (let run = 1; run <= RUNS; run++) {
      for (const locale of LOCALES) {
        for (let attempt = 1; ; attempt++) {
          const before = await waitForQuietMachine();
          const label = `${TARGET}-${locale}-${++count}`;
          console.log(`pass ${run}/${RUNS} ${locale} (other programs: ${before.total}% CPU)`);
          const result = await pass(target, stack, llm, seeds, locale, label, count);
          const after = otherCpu();
          result.otherCpu = { before, after };
          result.busy = Math.max(before.total, after.total) > BUSY_PERCENT;
          if (!result.busy || attempt === 3) {
            passes.push(result);
            break;
          }
          discarded++;
          console.log(`  discarded: other programs used ${after.total}% CPU (${after.top})`);
        }
      }
    }
  } catch (error) {
    if (stack) console.log(stack.logs());
    console.log(`kept ${root}`);
    throw error;
  } finally {
    await stack?.stop();
    await llm.stop();
    await stopAllProcesses();
    await phone?.close();
  }
  removeDir(root);

  const bundleFile = (name) => readFileSync(path.join(BUNDLE, name));
  const meta = {
    target: TARGET,
    date: new Date().toISOString(),
    browser: passes[0].version,
    renderer: passes[0].renderer,
    screen: passes[0].screen,
    ...(TARGET === 'emulated' ? { emulated: `${CPU}x CPU slow-down, not a phone` } : {}),
    ...(phone ? { phone: `${phone.model}, Android ${phone.android}` } : {}),
    machine: machine(),
    commit: headSha(),
    bundleVersion: JSON.parse(bundleFile('version.json')).version,
    mainJsSha256: createHash('sha256')
      .update(bundleFile('main.dart.js'))
      .digest('hex')
      .slice(0, 16),
    conversationMessages: 44,
    warnings: [...new Set(passes.flatMap((p) => p.warnings))],
  };
  writeFileSync(
    path.join(OUT, 'results.json'),
    JSON.stringify({ meta, passes, discarded }, null, 1),
  );
  const summary = summarize(meta, passes, discarded);
  writeFileSync(path.join(OUT, 'summary.md'), summary);
  console.log('\n' + summary);
  console.log(`results: ${OUT}`);
}

try {
  await main();
  process.exit(0);
} catch (error) {
  console.error(error instanceof PhoneError ? error.message : error);
  await stopAllProcesses();
  process.exit(1);
}
