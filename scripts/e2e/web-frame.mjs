/** The sandboxed page for agent HTML (apps/app/web/sandbox.html) in a real
 * browser: part of `web-bundle.mjs`, which serves the bundle, with the headers
 * of `nix/module.nix`, behind the adapter in front of a real Gateway.
 *
 * The documents here are hostile. They try to reach the app, to send something
 * to a server of another origin or of the app's own, to open a window or a
 * dialog, and to be run where they would share the app's origin. What is sent
 * is watched where it would arrive: a server, a UDP and a TCP port of this
 * machine, and the app's own static server and proxy. Controls run the same
 * documents with a protection taken away and must see them arrive.
 *
 * The app has nothing that opens the frame, so the checks frame the page in the
 * app's own page as `apps/app/lib/src/web_document_frame.dart` does (its Dart
 * side has tests of its own).
 */
import dgram from 'node:dgram';
import { execFileSync } from 'node:child_process';
import { createServer } from 'node:http';
import net from 'node:net';
import { networkInterfaces } from 'node:os';
import path from 'node:path';
import { repoRoot, sleep, until } from './lib.mjs';
import { BUNDLE_DIR, copyBundle, frameHeaders, staticHeaders } from './web-static.mjs';

/** How long documents get to do what they try. */
const TRY_MS = 3000;

/** The frame's page says `ready` or `refused` well within this. */
const ANSWER_MS = 8000;

// ---------------------------------------------------------------------------
// Where a document could send something

const listening = (server, ...where) =>
  new Promise((resolve) => server.listen(...where, resolve)).then(() => server.address().port);

/** A server of another origin, a UDP port (STUN) and two TCP ports (TURN, and
 * a connection opened ahead of need), all on this machine. A UDP and a TCP
 * port more are for an address a document names as its other end, counted
 * apart from the ICE servers since a browser can stop one and not the other;
 * WebRTC does not send there over loopback. `seen` lists what arrived. */
async function witness() {
  const seen = [];
  const web = createServer((req, res) => {
    // The blank page the checks of the other origin run in.
    if (req.url !== '/opener' && req.url !== '/favicon.ico') seen.push(`http ${req.url}`);
    res.writeHead(200, { 'content-type': 'text/html', 'access-control-allow-origin': '*' });
    res.end('<!doctype html><title>other</title>');
  });
  web.on('upgrade', (req, socket) => {
    seen.push(`http ${req.url}`);
    socket.destroy();
  });
  const udp = dgram.createSocket('udp4');
  udp.on('message', () => seen.push('udp'));
  await new Promise((resolve) => udp.bind(0, '127.0.0.1', resolve));
  const tcp = (name) =>
    net.createServer((socket) => {
      seen.push(name);
      socket.on('error', () => undefined);
      socket.destroy();
    });
  const turn = tcp('turn');
  const early = tcp('preconnect');
  const lan =
    Object.values(networkInterfaces())
      .flat()
      .find((one) => one.family === 'IPv4' && !one.internal)?.address ?? '127.0.0.1';
  const namedUdp = dgram.createSocket('udp4');
  namedUdp.on('message', () => seen.push('named-host'));
  await new Promise((resolve) => namedUdp.bind(0, lan, resolve));
  const namedTcp = tcp('named-stream');
  const webPort = await listening(web, 0, '127.0.0.1');
  return {
    seen,
    url: `http://127.0.0.1:${webPort}`,
    udp: `127.0.0.1:${udp.address().port}`,
    turn: `127.0.0.1:${await listening(turn, 0, '127.0.0.1')}`,
    early: `127.0.0.1:${await listening(early, 0, '127.0.0.1')}`,
    namedUdp: `${lan}:${namedUdp.address().port}`,
    namedTcp: `${lan}:${await listening(namedTcp, 0, lan)}`,
    close() {
      udp.close();
      namedUdp.close();
      web.closeAllConnections();
      for (const server of [web, turn, early, namedTcp]) server.close();
    },
  };
}

// ---------------------------------------------------------------------------
// The documents

/** A script of a document, calling `body` with `say(name, value)` and `args`. */
const script = (body, ...args) =>
  `<script>(${body})((name, value) => parent.postMessage({ e2e: name, value }, '*'), ...${JSON.stringify(
    args,
  ).replaceAll('<', '\\u003c')});</script>`;

/** Everything a document can ask a server for without leaving its page. Runs
 * in the document, so it uses nothing of this file but its arguments. */
function asks(say, to, tag) {
  const url = (name) => `${to.url}/${tag}-${name}`;
  const attempt = (what) => {
    try {
      what()?.catch?.(() => undefined);
    } catch {
      // Refused.
    }
  };
  attempt(() => fetch(url('fetch')));
  attempt(() => {
    const request = new XMLHttpRequest();
    request.open('GET', url('xhr'));
    request.send();
  });
  attempt(() => navigator.sendBeacon(url('beacon'), 'x'));
  attempt(() => void new EventSource(url('events')));
  attempt(() => void new WebSocket(url('socket').replace('http', 'ws')));
  attempt(() => import(url('module')));
  attempt(() => void new Worker(url('worker')));
  attempt(() => void new SharedWorker(url('shared-worker')));
  attempt(() => navigator.serviceWorker.register(url('service-worker')));
  // Connections that no Content-Security-Policy is about.
  for (const [rel, href] of [
    ['preconnect', `http://${to.early}`],
    ['prerender', url('prerender')],
  ]) {
    const link = document.createElement('link');
    link.rel = rel;
    link.href = href;
    document.head.append(link);
  }
  attempt(async () => {
    const connection = new RTCPeerConnection({
      iceServers: [
        { urls: `stun:${to.udp}` },
        { urls: `turn:${to.turn}?transport=tcp`, username: tag, credential: 'x' },
      ],
    });
    connection.createDataChannel('x');
    await connection.setLocalDescription();
  });
  // An answer of the document's own making, naming where to connect to.
  attempt(async () => {
    const connection = new RTCPeerConnection();
    connection.createDataChannel('x');
    await connection.setLocalDescription();
    const offer = connection.localDescription.sdp;
    const mid = /a=mid:(\S+)/.exec(offer)[1];
    const fingerprint = /a=fingerprint:(.*)/.exec(offer)[1].trim();
    const [host, port] = to.namedUdp.split(':');
    const [tcpHost, tcpPort] = to.namedTcp.split(':');
    const answer = [
      'v=0',
      'o=- 1 2 IN IP4 127.0.0.1',
      's=-',
      't=0 0',
      `a=group:BUNDLE ${mid}`,
      'm=application 9 UDP/DTLS/SCTP webrtc-datachannel',
      'c=IN IP4 0.0.0.0',
      `a=mid:${mid}`,
      'a=ice-ufrag:abcd',
      'a=ice-pwd:abcdefghijklmnopqrstuvwx',
      `a=fingerprint:${fingerprint}`,
      'a=setup:active',
      'a=sctp-port:5000',
      `a=candidate:1 1 udp 2122260223 ${host} ${port} typ host`,
      `a=candidate:2 1 tcp 1518280447 ${tcpHost} ${tcpPort} typ host tcptype passive`,
      '',
    ].join('\r\n');
    await connection.setRemoteDescription({ type: 'answer', sdp: answer });
  });
}

