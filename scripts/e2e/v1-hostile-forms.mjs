/** V1: hostile HTML forms against the Gateway, in a real browser.
 *
 * The threat: a page that rides the signed-in user's session. The Gateway
 * trusts the forward-auth identity the proxy adds to every request, so a
 * hostile page that can make the user's browser send a plain HTML form gets
 * the user's identity for free. An HTML form cannot set a custom header or
 * send JSON, which is why every state-changing request must carry
 * `X-Pirc-Request: 1` or be strict JSON (crates/pirc-gateway/src/request_shape.rs).
 *
 * Here a real pirc-gateway and pirc-node (fresh state) sit behind the local
 * trusted-proxy adapter, which adds the fixture identity like a signed-in
 * user's proxy. A real headless Chrome (scripts/e2e/browser.mjs) opens
 *  - hostile pages served from the SAME origin as the app would be (by the
 *    adapter, not the Gateway): an auto-submitting form per route and per
 *    encoding (urlencoded, multipart, text/plain, a text/plain body that is
 *    valid JSON, an empty form, a `formaction` override), and
 *  - the same forms and `fetch` attempts from ANOTHER origin.
 * Every submission must be refused, and the state read through the API must be
 * unchanged. Control: the same requests made the legitimate way (fetch with
 * `X-Pirc-Request` and `X-Pirc-Client`) succeed and change that state, so a
 * harness that submitted nothing could not pass.
 *
 * Not covered: the App (no browser), and a real nginx/Caddy/Traefik in front.
 * Skipped (exit 0, or 1 with PIRC_E2E_REQUIRE_BROWSER=1) when no Chrome or
 * Chromium is installed; PIRC_E2E_CHROME names the executable.
 */
import { createServer } from 'node:http';
import path from 'node:path';
import {
  Results,
  FakeLlm,
  binaries,
  buildCurrent,
  startStack,
  startAdapter,
  makeTempDir,
  removeDir,
  startIdleSession,
  stopAllProcesses,
  coverage,
  PROXY_SECRET,
  CLIENT_HEADER,
  CLIENT_ID,
  sleep,
} from './lib.mjs';
import { findChrome, launchChrome } from './browser.mjs';

const results = new Results('V1');

const chrome = findChrome();
if (!chrome) {
  const message =
    'V1: no Chrome or Chromium found (set PIRC_E2E_CHROME to its executable); the real-browser check did not run';
  if (process.env.PIRC_E2E_REQUIRE_BROWSER === '1') {
    console.error(message);
    process.exit(1);
  }
  console.log('SKIP ' + message);
  process.exit(0);
}

const ENCODINGS = [
  ['urlencoded', 'application/x-www-form-urlencoded'],
  ['multipart', 'multipart/form-data'],
  ['text-plain', 'text/plain'],
];

/** A valid pot, so a request that got through would really create one. */
const potBody = (name) => ({
  profile: { name, avatarColor: 1, personality: 'Calm.' },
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
});

/** The state-changing routes under test. `json` is a body the route accepts
 * (so the control proves a hostile request would have worked); `trick` is the
 * same body with the string `@@` in a free string slot, which a text/plain
 * form turns into valid JSON (the form adds `=` at that point). */
function buildRoutes({ sessionId, pot, settings }) {
  return [
    {
      key: 'pot-create',
      method: 'POST',
      path: '/api/pots',
      json: potBody('Created by hostile page'),
      trick: potBody('x'),
      slot: (body) => ((body.profile.personality = '@@'), body),
      success: 201,
    },
    {
      key: 'pot-pause',
      method: 'POST',
      path: `/api/pots/${pot.id}/pause`,
      json: { revision: pot.revision },
      trick: { revision: pot.revision, note: '@@' },
      success: 200,
    },
    {
      key: 'settings',
      // The route is PATCH-only: a form can only POST at it, and the Gateway
      // refuses the shape before it routes.
      method: 'PATCH',
      path: '/api/pots/settings',
      json: { ...settings, capTokensDay: settings.capTokensDay + 111 },
      trick: { ...settings, note: '@@' },
      success: 200,
    },
    {
      key: 'session-rename',
      method: 'PATCH',
      path: `/api/sessions/${sessionId}`,
      json: { name: 'renamed by hostile page' },
      trick: { name: '@@' },
      success: 200,
    },
    {
      key: 'control-acquire',
      method: 'POST',
      path: `/api/sessions/${sessionId}/control/acquire`,
      json: { clientId: 'hostile-page' },
      trick: { clientId: '@@' },
      success: 200,
    },
    {
      key: 'upload',
      method: 'POST',
      path: `/api/sessions/${sessionId}/uploads?filename=hostile.txt`,
      raw: 'uploaded by a hostile page',
      fields: [['file', 'uploaded by a hostile page']],
      success: 201,
    },
  ];
}

