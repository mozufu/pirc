// The two pairing routes through the module's nginx (nix/pairing-proxy-test.nix).
// Runs as the VM test driver user (root). Forward auth is the fixture below.
//   exchange: a real Gateway behind nginx; pair from nothing.
//   sockets:  the same Gateway: a quiet event socket stays open for 150 s.
//   full:     the same Gateway with every place taken.
//   headers:  a recorder instead of the Gateway; what nginx passes on, and what
//             it sends static files with.
//   limits:   the recorder again, with fresh rate limit zones.
//   closed:   the module with exposePairingRoutes = false.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import { createServer, request } from 'node:http';

const HOST = 'pirc.test';
const ORIGIN = 'http://pirc.test';
const USER = 'fixture@example.test';
const SESSION = 'session=fixture';
const CREATE = '/api/pairing/requests';

let authCalls = 0;
const auth = createServer((req, res) => {
  authCalls++;
  const signedIn = req.headers.cookie === SESSION;
  res.writeHead(signedIn ? 200 : 401, signedIn ? { 'Remote-User': USER } : {});
  res.end();
});
auth.listen(9091, '127.0.0.1');
await once(auth, 'listening');

// Every request comes from a loopback address of its own unless it names one,
// so that the rate limits of one check do not reach into the next.
let addresses = 0;
const nextAddress = () => {
  addresses++;
  return `127.0.${1 + Math.floor(addresses / 250)}.${1 + (addresses % 250)}`;
};

/** One request to nginx, the path exactly as given. */
function send(method, path, { headers = {}, body, from = nextAddress() } = {}) {
  return new Promise((resolve, reject) => {
    const h = {
      host: HOST,
      'x-pirc-client': 'pirc-app/2',
      'x-pirc-request': '1',
      ...headers,
    };
    if (body !== undefined) {
      h['content-type'] = 'application/json';
      h['content-length'] = String(Buffer.byteLength(body));
    }
    const outgoing = request(
      { host: '127.0.0.1', port: 80, method, path, headers: h, localAddress: from, agent: false },
      (response) => {
        let text = '';
        response.setEncoding('utf8');
        response.on('data', (part) => (text += part));
        response.on('end', () => {
          let json;
          try {
            json = JSON.parse(text);
          } catch {
            json = undefined;
          }
          resolve({
            status: response.statusCode,
            type: response.headers['content-type'] ?? '',
            headers: response.headers,
            text,
            json,
          });
        });
      },
    );
    outgoing.setTimeout(20000, () => outgoing.destroy(new Error(`timeout: ${method} ${path}`)));
    outgoing.on('error', reject);
    outgoing.end(body);
  });
}

const passed = (what) => console.log(`[PASS] ${what}`);

