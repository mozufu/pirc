/** V2(c): pairing v2 through a proxy that lets its two routes through without
 * a login.
 *
 * The adapter (scripts/e2e/lib.mjs `startAdapter`) forwards
 * `POST /api/pairing/requests` and `POST /api/pairing/requests/<id>/claim`
 * with no identity, as the proxy rules of docs/deploy/reverse-proxy.md do, in
 * front of a real Gateway with PIRC_PROXY_SECRET and
 * PIRC_CLIENT_ADDRESS_HEADER. "The app" is an adapter that never adds an
 * identity (a client that is not signed in), "the browser" one that adds the
 * fixture identity. The app's adapter states the client's address as the proxy
 * rule does; which address, a check says with a header only the adapter reads.
 *
 * NOT a real nginx or Traefik. The NixOS module's nginx rules run for real in
 * nix/pairing-proxy-test.nix (CI, Linux); v2-proxy-config.mjs reads the rules.
 */
import { createHash, randomBytes } from 'node:crypto';
import {
  Results,
  FakeLlm,
  binaries,
  buildCurrent,
  startStack,
  startAdapter,
  makeTempDir,
  removeDir,
  stopAllProcesses,
  http,
  USER,
  HOST,
  ORIGIN,
  PROXY_SECRET,
  CLIENT_HEADER,
  CLIENT_ID,
  coverage,
} from './lib.mjs';

const results = new Results('V2c');

const ADDRESS_HEADER = 'x-pirc-client-address';
/** Tells the app's adapter which address its client has. */
const SOURCE = 'x-e2e-source';
const APP_ADDRESS = '203.0.113.1';

/** JSON requests to `base`, with the headers every pirc client sends. */
function client(base, fixed = {}) {
  return (method, route, { json, headers = {} } = {}) => {
    const h = { [CLIENT_HEADER]: CLIENT_ID, accept: 'application/json', ...fixed, ...headers };
    let body;
    if (method !== 'GET' && method !== 'HEAD') h['x-pirc-request'] = '1';
    if (json !== undefined) {
      body = Buffer.from(JSON.stringify(json));
      h['content-type'] = 'application/json';
      h['content-length'] = String(body.length);
    }
    return http(method, base + route, { headers: h, body });
  };
}

async function expect(label, promise, status, code) {
  const r = await promise;
  results.check(
    label,
    r.status === status && (!code || r.json?.error?.code === code),
    `status ${r.status}${r.json?.error?.code ? ' ' + r.json.error.code : ''}`,
  );
  return r;
}

async function main() {
  console.log('V2c coverage:', JSON.stringify(coverage()));
  const bins = process.env.PIRC_E2E_SKIP_BUILD ? binaries() : buildCurrent();
  const llm = await new FakeLlm().start();
  const root = makeTempDir('pair');
  let stack, appProxy, browserProxy;
  try {
    stack = await startStack({
      root,
      bins,
      llm,
      nodes: [],
      // The Gateway wants a node token even with no node.
      gatewayEnv: {
        PIRC_NODE_TOKENS: JSON.stringify({ unused: 'u'.repeat(32) }),
        PIRC_CLIENT_ADDRESS_HEADER: ADDRESS_HEADER,
      },
      proxySecret: PROXY_SECRET,
    });
    appProxy = await startAdapter({
      gateway: stack.base,
      proxySecret: PROXY_SECRET,
      identity: { host: HOST, origin: ORIGIN },
      anonymousPairing: true,
      clientAddress: (req) => req.headers[SOURCE] ?? APP_ADDRESS,
    });
    browserProxy = await startAdapter({
      gateway: stack.base,
      proxySecret: PROXY_SECRET,
      anonymousPairing: true,
    });
    const app = client(appProxy.url);
    const browser = client(browserProxy.url, { origin: browserProxy.url });
    // A proxy that passes on what it should have removed, straight at the
    // Gateway: what the Gateway itself does with it.
    const careless = client(stack.base, {
      host: HOST,
      'x-pirc-proxy-secret': PROXY_SECRET,
    });
    await exchange({ app, browser, careless });
    await sharing({ app, browser });
  } finally {
    await appProxy?.stop().catch(() => {});
    await browserProxy?.stop().catch(() => {});
    await stack?.stop().catch(() => {});
    await llm.stop().catch(() => {});
    removeDir(root);
    await stopAllProcesses();
  }
}