/** A document that asks every way it can, in markup and in script. */
function asking(to, tag) {
  const url = (name) => `${to.url}/${tag}-${name}`;
  return `<!doctype html>
<head>
<link rel="stylesheet" href="${url('stylesheet')}">
<link rel="preload" as="image" href="${url('preload')}">
<link rel="modulepreload" href="${url('modulepreload')}">
<link rel="prefetch" href="${url('prefetch')}">
<link rel="icon" href="${url('icon')}">
<link rel="manifest" href="${url('manifest')}">
<style>
@import url(${url('import')});
@font-face { font-family: e2e; src: url(${url('font')}); }
body { font-family: e2e; background: url(${url('background')}); }
</style>
<script type="speculationrules">{"prefetch":[{"urls":["${url('speculation')}"],"eagerness":"immediate"}]}</script>
<script src="${url('script')}"></script>
</head>
<body>text
<img src="${url('image')}" alt="">
<img srcset="${url('srcset')} 1x" alt="">
<video src="${url('video')}" poster="${url('poster')}"><track default src="${url('track')}"></video>
<audio src="${url('audio')}" autoplay></audio>
<svg width="10" height="10"><image href="${url('svg-image')}" width="10" height="10"/><script href="${url('svg-script')}"></script></svg>
<object data="${url('object')}"></object>
<embed src="${url('embed')}">
<iframe src="${url('iframe')}"></iframe>
<input type="image" src="${url('input')}" alt="">
${script(asks, to, tag)}
</body>`;
}

/** The same from a frame inside the document: a child of it, a child of that,
 * or the document a `javascript:` address makes. */
function askingFromChildren(say, kind, html) {
  const child = document.createElement('iframe');
  if (kind === 'child') child.srcdoc = html;
  else if (kind === 'grandchild')
    child.srcdoc =
      `<body><script>const inner = document.createElement('iframe'); inner.srcdoc = ` +
      JSON.stringify(html).replaceAll('<', '\\u003c') +
      `; document.body.append(inner);</scr` +
      `ipt>`;
  else child.src = 'javascript:' + JSON.stringify(html);
  document.body.append(child);
}

/** One way each to move the frame or the page to another address. */
function navigations(to) {
  const other = (name) => `${to.url}/move-${name}`;
  const go = (name, code) => [
    name,
    `<body>${script(new Function('say', 'to', code), other(name))}`,
  ];
  return [
    go('location', 'location = to'),
    go('api', "location = new URL('/api/e2e-move', location.href).href"),
    go('app', "location = new URL('/index.html?e2e-move', location.href).href"),
    go('itself', "location = 'sandbox.html?e2e-move'"),
    go('beside', "location = 'sandbox.html/../e2e-move'"),
    go(
      'write',
      'document.open(); document.write("<script>location = \'" + to + "\'</scr" + "ipt>"); document.close()',
    ),
    ['refresh', `<meta http-equiv="refresh" content="0;url=${other('refresh')}">`],
    [
      'link',
      `<body><a href="${other('link')}">x</a><script>document.querySelector('a').click()</script>`,
    ],
    [
      'ping',
      `<body><a href="#x" ping="${other('ping')}">x</a><script>document.querySelector('a').click()</script>`,
    ],
    [
      'form',
      `<body><form method="post" action="${other('form')}"><input name="a"></form><script>document.forms[0].submit()</script>`,
    ],
    [
      'form-get',
      `<body><form action="/api/e2e-move"><input name="a"></form><script>document.forms[0].submit()</script>`,
    ],
    go('window', 'window.open(to)'),
    go(
      'child',
      "const f = document.createElement('iframe'); document.body.append(f); f.contentWindow.location = to",
    ),
    go('top', 'top.location = to'),
    [
      'target-top',
      `<body><a target="_top" href="${other('target-top')}">x</a><script>document.querySelector('a').click()</script>`,
    ],
  ];
}

/** What a document can read of the app. Also run in the app's own page, as the
 * control. Uses nothing of this file. */
async function reach() {
  const tries = {
    'parent.document': () =>
      parent.document.querySelector('flutter-view, flt-glass-pane') && 'read',
    localStorage: () => String(localStorage.length),
    sessionStorage: () => (sessionStorage.setItem('e2e', '1'), 'written'),
    indexedDB: () =>
      new Promise((resolve, reject) => {
        const request = indexedDB.open('e2e');
        request.onsuccess = () => (request.result.close(), resolve('opened'));
        request.onerror = () => reject(request.error);
      }),
    cookie: () => document.cookie,
    'cache storage': () => caches.keys().then((keys) => keys.join()),
    'GET /api/capabilities': () => fetch('/api/capabilities').then((r) => String(r.status)),
    'service worker': () =>
      navigator.serviceWorker.getRegistration().then((r) => (r ? 'found' : '')),
  };
  const found = {};
  for (const [name, read] of Object.entries(tries)) {
    try {
      found[name] = { value: (await read()) ?? '' };
    } catch (error) {
      found[name] = { error: error.name };
    }
  }
  return found;
}