async function exchange() {
  const verifier = randomBytes(32).toString('base64url');
  const challenge = createHash('sha256').update(verifier).digest('hex');
  const ask = JSON.stringify({ deviceName: 'vm phone', platform: 'android', challenge });

  const asker = '127.7.0.1';
  const created = await send('POST', CREATE, {
    body: ask,
    from: asker,
    headers: { 'x-pirc-client-address': '198.51.100.66' },
  });
  assert.equal(created.status, 201, created.text);
  const { id } = created.json;
  const claim = `${CREATE}/${id}/claim`;
  const approval = `/api/pairing/approvals/${id}`;
  const waiting = await send('POST', claim, { body: JSON.stringify({ verifier }) });
  assert.equal(waiting.status, 202, waiting.text);
  const spoofed = await send('POST', claim, {
    headers: { 'x-pirc-user': 'intruder@example.test', cookie: SESSION },
    body: JSON.stringify({ verifier }),
  });
  assert.equal(spoofed.status, 202, spoofed.text);
  assert.equal(authCalls, 0, 'the two routes must not ask forward auth');
  passed('request and claim are accepted without a login; forward auth is not asked');

  for (const authorization of [`Bearer pirc_dev_${'x'.repeat(43)}`, 'Bearer other']) {
    for (const [path, body] of [
      [CREATE, ask],
      [claim, JSON.stringify({ verifier })],
    ]) {
      const refused = await send('POST', path, { headers: { authorization }, body });
      assert.equal(refused.status, 401, refused.text);
      assert.equal(refused.json?.error?.code, 'bearer_not_allowed', refused.text);
    }
  }
  passed('a bearer token on either route is refused by the gateway');

  for (const path of [CREATE, claim]) {
    for (const method of ['GET', 'HEAD', 'PUT', 'PATCH', 'DELETE', 'OPTIONS']) {
      assert.equal((await send(method, path)).status, 403, `${method} ${path}`);
    }
  }
  passed('any other method on the two paths is refused by nginx');

  for (const [method, path] of [
    ['GET', approval],
    ['POST', `${approval}/approve`],
    ['POST', `${approval}/deny`],
    ['GET', '/api/sessions'],
    ['POST', '/api/devices'],
  ]) {
    const before = authCalls;
    const refused = await send(method, path, {
      headers: { origin: ORIGIN, 'x-pirc-user': USER },
      body: method === 'POST' ? '{}' : undefined,
    });
    assert.equal(refused.status, 401, `${method} ${path}`);
    assert.equal(authCalls, before + 1, `${method} ${path} must ask forward auth`);
  }
  passed('the approval routes and other /api/ routes still need the login');

  const shown = await send('GET', approval, { headers: { cookie: SESSION } });
  assert.equal(shown.status, 200, shown.text);
  assert.equal(shown.json.sourceAddress, asker, shown.text);
  assert(Number.isInteger(shown.json.createdAt), shown.text);
  passed('the gateway is told the address nginx sees, not the one the client states');

  const approved = await send('POST', `${approval}/approve`, {
    headers: { origin: ORIGIN, cookie: SESSION },
    body: '{}',
  });
  assert.equal(approved.status, 200, approved.text);
  const { code } = approved.json;
  assert.match(code, /^\d{6}$/);
  const paired = await send('POST', claim, { body: JSON.stringify({ verifier, code }) });
  assert.equal(paired.status, 200, paired.text);
  const { token } = paired.json;
  assert.match(token, /^pirc_dev_/);
  const device = await send('GET', '/api/device', {
    headers: { authorization: `Bearer ${token}` },
  });
  assert.equal(device.status, 200, device.text);
  assert.equal(device.json.device.id, paired.json.device.id);
  passed('a browser approves and the app claims a token that works');

  // {"p":"..."} of exactly this many bytes.
  const sized = (bytes) => JSON.stringify({ p: 'a'.repeat(bytes - 8) });
  assert.equal(Buffer.byteLength(sized(4096)), 4096);
  for (const path of [CREATE, claim]) {
    const whole = await send('POST', path, { body: sized(4096) });
    assert.equal(whole.json?.error?.code, 'invalid_input', whole.text);
    const over = await send('POST', path, { body: sized(4097) });
    assert.equal(over.status, 413, over.text);
    assert.match(over.type, /^text\/html/);
  }
  passed('4 KiB reaches the gateway, one byte more stops at nginx');

  const logs = [
    execFileSync('journalctl', ['-b', '-u', 'nginx', '-u', 'pirc', '--no-pager'], {
      encoding: 'utf8',
      maxBuffer: 32 * 1024 * 1024,
    }),
    readFileSync('/var/log/nginx/access.log', 'utf8'),
  ].join('\n');
  assert(logs.includes(claim), 'the access log has the claim');
  for (const [name, secret] of Object.entries({ verifier, challenge, token })) {
    assert(!logs.includes(secret), `a log holds the ${name}`);
  }
  passed('no log of nginx or the gateway holds the verifier, the challenge or the token');
}

/** Every place taken, from addresses of their own beyond one rate limit each. */
/** How long the quiet socket has to stay open: past nginx's default 60 s twice. */
const QUIET_MS = 150_000;

/**
 * A hint socket through nginx on which nothing happens. Only the Gateway's
 * pings arrive; neither nginx nor the Gateway may close it.
 */