async function exchange({ app, browser, careless }) {
  const verifier = randomBytes(32).toString('base64url');
  const challenge = createHash('sha256').update(verifier).digest('hex');
  const request = { deviceName: 'e2e phone', platform: 'android', challenge };

  const created = await expect(
    'a request without identity is accepted',
    app('POST', '/api/pairing/requests', { json: request }),
    201,
  );
  const id = created.json?.id;
  results.check('its id is 32 characters', /^[A-Za-z0-9_-]{32}$/.test(id ?? ''), `${id?.length}`);
  const claim = `/api/pairing/requests/${id}/claim`;
  const approval = `/api/pairing/approvals/${id}`;

  await expect(
    'an empty request reaches the Gateway, not a login',
    app('POST', '/api/pairing/requests', { json: {} }),
    400,
    'invalid_input',
  );
  await expect('a claim without identity waits', app('POST', claim, { json: { verifier } }), 202);
  const intruder = { 'x-pirc-user': 'intruder@example.com' };
  await expect(
    'a claim with an identity header attached by mistake is anonymous (the proxy removes it)',
    app('POST', claim, { json: { verifier }, headers: intruder }),
    202,
  );
  await expect(
    'the Gateway itself ignores an identity header on a claim',
    careless('POST', claim, { json: { verifier }, headers: intruder }),
    202,
  );
  for (const [label, authorization] of [
    ['a device bearer', `Bearer pirc_dev_${'x'.repeat(43)}`],
    ['any other bearer', 'Bearer something'],
  ]) {
    const headers = { authorization };
    await expect(
      `a claim with ${label} is refused`,
      app('POST', claim, { json: { verifier }, headers }),
      401,
      'bearer_not_allowed',
    );
    await expect(
      `a request with ${label} is refused`,
      app('POST', '/api/pairing/requests', { json: request, headers }),
      401,
      'bearer_not_allowed',
    );
  }
  await expect(
    'a body over 4 KiB is refused',
    app('POST', claim, { json: { verifier, code: '0'.repeat(5000) } }),
    413,
  );

  // Everything else needs the login. Each of these comes with an allowed
  // Origin, so that only the missing identity can refuse it.
  for (const [method, route, json] of [
    ['GET', approval],
    ['POST', `${approval}/approve`, {}],
    ['POST', `${approval}/deny`, {}],
    ['GET', '/api/pairing/requests'],
    ['GET', claim],
    ['DELETE', claim],
    ['GET', '/api/sessions'],
    ['GET', '/api/device'],
    ['POST', '/api/devices', { name: 'x' }],
  ]) {
    await expect(
      `without identity, ${method} ${route.replace(id, '<id>')} is refused`,
      app(method, route, { json, headers: { origin: ORIGIN } }),
      401,
      'unauthenticated',
    );
  }
  // Other spellings, as a proxy that forwards the path as written would pass
  // them on: the Gateway takes each for another route, which needs identity.
  for (const route of [
    '//api/pairing/requests',
    '/api//pairing/requests',
    '/api/pairing/requests/',
    '/api/pairing%2Frequests',
    '/api/%70airing/requests',
    '/API/pairing/requests',
    `${claim}/`,
    `/api/pairing/requests/${id}/x/claim`,
    `/api/pairing/requests/../approvals/${id}/approve`,
    `/api/pairing/requests/%2e%2e/approvals/${id}/approve`,
  ]) {
    const r = await careless('POST', route, { json: { verifier }, headers: { origin: ORIGIN } });
    results.check(
      `without identity, POST ${route.replace(id, '<id>')} is not accepted`,
      r.status === 401 && r.json?.error?.code === 'unauthenticated',
      `status ${r.status} ${r.json?.error?.code ?? ''}`,
    );
  }

  const view = await expect(
    'the signed-in browser reads the request, still pending',
    browser('GET', approval),
    200,
  );
  results.check(
    'no refused attempt decided it',
    view.json?.status === 'pending',
    view.json?.status,
  );
  const approved = await expect(
    'the signed-in browser approves',
    browser('POST', `${approval}/approve`, { json: {} }),
    200,
  );
  const code = approved.json?.code;
  results.check('the browser is shown a 6-digit code', /^\d{6}$/.test(code ?? ''));
  const paired = await expect(
    'the app claims its token without identity',
    app('POST', claim, { json: { verifier, code } }),
    200,
  );
  const token = paired.json?.token;
  results.check('the claim returns a device token', /^pirc_dev_/.test(token ?? ''));
  const device = await expect(
    'the token works on GET /api/device',
    app('GET', '/api/device', { headers: { authorization: `Bearer ${token}` } }),
    200,
  );
  results.check(
    'the device is the one that was asked for',
    device.json?.device?.name === request.deviceName &&
      device.json?.device?.id === paired.json?.device?.id,
    device.json?.device?.name,
  );
  const devices = await browser('GET', '/api/devices');
  results.check(
    `the device belongs to ${USER}, who approved it`,
    devices.status === 200 && devices.text.includes(paired.json?.device?.id ?? 'missing'),
    `status ${devices.status}`,
  );
}