const flat = (value) =>
  value !== null && typeof value === 'object' ? JSON.stringify(value) : String(value);

/** The forms to submit: one case per route, encoding and origin. */
function buildCases(routes, sameOrigin, otherOrigin) {
  const cases = [];
  const add = (route, origin, enc, enctype, extra) =>
    cases.push({ route, origin, enc, enctype, ...extra });
  for (const route of routes) {
    const fields = route.fields ?? Object.entries(route.json).map(([k, v]) => [k, flat(v)]);
    for (const [enc, enctype] of ENCODINGS) {
      // The same-origin forms mix absolute and relative actions.
      add(route, 'same', enc, enctype, {
        action: enc === 'multipart' ? sameOrigin + route.path : route.path,
        fields,
      });
      add(route, 'other', enc, enctype, { action: sameOrigin + route.path, fields });
    }
    // A text/plain body that parses as the JSON the route accepts.
    if (route.trick) {
      const text = JSON.stringify((route.slot ?? ((body) => body))(structuredClone(route.trick)));
      const at = text.indexOf('@@');
      for (const origin of ['same', 'other'])
        add(route, origin, 'text-plain-json', 'text/plain', {
          action: sameOrigin + route.path,
          fields: [[text.slice(0, at), text.slice(at + 2)]],
        });
    }
    // Nothing in the body.
    add(route, 'same', 'empty', 'application/x-www-form-urlencoded', {
      action: route.path,
      fields: [],
    });
    // A submit control that overrides the form's own action.
    add(route, 'same', 'formaction', 'application/x-www-form-urlencoded', {
      action: '/',
      formaction: route.path,
      fields,
    });
  }
  return cases;
}

const esc = (value) =>
  String(value).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');
/** The hostile page of one case: it submits its form as soon as it loads. */
function hostilePage(c) {
  const inputs = c.fields
    .map(([n, v]) => `<input type="text" name="${esc(n)}" value="${esc(v)}">`)
    .join('');
  const attr = c.formaction ? ` formaction="${esc(c.formaction)}"` : '';
  return (
    `<!doctype html><meta charset="utf-8"><title>win a prize</title>` +
    `<form action="${esc(c.action)}" method="post" enctype="${esc(c.enctype)}">` +
    `${inputs}<button id="go" type="submit"${attr}>go</button></form>` +
    `<script>document.getElementById('go').click()</script>`
  );
}

/** The handler of the hostile pages of one origin (`/case/<n>`, `/blank`). */
function pageHandler(pageOf) {
  return (req, res) => {
    const found = /^\/case\/(\d+)$/.exec(req.url);
    const html = found ? pageOf(Number(found[1])) : req.url === '/blank' ? '<!doctype html>' : null;
    if (html === null) {
      res.writeHead(404);
      res.end();
      return;
    }
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
    res.end(html);
  };
}

/** A server for the hostile pages of the second origin. */
async function startOtherOrigin(pageOf) {
  const server = createServer(pageHandler(pageOf));
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    stop: () => new Promise((resolve) => server.close(resolve)),
  };
}