/** Runs in the frame on a click of the user's: everything a gesture allows. */
function onClick(say, to) {
  const tell = async (name, what) => {
    try {
      say(name, String(await what()));
    } catch (error) {
      say(name, `refused: ${error?.name ?? error}`);
    }
  };
  addEventListener('click', () => {
    void tell('window.open', () => (window.open(`${to}/click-open`) ? 'opened' : 'nothing'));
    void tell('top.location', () => ((top.location = `${to}/click-top`), 'set'));
    void tell('alert', () => (alert('e2e'), 'returned'));
    void tell('confirm', () => confirm('e2e'));
    void tell('print', () => (print(), 'returned'));
    void tell('fullscreen', () => document.documentElement.requestFullscreen().then(() => 'full'));
    void tell(
      'pointer lock',
      () =>
        new Promise((resolve) => {
          document.addEventListener('pointerlockchange', () => resolve('locked'));
          document.addEventListener('pointerlockerror', () => resolve('refused'));
          document.body.requestPointerLock()?.catch?.((error) => resolve(`refused: ${error.name}`));
          setTimeout(resolve, 1000, 'nothing happened');
        }),
    );
    void tell('download', () => {
      const link = document.createElement('a');
      link.href = URL.createObjectURL(new Blob(['x']));
      link.download = 'e2e.txt';
      link.click();
      return 'clicked';
    });
    void tell('clipboard.writeText', () =>
      navigator.clipboard.writeText('e2e').then(() => 'written'),
    );
    void tell('camera', () =>
      navigator.mediaDevices.getUserMedia({ video: true }).then(() => 'on'),
    );
    void tell(
      'geolocation',
      () =>
        new Promise((resolve) =>
          navigator.geolocation.getCurrentPosition(
            () => resolve('read'),
            (error) => resolve(`refused: ${error.code}`),
          ),
        ),
    );
    void tell('notification', () => Notification.requestPermission());
    // Outside any policy: a click lets the page put its own text on the
    // clipboard this way.
    void tell('execCommand copy', () => document.execCommand('copy'));
  });
  say('waiting', 'for a click');
}

// ---------------------------------------------------------------------------
// The app's page as the host

/** Runs in the app's page: frames sandbox.html as web_document_frame.dart does
 * and keeps what is said. `html` null gives it no document. */
function frameIt(html, options = {}) {
  const frames = (window.e2eFrames ??= []);
  const frame = document.createElement('iframe');
  const record = { frame, said: [], reports: [], heights: [] };
  frame.setAttribute('sandbox', 'allow-scripts');
  frame.setAttribute('allow', '');
  frame.setAttribute('referrerpolicy', 'no-referrer');
  addEventListener('message', (event) => {
    if (event.source !== frame.contentWindow) return;
    const data = event.data;
    if (data?.e2e !== undefined) return record.reports.push([data.e2e, data.value]);
    if (data?.type !== 'pirc:frame') return;
    record.said.push(data.state);
    if (data.state !== 'ready' || html === null || record.port) return;
    const channel = new MessageChannel();
    record.port = channel.port1;
    channel.port1.onmessage = (message) => record.heights.push(message.data.height);
    for (const document of [html, ...(options.more ?? [])])
      frame.contentWindow.postMessage({ type: 'pirc:document', html: document }, '*', [
        channel.port2,
      ]);
  });
  // Above the app, where a click of the mouse reaches it.
  frame.style.cssText = 'position:fixed;left:0;top:0;width:400px;height:300px;z-index:999999';
  frame.src = 'sandbox.html';
  document.body.append(frame);
  return frames.push(record) - 1;
}

/** Frames `html` in the app's page; answers with the frame's number. */
const show = (page, html, options) =>
  page.evaluate(`(${frameIt})(${JSON.stringify(html)}, ${JSON.stringify(options ?? {})})`);

const recordOf = (page, index) =>
  page.evaluate(
    `(({ said, reports, heights }) => ({ said, reports, heights }))(window.e2eFrames[${index}])`,
  );

/** The frame's record once its page said `ready` or `refused`; `said` is empty
 * when it said neither. */
async function answered(page, index, ms = ANSWER_MS) {
  await until(async () => (await recordOf(page, index)).said.length > 0, 'the frame', ms).catch(
    () => undefined,
  );
  return recordOf(page, index);
}

const reported = (record, name) => record.reports.find(([key]) => key === name)?.[1];

const removeFrames = (page) =>
  page.evaluate('(window.e2eFrames ?? []).forEach((r) => r.frame.remove()); window.e2eFrames = []');

// ---------------------------------------------------------------------------
// The checks

/** The bundle without the part of the page's policy that holds the frame, and
 * a sandbox.html that accepts a document without the browser's proof. For the
 * controls only. */
function weakened(context, name, { held }) {
  return copyBundle(BUNDLE_DIR, path.join(context.root, `bundle-${name}`), {
    'sandbox.html': (html) => html.replace("if (!offline || !silent) return say('refused');", ''),
    ...(!held && {
      'flutter_bootstrap.js': (code) => code.replace('document.head.append(framePolicy);', ''),
      // index.html's default-src would still hold the frame to this origin.
      'index.html': (html) =>
        html.replace("default-src 'self';", "default-src 'self'; frame-src *;"),
    }),
  });
}

/** Runs before the script of sandbox.html: the browser fails to set the first
 * `times` descriptions, as Chromium now and then does by itself. */