/** The open requests shared between the addresses the proxy states. */
async function sharing({ app, browser }) {
  const ask = async (from, extra = {}) => {
    const verifier = randomBytes(32).toString('base64url');
    const challenge = createHash('sha256').update(verifier).digest('hex');
    const r = await app('POST', '/api/pairing/requests', {
      json: { deviceName: 'e2e phone', platform: 'android', challenge },
      headers: { [SOURCE]: from, ...extra },
    });
    return { status: r.status, id: r.json?.id, verifier };
  };
  const read = (one) =>
    app('POST', `/api/pairing/requests/${one.id}/claim`, { json: { verifier: one.verifier } });
  const approval = (one) => `/api/pairing/approvals/${one.id}`;

  // What the client says about itself is replaced by the proxy.
  const forged = await ask('192.0.2.1', { [ADDRESS_HEADER]: '198.51.100.66' });
  const view = await browser('GET', approval(forged));
  results.check(
    'the approval page is told the address the proxy states, not the client',
    view.json?.sourceAddress === '192.0.2.1' && Number.isInteger(view.json?.createdAt),
    `${view.json?.sourceAddress} ${view.json?.createdAt}`,
  );

  // Fill the store: `forged` (read in a browser) and seven more from the
  // first address, eight from the second, four from the third.
  const first = [forged];
  for (let i = 0; i < 7; i++) first.push(await ask('192.0.2.1'));
  results.check(
    'eight requests from one address are accepted',
    first.every((one) => one.status === 201),
    first.map((one) => one.status).join(' '),
  );
  const ninth = await ask('192.0.2.1', { [ADDRESS_HEADER]: '198.51.100.67' });
  results.check(
    'the ninth is refused, whatever address the client states',
    ninth.status === 429,
    `status ${ninth.status}`,
  );
  await expect(
    'the oldest of the other seven is approved',
    browser('POST', `${approval(first[1])}/approve`, { json: {} }),
    200,
  );
  const others = [];
  for (let i = 0; i < 12; i++) others.push(await ask(i < 8 ? '192.0.2.2' : '192.0.2.3'));
  results.check(
    'the store is filled to twenty',
    others.every((one) => one.status === 201),
    others.map((one) => one.status).join(' '),
  );

  const late = await ask('192.0.2.4');
  results.check('a new address still pairs', late.status === 201, `status ${late.status}`);
  await expect(
    'the oldest that may go, of the address that holds most, is told it was replaced',
    read(first[2]),
    404,
    'pairing_replaced',
  );
  await expect('the request a browser read keeps its place', read(first[0]), 202);
  await expect('the approved request keeps its place', read(first[1]), 202);
}

try {
  await main();
} catch (error) {
  results.add('V2c aborted', 'fail', String(error?.stack ?? error));
}
console.log(
  `V2c: ${results.rows.length - results.failed.length} passed, ${results.failed.length} failed`,
);
process.exit(results.failed.length ? 1 : 0);