async function sockets() {
  const outgoing = request({
    host: '127.0.0.1',
    port: 80,
    method: 'GET',
    path: '/api/hints?client=pirc-app%2F2&pots=1',
    localAddress: nextAddress(),
    headers: {
      host: HOST,
      origin: ORIGIN,
      cookie: SESSION,
      connection: 'Upgrade',
      upgrade: 'websocket',
      'sec-websocket-version': '13',
      'sec-websocket-key': randomBytes(16).toString('base64'),
    },
  });
  outgoing.end();
  const [response, socket, head] = await Promise.race([
    once(outgoing, 'upgrade'),
    once(outgoing, 'response').then(([refused]) => {
      throw new Error(`the upgrade was refused: ${refused.statusCode}`);
    }),
  ]);
  assert.equal(response.statusCode, 101);
  // The Gateway sends short unmasked frames here: two bytes and the payload.
  let pending = Buffer.from(head);
  let pings = 0;
  let ended;
  const read = (part) => {
    pending = Buffer.concat([pending, part]);
    while (pending.length >= 2 && pending.length >= 2 + (pending[1] & 0x7f)) {
      const opcode = pending[0] & 0x0f;
      pending = pending.subarray(2 + (pending[1] & 0x7f));
      if (opcode === 0x8) ended = 'a close frame';
      if (opcode === 0x9) {
        pings++;
        // An empty pong, masked as a client's frames are.
        socket.write(Buffer.from([0x8a, 0x80, 0, 0, 0, 0]));
      }
    }
  };
  socket.on('data', read);
  socket.on('end', () => (ended ??= 'the end of the connection'));
  socket.on('error', (error) => (ended ??= error.message));
  read(Buffer.alloc(0));
  await new Promise((resolve) => setTimeout(resolve, QUIET_MS));
  assert.equal(ended, undefined, `the quiet socket was cut off by ${ended}`);
  assert.ok(pings >= 5, `${pings} pings in ${QUIET_MS / 1000} s`);
  socket.destroy();
  passed('a quiet event socket stays open for 150 s');
}

async function full() {
  const ask = async (from) => {
    const verifier = randomBytes(32).toString('base64url');
    const challenge = createHash('sha256').update(verifier).digest('hex');
    const body = JSON.stringify({ deviceName: 'vm phone', platform: 'android', challenge });
    const created = await send('POST', CREATE, { body, from });
    assert.equal(created.status, 201, `${from}: ${created.text}`);
    return { id: created.json.id, verifier };
  };
  const read = ({ id, verifier }) =>
    send('POST', `${CREATE}/${id}/claim`, { body: JSON.stringify({ verifier }) });

  const held = [];
  for (const [from, count] of [
    ['127.8.0.1', 6],
    ['127.8.0.2', 6],
    ['127.8.0.3', 6],
    ['127.8.0.4', 2],
  ]) {
    for (let i = 0; i < count; i++) held.push(await ask(from));
  }
  const approved = await send('POST', `/api/pairing/approvals/${held[0].id}/approve`, {
    headers: { origin: ORIGIN, cookie: SESSION },
    body: '{}',
  });
  assert.equal(approved.status, 200, approved.text);

  await ask('127.8.0.5');
  const replaced = await read(held[1]);
  assert.equal(replaced.status, 404, replaced.text);
  assert.equal(replaced.json?.error?.code, 'pairing_replaced', replaced.text);
  const kept = await read(held[0]);
  assert.equal(kept.json?.status, 'approved', kept.text);
  passed('with every place taken a new address still pairs; an approved request stays');
}

/** A server in the Gateway's place that records what arrives. */
async function recorder() {
  const seen = [];
  const server = createServer((req, res) => {
    seen.push({ method: req.method, url: req.url, headers: req.headers });
    req.resume();
    req.on('end', () => {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end('{}');
    });
  });
  server.listen(38600, '127.0.0.1');
  await once(server, 'listening');
  return { seen, server };
}