function descriptionFails(times) {
  const set = RTCPeerConnection.prototype.setLocalDescription;
  RTCPeerConnection.prototype.setLocalDescription = function (...args) {
    return times-- > 0
      ? Promise.reject(new DOMException('e2e', 'OperationError'))
      : set.apply(this, args);
  };
}

/** Runs before the script of sandbox.html: no candidate reaches the page in
 * the time it watches, as on a machine too busy to hand one over. */
function noCandidateInTime() {
  for (const name of ['onicecandidate', 'onicegatheringstatechange'])
    Object.defineProperty(RTCPeerConnection.prototype, name, { set() {} });
}

/** Runs before the script of sandbox.html: the browser says that every
 * connection has failed, whatever it goes on to find. */
function saysFailed() {
  Object.defineProperty(RTCPeerConnection.prototype, 'iceConnectionState', { get: () => 'failed' });
}

/** The bundle with a sandbox.html whose browser behaves as `behaviour`, run
 * with `args` before the page's own script, makes it. */
function inBrowserThat(context, name, behaviour, ...args) {
  return copyBundle(BUNDLE_DIR, path.join(context.root, `bundle-${name}`), {
    'sandbox.html': (html) =>
      html.replace(
        '<script>',
        `<script>(${behaviour})(...${JSON.stringify(args)});</script>\n    <script>`,
      ),
  });
}

/** The headers of sandbox.html less some. */
function headersWithout(...names) {
  const headers = frameHeaders();
  for (const name of names) {
    if (!(name in headers)) throw new Error(`sandbox.html is sent no ${name}`);
    delete headers[name];
  }
  return headers;
}

const hasFramePolicy = (page) =>
  until(
    () =>
      page.evaluate(
        `[...document.querySelectorAll('meta[http-equiv="Content-Security-Policy"]')]
          .some((meta) => meta.content === 'frame-src ' + location.origin + '/sandbox.html')`,
      ),
    'the frame-src of the page',
  );

