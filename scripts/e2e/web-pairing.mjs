/** The two approval pages of the Web build in a real browser: part of
 * `web-bundle.mjs`, which serves the bundle behind the adapter in front of a
 * real Gateway.
 *
 * "The phone" is an adapter that adds no identity, as a proxy does for a
 * client without a login: it creates a pairing request, claims it with the
 * code read from the browser's screen and then uses its device token. "The
 * browser" adds the fixture identity, opens the address the Gateway names
 * (`/?pair=<id>`, `/?nativeManagement=<id>`) and presses the app's own
 * buttons. A control serves a bundle that loses the query of its address and
 * must not find the approval page.
 */
import { createHash, randomBytes } from 'node:crypto';
import path from 'node:path';
import {
  CLIENT_HEADER,
  CLIENT_ID,
  HOST,
  ORIGIN,
  PROXY_SECRET,
  http,
  removeDir,
  sleep,
  startAdapter,
  until,
} from './lib.mjs';
import { BUNDLE_DIR, copyBundle } from './web-static.mjs';

const PHONE = 'e2e phone';

/** A verifier only the phone holds, and the challenge it sends for it. */
function secret() {
  const verifier = randomBytes(32).toString('base64url');
  return { verifier, challenge: createHash('sha256').update(verifier).digest('hex') };
}

/** JSON requests of the phone, with the headers every pirc client sends. */
const phoneClient =
  (base) =>
  (method, route, { json, headers = {} } = {}) => {
    const h = { [CLIENT_HEADER]: CLIENT_ID, accept: 'application/json', ...headers };
    let body;
    if (method !== 'GET') h['x-pirc-request'] = '1';
    if (json !== undefined) {
      body = Buffer.from(JSON.stringify(json));
      h['content-type'] = 'application/json';
      h['content-length'] = String(body.length);
    }
    return http(method, base + route, { headers: h, body });
  };

const names = (nodes) => nodes.map((node) => node.name);
/** A node named exactly `text`: a page's title, whatever role the engine gives
 * it. */
const titled = (text) => (nodes) => names(nodes).includes(text);
const says = (text) => (nodes) => names(nodes).some((name) => name.includes(text));

/** Where the button named exactly `name` is; null until it can be pressed. */
const buttonAt = (page, name) =>
  page.evaluate(`(() => {
    document.querySelector('flt-semantics-placeholder')?.click();
    const node = [...document.querySelectorAll('flt-semantics[role="button"]')].find(
      (n) => (n.getAttribute('aria-label') ?? n.textContent).trim() === ${JSON.stringify(name)},
    );
    if (!node || node.getAttribute('aria-disabled') === 'true') return null;
    const box = node.getBoundingClientRect();
    return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  })()`);

/** Press the button `name` with the mouse, once the page has stopped moving it,
 * and see that the press landed on it; one that fell beside it is made again. */
async function pressButton(page, name, ms) {
  const find = () => until(() => buttonAt(page, name), `the button "${name}"`, ms);
  for (let left = 5; left > 0; left--) {
    let at = await find();
    for (let since = Date.now(); Date.now() - since < 500; ) {
      await sleep(100);
      const now = await find();
      if (now.x !== at.x || now.y !== at.y) since = Date.now();
      at = now;
    }
    await page.evaluate(`addEventListener('pointerdown', (event) => {
      const node = event.target.closest?.('flt-semantics[role="button"]');
      const label = node?.getAttribute('aria-label') ?? node?.textContent ?? '';
      window.e2eLanded = label.trim() === ${JSON.stringify(name)};
    }, { capture: true, once: true }), window.e2eLanded = undefined`);
    const button = { ...at, button: 'left', clickCount: 1 };
    await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', ...at });
    await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...button });
    await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...button });
    const landed = await until(
      async () => {
        const hit = await page.evaluate('window.e2eLanded');
        return hit === undefined ? undefined : { hit };
      },
      `the press on "${name}"`,
      ms,
    );
    if (landed.hit) return;
  }
  throw new Error(`the button "${name}" kept moving away from the press`);
}

/** Every text the page shows or lets be read, selectable text included. */
async function texts(page) {
  const { nodes } = await page.send('Accessibility.getFullAXTree');
  return [
    ...nodes
      .filter((node) => !node.ignored)
      .flatMap((node) => [node.name?.value, node.value?.value]),
    ...(await page.evaluate(
      `[...document.querySelectorAll('flt-semantics, flt-semantics input, flt-semantics textarea')]
        .flatMap((n) => [n.getAttribute('aria-label'), n.value,
          n.children.length === 0 ? n.textContent : null])`,
    )),
  ]
    .filter((text) => typeof text === 'string' && text.trim() !== '')
    .map((text) => text.trim());
}