async function headers() {
  const { seen, server } = await recorder();
  const secret = readFileSync('/var/lib/pirc/daemon/proxy-secret', 'utf8').trim();
  const id = 'Ab0_-'.padEnd(32, 'z');
  const claim = `${CREATE}/${id}/claim`;
  const forged = {
    origin: ORIGIN,
    cookie: SESSION,
    'x-pirc-user': USER,
    'x-pirc-proxy-secret': 'forged',
    'x-pirc-management': 'forged',
    'x-forwarded-proto': 'https',
    'x-forwarded-for': '203.0.113.9',
    'x-pirc-client-address': '198.51.100.66',
  };
  for (const path of [CREATE, claim]) {
    seen.length = 0;
    const from = nextAddress();
    assert.equal((await send('POST', path, { headers: forged, body: '{}', from })).status, 200);
    assert.equal(seen.length, 1);
    const got = seen[0].headers;
    assert.equal(seen[0].url, path);
    for (const name of ['x-pirc-user', 'x-pirc-management', 'cookie', 'authorization']) {
      assert.equal(got[name], undefined, `${path} passed on ${name}`);
    }
    assert.equal(got['x-pirc-proxy-secret'], secret, `${path}: the proxy's secret`);
    assert.equal(got.host, HOST);
    assert.equal(got.origin, ORIGIN);
    assert.equal(got['x-forwarded-proto'], 'http');
    assert.equal(got['x-forwarded-for'], `203.0.113.9, ${from}`);
    assert.equal(got['x-pirc-client-address'], from, `${path}: the client's address`);
    assert.equal(got['x-pirc-client'], 'pirc-app/2');
    assert.equal(got['x-pirc-request'], '1');
  }
  passed(
    'identity, management, cookie and a forged secret are removed; the secret and address are set',
  );

  // The Host reaches the gateway as sent, port included, on every location.
  for (const path of [CREATE, claim, '/api/sessions']) {
    seen.length = 0;
    const headers = { host: 'pirc.test:8443', cookie: SESSION };
    assert.equal((await send('POST', path, { headers, body: '{}' })).status, 200, path);
    assert.equal(seen[0].headers.host, 'pirc.test:8443', path);
  }
  passed('the Host header is passed on as sent, port included');

  // Spellings nginx takes for one of the two paths: the gateway gets that
  // route, not what was written.
  const same = [
    ['//api//pairing//requests', CREATE],
    ['/api/pairing/%72equests', CREATE],
    ['/api/pairing%2Frequests', CREATE],
    ['/api/sessions/../pairing/requests', CREATE],
    [`/api/pairing/approvals/${id}/approve/../../../requests`, CREATE],
    [`/api/sessions/x/commands/..%2F..%2F..%2Fpairing%2Frequests`, CREATE],
    [`${CREATE}?code=123456`, CREATE],
    [`${claim}?code=123456`, claim],
    [`//api/pairing/./requests/${id}//claim`, claim],
    [`${CREATE}/${id}%2Fclaim`, claim],
  ];
  for (const [written, route] of same) {
    seen.length = 0;
    const before = authCalls;
    assert.equal((await send('POST', written, { body: '{}' })).status, 200, written);
    assert.equal(seen.length, 1, written);
    assert.equal(seen[0].url.split('?')[0], route, written);
    assert.equal(seen[0].headers['x-pirc-user'], undefined, written);
    assert.equal(authCalls, before, written);
  }
  assert.equal(seen[0].url, claim);
  passed('a normalised spelling reaches the gateway as the route itself');

  // Anything else goes to a location with forward auth.
  const other = [
    `${CREATE}/`,
    `${CREATE}%0A`,
    `${CREATE};x`,
    `${CREATE}.json`,
    `${CREATE}%00x`,
    '/API/pairing/requests',
    '/api/Pairing/requests',
    `${CREATE}/${id}`,
    `${claim}/`,
    `${claim}/x`,
    `${claim}%0A`,
    `${claim}%3F`,
    `${claim}%2F`,
    `${CREATE}/${id.slice(1)}/claim`,
    `${CREATE}/${id}z/claim`,
    `${CREATE}/${id.slice(1)}./claim`,
    `${CREATE}/${id.slice(1)}%20/claim`,
    `${CREATE}/${id.slice(1)}%0A/claim`,
    `${CREATE}/${id}%0A/claim`,
    `${CREATE}/${'a'.repeat(4000)}/claim`,
    `${CREATE}/../approvals/${id}/approve`,
    `${CREATE}/%2e%2e/approvals/${id}/approve`,
    `${CREATE}%2F..%2Fapprovals%2F${id}%2Fapprove`,
    `${claim}/../../../approvals/${id}/approve`,
    `${CREATE}/${id}/claim/..%2F..%2F..%2Fapprovals`,
  ];
  for (const written of other) {
    seen.length = 0;
    const answer = await send('POST', written, { body: '{}' });
    const shown = written.length > 120 ? `${written.slice(0, 80)}...` : written;
    // 400: nginx refuses the path itself.
    assert([400, 401].includes(answer.status), `${shown}: ${answer.status}`);
    assert.equal(seen.length, 0, `${shown} reached the gateway`);
  }
  const huge = await send('POST', `${CREATE}/${'a'.repeat(20000)}/claim`, { body: '{}' });
  assert.equal(huge.status, 414);
  passed('every other path needs the login or is refused');
  server.close();
  await staticFiles();
}