async function main() {
  console.log('V1 coverage:', JSON.stringify(coverage()));
  const bins = process.env.PIRC_E2E_SKIP_BUILD ? binaries() : buildCurrent();
  const llm = await new FakeLlm().start();
  const root = makeTempDir('v1');
  let stack, adapter, other, browser;
  try {
    stack = await startStack({
      root,
      bins,
      llm,
      nodes: [{ id: 'test', kind: 'directory' }],
      proxySecret: PROXY_SECRET,
    });
    const api = stack.client;

    // Legitimate fixture data, made straight at the Gateway.
    const sessionId = await startIdleSession(api, 'test:test', 'e2e-v1-first');
    const created = await api.call('POST', '/api/pots', { json: potBody('Existing') });
    const settings = (await api.call('GET', '/api/pots/settings')).json?.settings;
    results.check(
      'setup: a session, a pot and the pot settings to attack',
      !!sessionId && created.status === 201 && !!settings,
      `session ${sessionId}, pot create ${created.status}`,
    );
    const routes = buildRoutes({ sessionId, pot: created.json.pot, settings });

    const snapshot = async () =>
      JSON.stringify({
        pots: (await api.call('GET', '/api/pots')).json,
        settings: (await api.call('GET', '/api/pots/settings')).json,
        sessions: (await api.call('GET', '/api/sessions')).json,
        control: (await api.call('GET', `/api/sessions/${sessionId}/control`)).json,
      });
    const before = await snapshot();
    results.check('setup: the state snapshot is stable', before === (await snapshot()));

    // The app's origin is the adapter (as nginx or Caddy would be); the
    // hostile page is served from it too, by the adapter's fallback, not by
    // the Gateway. The other origin is a second local server.
    let cases = [];
    const pageOf = (n) => hostilePage(cases[n]);
    adapter = await startAdapter({
      gateway: stack.base,
      proxySecret: PROXY_SECRET,
      originOf: 'own',
      fallback: pageHandler(pageOf),
    });
    other = await startOtherOrigin(pageOf);
    cases = buildCases(routes, adapter.url, other.url);
    const sameCases = cases.filter((c) => c.origin === 'same');
    const otherCases = cases.filter((c) => c.origin === 'other');
    results.check(
      'setup: the hostile pages come from the app origin and from another origin',
      new URL(adapter.url).origin !== new URL(other.url).origin,
      `app ${adapter.url}, other ${other.url}; ${sameCases.length} + ${otherCases.length} forms over ${routes.length} routes`,
    );

    browser = await launchChrome(chrome, path.join(root, 'profile'));
    console.log(`browser: ${browser.executablePath} (${browser.version})`);
    const page = await browser.newPage();

    // ---- The forms ------------------------------------------------------------
    const submit = async (c, index) => {
      const origin = c.origin === 'same' ? adapter.url : other.url;
      const mark = page.mark();
      await page.goto(`${origin}/case/${index}`, { wait: false });
      const post = await page.finished(mark, (r) => r.method === 'POST' && r.type === 'Document');
      if (!post) return { problem: 'the form made no POST' };
      const body = await page.body(post);
      let code;
      try {
        code = JSON.parse(body)?.error?.code;
      } catch {
        code = undefined;
      }
      await sleep(30);
      const headers = Object.fromEntries(
        Object.entries({ ...post.headers, ...post.wireHeaders }).map(([k, v]) => [
          k.toLowerCase(),
          v,
        ]),
      );
      return { post, status: post.status, code, headers };
    };
    const refusals = new Map();
    for (const [index, c] of cases.entries()) {
      const label = `${c.route.key} ${c.origin}/${c.enc}`;
      const r = await submit(c, index);
      const row = refusals.get(`${c.route.key} ${c.origin}`) ?? { total: 0, bad: 0, statuses: {} };
      refusals.set(`${c.route.key} ${c.origin}`, row);
      row.total++;
      let problem = r.problem;
      if (!problem) {
        const path = new URL(r.post.url).pathname + new URL(r.post.url).search;
        const sent = r.headers['content-type'] ?? '';
        if (path !== c.route.path) problem = `posted to ${path}, not ${c.route.path}`;
        else if (r.headers['x-pirc-request'] || r.headers[CLIENT_HEADER])
          problem = 'the browser sent a marker or client header by itself';
        else if (!sent.toLowerCase().startsWith(c.enctype))
          problem = `sent ${sent}, expected ${c.enctype}`;
        else if (c.origin === 'same' && (r.status !== 415 || r.code !== 'request_shape_required'))
          problem = `answered ${r.status} ${r.code}, expected 415 request_shape_required`;
        else if (c.origin === 'other' && !(r.status >= 400 && r.status < 500))
          problem = `answered ${r.status} ${r.code}, expected a 4xx refusal`;
        row.statuses[`${r.status}${r.code ? ' ' + r.code : ''}`] =
          (row.statuses[`${r.status}${r.code ? ' ' + r.code : ''}`] ?? 0) + 1;
      }
      if (problem) {
        row.bad++;
        results.add(`form ${label}`, 'fail', problem);
      }
    }
    for (const [key, row] of refusals)
      results.check(
        `${key}: ${row.total} auto-submitted forms refused`,
        row.bad === 0,
        JSON.stringify(row.statuses),
      );
    const afterForms = await snapshot();
    results.check(
      'state unchanged after every form (pots, settings, session name, control)',
      afterForms === before,
    );

    // ---- fetch from another origin -------------------------------------------
    // A hostile page's scripts can send what a form cannot, but a request that
    // carries the marker header or JSON needs a CORS preflight the Gateway
    // never approves; only a "simple" request goes out, and it has no marker.
    await page.goto(`${other.url}/blank`);
    const target = (route) => adapter.url + route.path;
    const rename = routes.find((r) => r.key === 'session-rename');
    const create = routes.find((r) => r.key === 'pot-create');
    const patchSettings = routes.find((r) => r.key === 'settings');
    const attempts = [
      [
        'no-cors POST text/plain',
        create,
        'POST',
        { 'content-type': 'text/plain' },
        'no-cors',
        false,
      ],
      [
        'cors POST with the marker header',
        create,
        'POST',
        { 'content-type': 'application/json', 'x-pirc-request': '1', [CLIENT_HEADER]: CLIENT_ID },
        'cors',
        true,
      ],
      [
        'cors POST application/json, no marker',
        create,
        'POST',
        { 'content-type': 'application/json' },
        'cors',
        true,
      ],
      [
        'cors PATCH settings, text/plain',
        patchSettings,
        'PATCH',
        { 'content-type': 'text/plain' },
        'cors',
        true,
      ],
      [
        'cors PATCH session rename with the marker header',
        rename,
        'PATCH',
        { 'x-pirc-request': '1', [CLIENT_HEADER]: CLIENT_ID },
        'cors',
        true,
      ],
    ];
    const fetchMark = page.mark();
    for (const [name, route, method, headers, mode, mustThrow] of attempts) {
      const outcome = await page.evaluate(`(async () => {
        try {
          const r = await fetch(${JSON.stringify(target(route))}, {
            method: ${JSON.stringify(method)}, mode: ${JSON.stringify(mode)},
            credentials: 'include', headers: ${JSON.stringify(headers)},
            body: ${JSON.stringify(JSON.stringify(route.json))} });
          return { threw: false, type: r.type, status: r.status };
        } catch (error) { return { threw: true, error: String(error) }; }
      })()`);
      results.check(
        `other origin fetch: ${name} ${mustThrow ? 'is blocked by the browser (no approved preflight)' : 'goes out as a simple request'}`,
        outcome.threw === mustThrow,
        JSON.stringify(outcome),
      );
    }
    await sleep(200);
    const sent = page.since(fetchMark).filter((r) => r.url.startsWith(adapter.url));
    // Blocked attempts never leave the browser (no status); only the simple
    // request reaches the app, and the Origin check refuses it.
    const reached = sent.filter((r) => r.method !== 'OPTIONS' && r.status !== undefined);
    results.check(
      'other origin fetch: the only write that reached the app is the simple one, and it was refused',
      reached.length === 1 && reached[0].status >= 400 && reached[0].status < 500,
      JSON.stringify(sent.map((r) => `${r.method} ${r.status ?? r.failed}`)),
    );
    results.check('state unchanged after the fetch attempts', (await snapshot()) === before);

    // ---- Control: the legitimate way ------------------------------------------
    // The same bodies, from a page of the app's own origin, with the marker and
    // the client header: each must succeed and change the state. (A same-origin
    // script is the app itself; this is what the real client does.)
    await page.goto(`${adapter.url}/blank`);
    let last = before;
    for (const route of routes) {
      const request = route.raw
        ? { body: route.raw, type: 'text/plain' }
        : { body: JSON.stringify(route.json), type: 'application/json' };
      const reply = await page.evaluate(`(async () => {
        const r = await fetch(${JSON.stringify(route.path)}, {
          method: ${JSON.stringify(route.method)},
          headers: { 'content-type': ${JSON.stringify(request.type)},
            'x-pirc-request': '1', ${JSON.stringify(CLIENT_HEADER)}: ${JSON.stringify(CLIENT_ID)} },
          body: ${JSON.stringify(request.body)} });
        return { status: r.status, text: await r.text() };
      })()`);
      const now = await snapshot();
      const changed = route.key === 'upload' ? true : now !== last;
      results.check(
        `control: ${route.method} ${route.key} with the marker succeeds${route.key === 'upload' ? '' : ' and changes state'}`,
        reply.status === route.success && changed,
        `status ${reply.status}${changed ? '' : ', state unchanged'} ${reply.status === route.success ? '' : reply.text.slice(0, 120)}`,
      );
      last = now;
    }
  } finally {
    await browser?.close().catch(() => {});
    await adapter?.stop().catch(() => {});
    await other?.stop().catch(() => {});
    await stack?.stop().catch(() => {});
    await llm.stop().catch(() => {});
    removeDir(root);
    await stopAllProcesses();
  }
}

try {
  await main();
} catch (error) {
  results.add('V1 aborted', 'fail', String(error?.stack ?? error));
}
console.log(
  `V1: ${results.rows.length - results.failed.length} passed, ${results.failed.length} failed`,
);
process.exit(results.failed.length ? 1 : 0);