/** The 6-digit code on the screen, as the approval page groups it. It is
 * selectable text, which Flutter Web gives a text field of the semantics tree
 * that holds the text only once it is pressed: press it, as a person does who
 * selects it. */
async function codeOnScreen(page, ms) {
  let seen = [];
  return until(
    async () => {
      seen = await texts(page);
      const found = seen.map((text) => /^(\d{3}) (\d{3})$/.exec(text)).find(Boolean);
      if (found) return found[1] + found[2];
      const at = await page.evaluate(`(() => {
        const field = document.querySelector('flt-semantics textarea, flt-semantics input');
        const box = field?.getBoundingClientRect();
        return box ? { x: box.x + box.width / 2, y: box.y + box.height / 2 } : null;
      })()`);
      if (at) {
        const button = { ...at, button: 'left', clickCount: 1 };
        await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...button });
        await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...button });
        await sleep(300);
      }
      return undefined;
    },
    'the code on the screen',
    ms,
  ).catch((error) => {
    throw new Error(`${error.message}; the page shows ${JSON.stringify(seen.slice(0, 40))}`);
  });
}

export async function checkPairing(context, tools) {
  const { results, openBundle, shown, signedIn, bootMs } = tools;
  // No identity on anything: the phone has no login.
  const phoneProxy = await startAdapter({
    gateway: context.stack.base,
    proxySecret: PROXY_SECRET,
    identity: { host: HOST, origin: ORIGIN },
    anonymousPairing: true,
  });
  const phone = phoneClient(phoneProxy.url);
  let browser;
  try {
    browser = await openBundle({
      ...context,
      name: 'pairing',
      dir: BUNDLE_DIR,
      anonymousPairing: true,
    });
    const { adapter, page } = browser;
    const read = (route) => adapter.log.find((r) => r.method === 'GET' && r.path === route);
    const openApproval = async (address, title) => {
      await page.goto(adapter.url + address, { timeout: bootMs });
      await shown(page, titled(title), `the page "${title}"`);
    };
    const request = async () => {
      const keys = secret();
      const created = await phone('POST', '/api/pairing/requests', {
        json: { deviceName: PHONE, platform: 'android', challenge: keys.challenge },
      });
      if (created.status !== 201)
        throw new Error(`pairing request: ${created.status} ${created.text}`);
      const claim = (code) =>
        phone('POST', `/api/pairing/requests/${created.json.id}/claim`, {
          json: { verifier: keys.verifier, ...(code ? { code } : {}) },
        });
      return { id: created.json.id, address: created.json.approvePath, claim };
    };

    // Approve: the whole exchange.
    const first = await request();
    const waiting = await first.claim();
    results.check(
      'the phone asks without a login and waits for an approval',
      first.address === `/?pair=${first.id}` && waiting.status === 202,
      `approve at /?pair=<id>, claim ${waiting.status} ${waiting.json?.status}`,
    );
    await openApproval(first.address, `Pair ${PHONE}?`);
    const view = read(`/api/pairing/approvals/${first.id}`);
    results.check(
      '/?pair= opens the approval page with the request it names',
      view?.status === 200,
      `"Pair ${PHONE}?", GET ${view?.status}`,
    );
    await shown(page, says('Platform: android'), 'the platform of the device');
    await pressButton(page, 'Approve', bootMs);
    const code = await codeOnScreen(page, bootMs);
    const wrong = await first.claim(String((Number(code) + 1) % 1_000_000).padStart(6, '0'));
    results.check(
      'control: a code that is not the one on the screen gets no token',
      wrong.status === 403 && wrong.json?.error?.code === 'invalid_code' && !wrong.json?.token,
      `${wrong.status} ${wrong.json?.error?.code}`,
    );
    const claimed = await first.claim(code);
    const token = claimed.json?.token;
    results.check(
      'the code on the screen claims the device token',
      claimed.status === 200 && /^pirc_dev_/.test(token ?? ''),
      `claim ${claimed.status}`,
    );
    const bearer = { authorization: `Bearer ${token}` };
    const me = await phone('GET', '/api/device', { headers: bearer });
    results.check(
      'the token works on GET /api/device',
      me.status === 200 && me.json?.device?.name === PHONE,
      `${me.status}, "${me.json?.device?.name}"`,
    );

    // Deny.
    const second = await request();
    await openApproval(second.address, `Pair ${PHONE}?`);
    await pressButton(page, 'Deny', bootMs);
    await shown(page, says('Denied. The device was not paired.'), 'the denial', bootMs);
    const refused = await second.claim();
    results.check(
      'a denied request says so and gives the phone nothing',
      refused.status === 410 && !refused.json?.token,
      `claim ${refused.status} ${refused.json?.error?.code}`,
    );

    // Management access, asked for by the phone just paired.
    const keys = secret();
    const wanted = await phone('POST', '/api/native-management/requests', {
      headers: bearer,
      json: { challenge: keys.challenge, capabilities: ['devices:read', 'devices:revoke'] },
    });
    if (wanted.status !== 201)
      throw new Error(`management request: ${wanted.status} ${wanted.text}`);
    const { id, verificationPath } = wanted.json;
    await openApproval(verificationPath, `${PHONE} asks for access`);
    const asked = read(`/api/native-management/requests/${id}`);
    await pressButton(page, 'Approve', bootMs);
    await shown(page, says('Approved. Go back to the app.'), 'the approval', bootMs);
    const grant = await phone('POST', `/api/native-management/requests/${id}/claim`, {
      headers: bearer,
      json: { verifier: keys.verifier },
    });
    const listed = await phone('GET', '/api/devices', {
      headers: { ...bearer, 'x-pirc-management': grant.json?.token ?? '' },
    });
    results.check(
      '/?nativeManagement= opens the request, and approving it grants the access',
      verificationPath === `/?nativeManagement=${id}` &&
        asked?.status === 200 &&
        grant.status === 200 &&
        listed.status === 200 &&
        listed.json?.devices?.some((device) => device.name === PHONE),
      `GET ${asked?.status}, claim ${grant.status}, GET /api/devices ${listed.status}`,
    );

    // The panel a phone scans, on the Devices page of the same browser. This
    // server's address names this computer, so the panel says so.
    await page.goto(`${adapter.url}/#/settings/devices`, { timeout: bootMs });
    await shown(page, says('Pair a phone'), 'the panel that pairs a phone');
    await shown(page, says(PHONE), 'the paired phone in the list');
    let onPage = [];
    await until(
      async () => {
        onPage = await texts(page);
        return (
          onPage.includes(adapter.url) &&
          onPage.some((text) => text.includes('A phone cannot reach 127.0.0.1'))
        );
      },
      'the address and the note that a phone cannot reach it',
      bootMs,
    ).catch(() => undefined);
    results.check(
      'the Devices page shows the page address and that a phone cannot reach this one',
      onPage.includes(adapter.url) &&
        onPage.some((text) => text.includes('A phone cannot reach 127.0.0.1')) &&
        onPage.some((text) => text === `QR code of the Gateway address ${adapter.url}`),
      JSON.stringify(onPage.filter((text) => text.includes('127.0.0.1')).slice(0, 4)),
    );

    // Any other query of the address is not a page: the app starts as usual.
    await page.goto(`${adapter.url}/?session=old-client-link`, { timeout: bootMs });
    await shown(page, signedIn, 'the app at an unknown query');
    const hash = await page.evaluate('location.hash');
    results.check('/ with an unknown query opens the start tab', hash === '#/chat', hash);

    // The control: the same page without the query of its address.
    const dir = copyBundle(BUNDLE_DIR, path.join(context.root, 'bundle-no-query'), {
      'flutter_bootstrap.js': (code) =>
        `history.replaceState(null, '', location.pathname);\n${code}`,
    });
    const third = await request();
    const lost = await openBundle({
      ...context,
      name: 'no-query',
      dir,
      anonymousPairing: true,
    });
    try {
      await lost.page.goto(lost.adapter.url + third.address, { timeout: bootMs });
      const nodes = await shown(lost.page, signedIn, 'the app that lost its query');
      const viewed = lost.adapter.log.some((r) => r.path.includes(third.id));
      results.check(
        'control: a bundle that loses the query of its address shows no approval page',
        !viewed && !titled(`Pair ${PHONE}?`)(nodes),
        viewed ? 'the request was read' : 'the start tab, and the request was never read',
      );
    } finally {
      await lost.stop();
      removeDir(dir);
    }
  } finally {
    await browser?.stop();
    await phoneProxy.stop();
  }
}