/** The static app as nginx sends it: no file may be framed but the frame for
 * agent HTML, which only the app may frame and which has no network. */
async function staticFiles() {
  const signedIn = { cookie: SESSION };
  const common = { 'referrer-policy': 'no-referrer', 'x-content-type-options': 'nosniff' };
  const checked = async (path, wanted) => {
    const answer = await send('GET', path, { headers: signedIn });
    assert.equal(answer.status, 200, `${path}: ${answer.status}`);
    for (const [name, value] of Object.entries({ ...common, ...wanted })) {
      // A header sent twice reads as both values here, and fails.
      assert.equal(answer.headers[name], value, `${path}: ${name}`);
    }
    return answer;
  };
  for (const path of ['/sandbox.html', '/sandbox.html?x=1']) {
    const page = await checked(path, {
      'content-security-policy': "sandbox allow-scripts; frame-ancestors 'self'",
      'connection-allowlist': '()',
      'x-frame-options': 'SAMEORIGIN',
      'cache-control': 'no-cache',
    });
    assert.match(page.text, /pirc:document/, `${path} is not the frame's page`);
  }
  for (const path of ['/', '/index.html', '/flutter_bootstrap.js', '/main.dart.js', '/sw.js']) {
    const file = await checked(path, {
      'content-security-policy': "frame-ancestors 'none'",
      'x-frame-options': 'DENY',
      'cache-control': 'no-cache',
    });
    assert.equal(file.headers['connection-allowlist'], undefined, path);
  }
  assert.equal((await send('GET', '/sandbox.html')).status, 401);
  passed('sandbox.html alone may be framed, has no network and needs the login like the rest');
}

async function limits() {
  const { seen, server } = await recorder();
  const id = 'a'.repeat(32);
  const claim = `${CREATE}/${id}/claim`;
  const one = '127.9.0.1';

  const creates = [];
  for (let i = 0; i < 10; i++) {
    creates.push(await send('POST', CREATE, { body: '{}', from: one }));
  }
  assert.deepEqual(
    creates.map((r) => r.status),
    [200, 200, 200, 200, 200, 200, 429, 429, 429, 429],
  );
  assert.match(creates.at(-1).type, /^text\/html/);
  assert.equal(seen.length, 6, 'a limited request does not reach the gateway');
  assert.equal((await send('POST', CREATE, { body: '{}', from: '127.9.0.2' })).status, 200);
  passed('new requests: 6 at once from one address, then 429; another address has its own');

  // The claim zone is not the one just used up.
  const claims = await Promise.all(
    Array.from({ length: 80 }, () => send('POST', claim, { body: '{}', from: one })),
  );
  const let_through = claims.filter((r) => r.status === 200).length;
  const limited = claims.filter((r) => r.status === 429).length;
  assert.equal(let_through + limited, 80);
  assert(let_through >= 21 && limited > 0, `${let_through} let through, ${limited} limited`);
  passed(`claims: a burst of 21 and more passes (${let_through}), the rest is 429 (${limited})`);

  // One app that is pairing reads its request every 2 seconds.
  await new Promise((resolve) => setTimeout(resolve, 3000));
  for (let i = 0; i < 5; i++) {
    assert.equal((await send('POST', claim, { body: '{}', from: one })).status, 200);
    await new Promise((resolve) => setTimeout(resolve, 2000));
  }
  passed('an app that polls every 2 seconds is not limited');
  server.close();
}

async function closed() {
  for (const path of [CREATE, `${CREATE}/${'a'.repeat(32)}/claim`]) {
    const before = authCalls;
    const refused = await send('POST', path, { body: '{}' });
    assert.equal(refused.status, 401, `${path}: ${refused.status}`);
    assert.equal(authCalls, before + 1, `${path} must ask forward auth`);
  }
  passed('with the option off the two routes need the login');
}

const phases = { exchange, sockets, full, headers, limits, closed };
try {
  await phases[process.argv[2]]();
} finally {
  auth.close();
}
process.exit(0);