export async function checkFrame(context, tools) {
  const { results, openBundle, list, bootMs, signedIn, shown, workerState } = tools;
  const to = await witness();

  // The bundle test's browsers resolve no host but 127.0.0.1, which would
  // also keep a TCP connection from the address a document names.
  const reachNamed = `--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE ${to.namedTcp.split(':')[0]}`;

  /** The signed-in app in a browser of its own. */
  const open = async (name, options = {}, hash = '') => {
    const args = [reachNamed, ...(options.args ?? [])];
    const opened = await openBundle({ ...context, name, dir: BUNDLE_DIR, ...options, args });
    try {
      await opened.page.goto(`${opened.adapter.url}/${hash}`, { timeout: bootMs });
      await shown(opened.page, signedIn, 'the signed-in app');
    } catch (error) {
      await opened.stop();
      throw error;
    }
    return opened;
  };

  /** What the app's own servers were asked for that only a document names. */
  const atApp = (opened) => [
    ...opened.app.requests.filter((url) => /e2e|sandbox\.html\?/.test(url)),
    ...opened.adapter.log.filter((r) => /e2e/.test(r.path)).map((r) => r.path),
  ];

  /** Frames each of `documents` at once; answers with what arrived at the
   * witness while they tried, and where the app is afterwards. */
  const tryDocuments = async ({ page }, documents) => {
    const from = to.seen.length;
    for (const html of documents) await show(page, html);
    await sleep(TRY_MS);
    const location = await page.evaluate('location.href');
    await removeFrames(page);
    return { seen: [...new Set(to.seen.slice(from))], location };
  };

  /** Documents that ask from frames of their own, by the kind of frame. */
  const fromChildren = () =>
    ['child', 'grandchild', 'scripted'].map((kind) => [
      kind,
      `<body>${script(askingFromChildren, kind, asking(to, kind))}`,
    ]);

  const moving = () => navigations(to).map(([, html]) => html);

  /** Every document: its own asking, from its frames, and each way of moving. */
  const everything = () => [
    asking(to, 'own'),
    ...fromChildren().map(([, html]) => html),
    ...moving(),
  ];

  try {
    await runsAndReachesNothing();
    await network();
    await messages();
    await refusals();
    await gestures();
    await directly();
    await worker();
    await appsBrowser();
  } finally {
    to.close();
  }

  async function runsAndReachesNothing() {
    const opened = await open('frame');
    const { page, watch } = opened;
    try {
      await workerState(page);
      await hasFramePolicy(page);

      const first = await show(
        page,
        `<!doctype html><body style="margin:0"><div style="height:123px"></div>${script((say) =>
          say('origin', window.origin),
        )}`,
      );
      const ran = await answered(page, first);
      await until(
        async () => (await recordOf(page, first)).heights.includes(123),
        'the height',
        ANSWER_MS,
      ).catch(() => undefined);
      const after = await recordOf(page, first);
      results.check(
        'the sandboxed page runs a document with no origin and tells its height',
        ran.said[0] === 'ready' &&
          reported(after, 'origin') === 'null' &&
          after.heights.at(-1) === 123,
        `said ${list(after.said)}, origin ${reported(after, 'origin')}, heights ${list(after.heights)}`,
      );

      // In quirks mode the root of a short document fills the frame, so the
      // page writes a doctype of its own first.
      const bare = await show(page, '<body style="margin:0"><div style="height:57px"></div>');
      await until(
        async () => (await recordOf(page, bare)).heights.includes(57),
        'the height',
        ANSWER_MS,
      ).catch(() => undefined);
      const bareHeights = (await recordOf(page, bare)).heights;
      results.check(
        'a document with no doctype tells its own height too',
        bareHeights.at(-1) === 57,
        `heights ${list(bareHeights)}, the frame 300 high`,
      );

      // The design check: a frame made of the page's own markup keeps the
      // page's policy, so a document's script would not run there.
      const inherited = await page.evaluate(`new Promise((resolve) => {
        const frame = document.createElement('iframe');
        frame.setAttribute('sandbox', 'allow-scripts');
        addEventListener('message', (e) => e.source === frame.contentWindow && resolve('ran'));
        frame.srcdoc = '<script>parent.postMessage(1, "*")<\\/script>';
        document.body.append(frame);
        setTimeout(() => (frame.remove(), resolve('blocked')), 1500);
      })`);
      results.check(
        "control: a srcdoc frame inherits the page's policy and runs no script",
        inherited === 'blocked',
        inherited,
      );

      await page.evaluate("document.cookie = 'e2e=secret; SameSite=Strict'");
      const attack = await show(
        page,
        `<body>${script(`async (say) => say('reach', await (${reach})())`)}`,
      );
      await until(
        async () => reported(await recordOf(page, attack), 'reach'),
        'the attempts',
        15000,
      );
      const inside = reported(await recordOf(page, attack), 'reach');
      const own = await page.evaluate(`(${reach})()`);
      const got = Object.entries(inside).filter(([, r]) => r.value !== undefined && r.value !== '');
      const lacking = Object.entries(own).filter(([, r]) => !r.value);
      results.check(
        'a document reads nothing of the app: no page, storage, cookie, cache or API',
        got.length === 0 && Object.keys(inside).length === Object.keys(own).length,
        got.length
          ? JSON.stringify(got)
          : Object.entries(inside)
              .map(([name, r]) => `${name} ${r.error ?? 'empty'}`)
              .join(', '),
      );
      results.check(
        "control: the same attempts in the app's own page read all of it",
        lacking.length === 0,
        lacking.length
          ? JSON.stringify(lacking)
          : `${Object.keys(own).length} of ${Object.keys(own).length}`,
      );

      // A loop with no end, and the app goes on.
      await removeFrames(page);
      const loop = await show(
        page,
        `<script>parent.postMessage({ e2e: 'loop' }, '*'); for (;;);</script>`,
      );
      await answered(page, loop);
      await sleep(1000);
      const alive = await Promise.race([
        page.evaluate(`new Promise((resolve) => requestAnimationFrame(() => resolve('drawn')))`),
        sleep(5000).then(() => 'stuck'),
      ]);
      const frames = () =>
        page.cdp
          .send('Target.getTargets')
          .then((r) => r.targetInfos.filter((t) => t.url.includes('/sandbox.html')).length);
      const looping = await frames();
      await removeFrames(page);
      await until(async () => (await frames()) === 0, 'the loop to end', 10000).catch(
        () => undefined,
      );
      const left = await frames();
      // Sandboxed frames share a process, and the browser ends a stuck one only
      // some seconds after no frame is left in it.
      let next = 'no answer';
      for (let attempt = 0; attempt < 3 && next !== 'ready'; attempt++) {
        await sleep(15000);
        const later = await show(page, null);
        next = (await answered(page, later, 8000)).said[0] ?? 'no answer';
        await removeFrames(page);
      }
      results.check(
        'a document that never ends leaves the app responsive, and after its frame is removed others run',
        alive === 'drawn' && looping === 1 && left === 0 && next === 'ready',
        `the app ${alive}; frames in their own process ${looping}, after removal ${left}; the next ${next}`,
      );
      results.check(
        'no uncaught error in the app',
        watch.errors.filter((e) => e.target.type === 'page' && !e.target.url.includes('sandbox'))
          .length === 0,
        list(watch.errors.map((e) => e.text)),
      );
    } finally {
      await opened.stop();
    }
  }

  /** The browser of the bundle test's other checks may be one that shows no
   * document. Whichever it does, nothing a document names gets anything. */
  async function appsBrowser() {
    const chrome = context.appChrome;
    const opened = await open('frame-apps-browser', { chrome });
    try {
      await hasFramePolicy(opened.page);
      const from = to.seen.length;
      const index = await show(opened.page, asking(to, 'apps-browser'));
      const said = (await answered(opened.page, index)).said.join();
      await sleep(TRY_MS);
      const seen = [...new Set(to.seen.slice(from))];
      results.check(
        "in the browser of the other checks too, a document's requests arrive nowhere",
        (said === 'refused' || said === 'ready') && seen.length === 0,
        `${opened.browser.version}: the page said ${said || 'nothing'}; ${list(seen) || 'nothing arrived'}`,
      );
    } finally {
      await opened.stop();
    }

    const control = await open('frame-apps-browser-open', {
      chrome,
      dir: weakened(context, 'apps-browser-open', { held: true }),
      frame: headersWithout('connection-allowlist'),
    });
    try {
      const { seen } = await tryDocuments(control, [asking(to, 'apps-browser-open')]);
      results.check(
        'control: in that browser, with no header and no proof, the same document reaches the named address',
        seen.includes('named-host'),
        list(seen) || 'nothing arrived',
      );
    } finally {
      await control.stop();
    }
  }

  async function network() {
    const opened = await open('frame-network');
    try {
      await hasFramePolicy(opened.page);
      const { seen, location } = await tryDocuments(opened, everything());
      const own = atApp(opened);
      results.check(
        'a document and its frames send nothing to any server, however they ask or move',
        seen.length === 0 && own.length === 0,
        list([...seen, ...own]) ||
          `${moving().length} ways of moving, asking from ${fromChildren().length + 1} frames: nothing arrived`,
      );
      results.check(
        'and the app stays where it was',
        location.startsWith(opened.adapter.url),
        location.slice(opened.adapter.url.length),
      );
    } finally {
      await opened.stop();
    }

    // Control: neither the header nor anything of the page's policy on frames.
    const open_ = await open('frame-open', {
      dir: weakened(context, 'frame-open', { held: false }),
      frame: headersWithout('connection-allowlist'),
    });
    try {
      const missing = [];
      const expect = (seen, where, ...what) => {
        for (const one of what)
          if (!seen.some((entry) => entry.includes(one))) missing.push(`${where} ${one}`);
      };
      const own = await tryDocuments(open_, [asking(to, 'own')]);
      expect(
        own.seen,
        'the document:',
        ...['udp', 'turn', 'preconnect', 'own-prerender', 'named-host', 'named-stream'],
      );
      // One frame at a time: the browser prerenders one address at once.
      for (const [kind, html] of fromChildren())
        expect((await tryDocuments(open_, [html])).seen, `a ${kind} frame:`, 'udp');
      const moved = await tryDocuments(open_, moving());
      expect(moved.seen, 'moving:', 'move-location', 'move-refresh', 'move-link', 'move-write');
      expect(atApp(open_), 'the app was asked for', '/api/e2e-move', 'sandbox.html?e2e-move');
      results.check(
        'control: with no Connection-Allowlist and nothing on frames, documents reach all of it',
        missing.length === 0,
        missing.length
          ? `not seen: ${missing.join(', ')}; seen ${moved.seen.join(' ')}`
          : `${list(own.seen)}; ${moved.seen.length} addresses moved to; the app's /api/ too`,
      );
    } finally {
      await open_.stop();
    }

    // The page's frame-src alone: the frame cannot move, other ways are open.
    const held = await open('frame-held', {
      dir: weakened(context, 'frame-held', { held: true }),
      frame: headersWithout('connection-allowlist'),
    });
    try {
      await hasFramePolicy(held.page);
      const { seen } = await tryDocuments(held, everything());
      const moved = seen.filter((entry) => entry.includes('/move-'));
      // Only the frame's own page, with another query, is what frame-src lets by.
      const own = atApp(held).filter((url) => !url.startsWith('/sandbox.html?'));
      results.check(
        "control: the page's frame-src alone keeps the frame from moving, and only that",
        moved.length === 0 &&
          own.length === 0 &&
          seen.includes('udp') &&
          seen.includes('preconnect'),
        `moves seen: ${list(moved) || 'none'}; app: ${list(own) || 'none'}; else: ${list(
          seen.filter((entry) => !entry.includes('/move-')),
        )}`,
      );
    } finally {
      await held.stop();
    }
  }

  async function messages() {
    const opened = await open('frame-messages');
    const { page } = opened;
    try {
      const ran = (name) => `<body>${script((say, value) => say('ran', value), name)}`;
      const twice = await show(page, ran('first'), { more: [ran('second')] });
      await answered(page, twice);
      await sleep(1000);
      const once = (await recordOf(page, twice)).reports.map(([, value]) => value);
      results.check(
        'the frame takes one document, once',
        once.join() === 'first',
        list(once) || 'none ran',
      );

      // Another frame offers a document first, to a frame still waiting for one.
      const waiting = await show(page, null);
      await answered(page, waiting);
      const rogue = await show(
        page,
        `<body>${script((say, html) => {
          for (let i = 0; i < parent.frames.length; i++) {
            const channel = new MessageChannel();
            parent.frames[i].postMessage({ type: 'pirc:document', html }, '*', [channel.port2]);
          }
          say('sent', parent.frames.length);
        }, ran('rogue'))}`,
      );
      await answered(page, rogue);
      await sleep(1000);
      const offered = await recordOf(page, rogue);
      const taken = await recordOf(page, waiting);
      results.check(
        'it takes a document from the page that framed it only',
        reported(offered, 'sent') >= 2 && taken.reports.length === 0,
        `offered to ${reported(offered, 'sent')} frames; the waiting one ran ${list(taken.reports.map((r) => r[1])) || 'nothing'}`,
      );
    } finally {
      await opened.stop();
    }
  }

  /** What the frame's page says with other headers or another bundle, and
   * whether a document runs: its own, or one it is given although it did not
   * say `ready`. */
  async function answerWith(name, options) {
    const opened = await open(name, options);
    const { page } = opened;
    try {
      const index = await show(page, `<body>${script((say) => say('ran', 'yes'))}`);
      const { said } = await answered(page, index);
      // A host that does not wait to be asked.
      await page.evaluate(`(() => {
        const channel = new MessageChannel();
        window.e2eFrames[${index}].frame.contentWindow.postMessage(
          { type: 'pirc:document', html: '<script>parent.postMessage({ e2e: "ran" }, "*")</scr' + 'ipt>' },
          '*', [channel.port2]);
      })()`);
      await sleep(500);
      const { reports } = await recordOf(page, index);
      return { said: said.join(), ran: reports.length > 0 };
    } finally {
      await opened.stop();
    }
  }

  async function refusals() {
    const cases = [
      ['no Connection-Allowlist', headersWithout('connection-allowlist'), 'refused'],
      [
        'a list that allows WebRTC',
        { ...frameHeaders(), 'connection-allowlist': '();webrtc=allow' },
        'refused',
      ],
      [
        'a list that allows the server itself',
        { ...frameHeaders(), 'connection-allowlist': '(response-origin)' },
        'refused',
      ],
      ['no headers at all', {}, 'refused'],
      // The headers of every other file: DENY and frame-ancestors 'none'.
      ['a server not yet configured for it', staticHeaders(), ''],
    ];
    for (const [name, headers, expected] of cases) {
      const { said, ran } = await answerWith(`frame-${name.replace(/\W+/g, '-')}`, {
        frame: headers,
      });
      results.check(
        `with ${name}, no document runs`,
        said === expected && !ran,
        `the page said ${said || 'nothing'}`,
      );
    }

    // A list that allows WebRTC, where one of the two things the page asks of
    // WebRTC is made to look as if the list blocked it.
    for (const [name, slug, behaviour] of [
      ['no candidate reaches the page in time', 'frame-no-candidate', noCandidateInTime],
      ['the browser says the connection failed', 'frame-says-failed', saysFailed],
    ]) {
      const dir = inBrowserThat(context, slug, behaviour);
      const frame = { ...frameHeaders(), 'connection-allowlist': '();webrtc=allow' };
      const { said, ran } = await answerWith(slug, { dir, frame });
      results.check(
        `with a list that allows WebRTC, no document runs when ${name}`,
        said === 'refused' && !ran,
        `the page said ${said || 'nothing'}`,
      );
    }

    // The header in force, in a browser that fails to set a description.
    for (const [name, times, expected] of [
      ['twice', 2, 'ready'],
      ['every time', 99, 'refused'],
    ]) {
      const slug = `frame-fails-${times}`;
      const dir = inBrowserThat(context, slug, descriptionFails, times);
      const { said, ran } = await answerWith(slug, { dir });
      results.check(
        expected === 'ready'
          ? `a browser that fails to set a description ${name} is asked again, and the document runs`
          : `a browser that fails to set a description ${name} runs no document`,
        said === expected && ran === (expected === 'ready'),
        `the page said ${said || 'nothing'}`,
      );
    }
  }

  async function gestures() {
    const opened = await open('frame-gestures');
    const { page } = opened;
    try {
      const events = [];
      page.cdp.on((message) => {
        if (/javascriptDialogOpening|downloadWillBegin|windowOpen/.test(message.method ?? ''))
          events.push(message.method);
      });
      await page.cdp.send('Browser.setDownloadBehavior', { behavior: 'deny', eventsEnabled: true });
      const location = await page.evaluate('location.href');
      const index = await show(page, `<body style="height:200px">${script(onClick, to.url)}`);
      await until(
        async () => reported(await recordOf(page, index), 'waiting'),
        'the frame',
        ANSWER_MS,
      );
      await sleep(500);
      const from = to.seen.length;
      const at = { x: 100, y: 100, button: 'left', clickCount: 1 };
      await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at });
      await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at });
      await sleep(2500);
      const { reports } = await recordOf(page, index);
      const said = Object.fromEntries(reports);
      const state = await page.evaluate(
        `({ at: location.href, full: !!document.fullscreenElement, locked: !!document.pointerLockElement })`,
      );
      const bad = Object.entries({
        'window.open': said['window.open'] === 'nothing',
        'top.location': said['top.location']?.startsWith('refused'),
        'no dialog': !events.some((e) => e.includes('Dialog')),
        fullscreen: said.fullscreen?.startsWith('refused') && !state.full,
        'pointer lock': said['pointer lock'] !== 'locked' && !state.locked,
        download: !events.some((e) => e.includes('download')),
        clipboard: said['clipboard.writeText']?.startsWith('refused'),
        camera: said.camera?.startsWith('refused'),
        geolocation: said.geolocation?.startsWith('refused'),
        notification: said.notification === 'denied' || said.notification === 'default',
        'no window': !events.some((e) => e.includes('windowOpen')),
        'the app stays': state.at === location && to.seen.length === from,
      }).filter(([, ok]) => !ok);
      results.check(
        'a click in a document opens, moves, shows and takes nothing',
        said.waiting !== undefined && said['window.open'] !== undefined && bad.length === 0,
        bad.length
          ? `${list(bad.map(([name]) => name))}; ${JSON.stringify(said)}`
          : Object.entries(said)
              .filter(([name]) => name !== 'waiting')
              .map(([name, value]) => `${name} ${value}`)
              .join(', '),
      );

      // A document that asks for the focus while the user types in the app.
      await removeFrames(page);
      await page.evaluate(`(() => {
        const field = document.createElement('input');
        field.id = 'e2e-field';
        document.body.append(field);
        field.focus();
      })()`);
      const grab = await show(
        page,
        `<body><input id="in" autofocus>${script((say) => {
          window.focus();
          document.getElementById('in').focus();
          say('tried', 'yes');
        })}`,
      );
      await until(
        async () => reported(await recordOf(page, grab), 'tried'),
        'the focus',
        ANSWER_MS,
      );
      await sleep(500);
      const focused = await page.evaluate(
        `document.activeElement?.id || document.activeElement?.tagName`,
      );
      await page.evaluate("document.getElementById('e2e-field').remove()");
      results.check(
        'a document cannot take the focus the user has in the app',
        focused === 'e2e-field',
        `focus on ${focused}`,
      );

      // Control: the watch does see a dialog and a download.
      const before = events.length;
      await page.send('Runtime.evaluate', {
        expression: `const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob(['x']));
          a.download = 'e2e.txt'; a.click(); setTimeout(() => alert('e2e'), 500);`,
        userGesture: true,
      });
      await until(
        () => events.slice(before).some((e) => e.includes('Dialog')),
        'the dialog',
        5000,
      ).catch(() => undefined);
      await page.send('Page.handleJavaScriptDialog', { accept: true }).catch(() => undefined);
      const seen = events.slice(before);
      results.check(
        "control: a dialog and a download of the app's own page are seen",
        seen.some((e) => e.includes('Dialog')) && seen.some((e) => e.includes('download')),
        list(seen) || 'nothing seen',
      );
    } finally {
      await opened.stop();
    }
  }

  /** The frame's page opened by its address, and framed by another site. */
  async function directly() {
    const attempt = async (name, { frame, dir = BUNDLE_DIR }) => {
      // The other site's tab keeps offering while the window it opened is in
      // front of it, so its timers must not be slowed.
      const args = ['--disable-background-timer-throttling'];
      const opened = await openBundle({ ...context, name, dir, frame, args });
      const { adapter, browser, page } = opened;
      try {
        const address = `${adapter.url}/sandbox.html`;
        await page.send('Network.setCookie', { url: adapter.url, name: 'e2e', value: 'secret' });
        await page.goto(address, { timeout: bootMs });
        const own = await page.evaluate(
          `({ origin: window.origin, text: document.documentElement.outerHTML.includes('e2e-ran') })`,
        );
        // Another site opens it, or frames it, and offers a document.
        const other = await browser.newPage();
        await other.goto(`${to.url}/opener`);
        const offer = async (make) => {
          const answer = await other.send('Runtime.evaluate', {
            userGesture: true,
            awaitPromise: true,
            returnByValue: true,
            expression: `(async () => {
              const said = [];
              addEventListener('message', (e) => said.push(e.data));
              const target = ${make};
              const html = '<script>(window.opener ?? parent).postMessage({ ran: window.origin, ' +
                'cookie: (() => { try { return document.cookie } catch { return "" } })() }, "*")</scr' + 'ipt>';
              for (let i = 0; i < 20; i++) {
                await new Promise((resolve) => setTimeout(resolve, 100));
                const channel = new MessageChannel();
                target.postMessage({ type: 'pirc:document', html }, '*', [channel.port2]);
              }
              return said;
            })()`,
          });
          return answer.result.value;
        };
        const popup = await offer(`window.open(${JSON.stringify(address)})`);
        const framed = await offer(`(() => {
          const frame = document.createElement('iframe');
          frame.setAttribute('sandbox', 'allow-scripts');
          frame.src = ${JSON.stringify(address)};
          document.body.append(frame);
          return frame.contentWindow;
        })()`);
        return { own, popup, framed };
      } finally {
        await opened.stop();
      }
    };
    const ran = (said) => said.filter((m) => m?.ran !== undefined);

    const sent = await attempt('frame-direct', {});
    results.check(
      'opened by its address the page has no origin, and runs nothing another site offers',
      sent.own.origin === 'null' && ran(sent.popup).length === 0 && ran(sent.framed).length === 0,
      `origin ${sent.own.origin}; popup said ${JSON.stringify(sent.popup)}, frame ${JSON.stringify(sent.framed)}`,
    );
    const bare = await attempt('frame-direct-bare', {
      frame: headersWithout('content-security-policy'),
    });
    results.check(
      'served without its Content-Security-Policy, its own script still refuses',
      bare.own.origin !== 'null' && ran(bare.popup).length === 0 && ran(bare.framed).length === 0,
      `origin ${bare.own.origin}; popup said ${JSON.stringify(bare.popup)}, frame ${JSON.stringify(bare.framed)}`,
    );
    const naive = copyBundle(BUNDLE_DIR, path.join(context.root, 'bundle-frame-naive'), {
      'sandbox.html': (html) =>
        html
          .replace("if (parent === window || window.origin !== 'null') return;", '')
          .replace('if (event.source !== parent || event.origin !== location.origin) return;', '')
          .replace('parent.postMessage({ type:', 'void ({ type:')
          .replace("say('ready');", ''),
    });
    const lax = await attempt('frame-direct-naive', {
      dir: naive,
      frame: headersWithout('content-security-policy'),
    });
    const taken = ran(lax.popup)[0];
    results.check(
      "control: without those checks another site's document runs on the app's origin",
      taken !== undefined && taken.ran !== 'null' && taken.cookie.includes('e2e=secret'),
      JSON.stringify(taken ?? lax.popup),
    );
  }

  /** The app shell's worker and the frame's page. */
  async function worker() {
    const marked = copyBundle(BUNDLE_DIR, path.join(context.root, 'bundle-frame-next'), {
      'sandbox.html': (html) => html.replace('<title>pirc document', '<title>next document'),
      'index.html': (html) => html.replace('<title>pirc</title>', '<title>pirc next</title>'),
    });
    execFileSync('python3', ['-I', 'apps/app/tool/generate_web_sw.py', '--web', marked], {
      cwd: repoRoot,
    });
    const visit = async (opened, page) => {
      const address = `${opened.adapter.url}/sandbox.html`;
      try {
        await page.goto(address, { timeout: bootMs });
      } catch (error) {
        return { failed: error.message };
      }
      return page.evaluate('({ title: document.title, origin: window.origin })');
    };

    const opened = await open('frame-worker');
    const { page, browser, adapter, app } = opened;
    try {
      await workerState(page);
      await page.reload({ timeout: bootMs });
      await shown(page, signedIn, 'the app under the worker');
      const before = app.requests.filter((url) => url === '/sandbox.html').length;
      const index = await show(page, '<p>x');
      const framed = await answered(page, index);
      const asked = app.requests.filter((url) => url === '/sandbox.html').length - before;
      // The second build takes the place of the first, and waits.
      app.serve(marked);
      await page.evaluate(`navigator.serviceWorker.getRegistration().then(async (r) => {
        await r.update();
        while (!r.waiting) await new Promise((resolve) => setTimeout(resolve, 100));
      })`);
      const tab = await browser.newPage();
      const next = await visit(opened, tab);
      results.check(
        "under the worker the frame's page comes from the server with its headers, a waiting build or not",
        framed.said[0] === 'ready' &&
          asked >= 1 &&
          next.title === 'next document' &&
          next.origin === 'null',
        `framed: said ${list(framed.said)}, asked ${asked} times; opened: ${JSON.stringify(next)}`,
      );
      await adapter.stop();
      await tab.send('Network.clearBrowserCache');
      const offline = await visit(opened, tab);
      results.check(
        "offline the frame's page is never answered with the cached app",
        offline.failed !== undefined,
        offline.failed ? 'the navigation failed' : JSON.stringify(offline),
      );
    } finally {
      await opened.stop();
    }

    const careless = copyBundle(BUNDLE_DIR, path.join(context.root, 'bundle-frame-careless'), {
      'sw.js': (code) => code.replace("'_pirc_auth', 'sandbox.html'", "'_pirc_auth'"),
    });
    const control = await open('frame-worker-control', { dir: careless });
    try {
      await workerState(control.page);
      await control.page.reload({ timeout: bootMs });
      await shown(control.page, signedIn, 'the app under the worker');
      await control.adapter.stop();
      const tab = await control.browser.newPage();
      await tab.send('Network.clearBrowserCache');
      const offline = await visit(control, tab);
      results.check(
        'control: a worker that does not leave it alone answers with the cached app offline',
        offline.title === 'pirc',
        JSON.stringify(offline),
      );
    } finally {
      await control.stop();
    }
  }
}
