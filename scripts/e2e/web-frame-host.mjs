/** The app's host of the frame for agent HTML (DocumentFrameView) with the real
 * `sandbox.html` under the headers of `nix/module.nix`, in a real browser.
 *
 * Nothing in the app opens the frame, so this drives the harness build of
 * `apps/app/tool/frame_host_harness.dart` (scripts/e2e/README.md). The page's
 * own protections against a hostile document are web-frame.mjs's.
 */
import { createServer } from 'node:http';
import { existsSync } from 'node:fs';
import path from 'node:path';
import { Results, makeTempDir, removeDir, repoRoot, sleep, until } from './lib.mjs';
import { findChrome, launchChrome } from './browser.mjs';
import { frameHeaders, staticApp, staticHeaders } from './web-static.mjs';

const BUNDLE = path.join(repoRoot, 'apps/app/build/frame_host');
/** Where the harness puts the room of the frame, in CSS pixels. */
const ROOM = { x: 40, y: 40, width: 400, height: 300 };

const chrome = process.env.PIRC_E2E_FRAME_CHROME || findChrome();
if (!chrome) {
  console.log('no Chrome or Chromium found: skipped');
  process.exit(process.env.PIRC_E2E_REQUIRE_BROWSER === '1' ? 1 : 0);
}
if (!existsSync(path.join(BUNDLE, 'main.dart.js'))) {
  console.error(`no harness build in ${BUNDLE} (scripts/e2e/README.md)`);
  process.exit(1);
}

const results = new Results('frame host');
const root = makeTempDir('frame-host');

/** Notes that the page ever held a frame: one that is refused at once can come
 * and go between two looks at the page. */
const RECORD_FRAME = `new MutationObserver((_, observer) => {
  if (!document.querySelector('iframe')) return;
  window.frameWasMade = true;
  observer.disconnect();
}).observe(document, { childList: true, subtree: true });`;

async function open(name, doc, options) {
  const app = staticApp(BUNDLE, options);
  const server = createServer(app.handler);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const browser = await launchChrome(chrome, path.join(root, name), {
    args: ['--window-size=800,600', '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'],
  });
  const page = await browser.newPage();
  await page.send('Page.enable');
  await page.send('Page.addScriptToEvaluateOnNewDocument', { source: RECORD_FRAME });
  await page.goto(`http://127.0.0.1:${server.address().port}/?doc=${doc}`, { timeout: 60000 });
  return {
    page,
    async stop() {
      await browser.close();
      server.closeAllConnections();
      server.close();
    },
  };
}

/** The frame's element as it is on screen, or null. */
const frameOf = (page) =>
  page.evaluate(`(() => {
    const frame = document.querySelector('iframe');
    if (!frame) return null;
    const { x, y, width, height } = frame.getBoundingClientRect();
    return { x, y, width, height, visible: frame.style.visibility === 'visible' };
  })()`);

/** The frame once it shows its document and has had time to take its height. */
async function shownFrame(page) {
  await until(async () => (await frameOf(page))?.visible, 'the frame', 60000);
  await sleep(1500);
  return frameOf(page);
}

/** Whether each of `points` of the screen is the red of the large document. */
async function redAt(page, points) {
  const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
  return page.evaluate(`(async () => {
    const bytes = Uint8Array.from(atob(${JSON.stringify(data)}), (c) => c.charCodeAt(0));
    const image = await createImageBitmap(new Blob([bytes], { type: 'image/png' }));
    const canvas = new OffscreenCanvas(image.width, image.height);
    const context = canvas.getContext('2d');
    context.drawImage(image, 0, 0);
    const scale = image.width / innerWidth;
    return ${JSON.stringify(points)}.map(([x, y]) => {
      const [r, g, b] = context.getImageData(x * scale, y * scale, 1, 1).data;
      return r > 200 && g < 60 && b < 60;
    });
  })()`);
}

try {
  const short = await open('short', 'short');
  try {
    const frame = await shownFrame(short.page);
    results.check(
      'the host takes the height the real page tells it',
      frame.width === ROOM.width && frame.height === 120,
      JSON.stringify(frame),
    );
  } finally {
    await short.stop();
  }

  const large = await open('large', 'large');
  try {
    const frame = await shownFrame(large.page);
    results.check(
      'a larger document stays in the room the frame has',
      ['x', 'y', 'width', 'height'].every((side) => frame[side] === ROOM[side]),
      JSON.stringify(frame),
    );
    const right = ROOM.x + ROOM.width;
    const below = ROOM.y + ROOM.height;
    const red = await redAt(large.page, [
      [ROOM.x + 200, ROOM.y + 150],
      [ROOM.x - 10, ROOM.y + 150],
      [ROOM.x + 200, ROOM.y - 10],
      [right + 10, ROOM.y + 150],
      [ROOM.x + 200, below + 10],
    ]);
    results.check(
      'and paints nothing outside it',
      red[0] && !red.slice(1).some(Boolean),
      `red inside, left, above, right, below: ${red.join(', ')}`,
    );
  } finally {
    await large.stop();
  }

  const { 'connection-allowlist': _, ...without } = frameHeaders();
  for (const [name, slug, frame] of [
    ['without Connection-Allowlist', 'no-list', without],
    ['under the headers of the other files', 'static', staticHeaders()],
  ]) {
    const refused = await open(slug, 'short', { frame });
    try {
      // The frame is made, then taken away when the page refuses or never answers.
      await until(() => refused.page.evaluate('window.frameWasMade === true'), 'the frame', 60000);
      const gone = await until(
        async () => (await frameOf(refused.page)) === null,
        'the host to give up',
        40000,
      ).catch(() => false);
      results.check(`${name}, the host shows no frame`, gone === true);
    } finally {
      await refused.stop();
    }
  }
} finally {
  removeDir(root);
}

console.log(`frame host: ${results.failed.length} failed`);
process.exit(results.failed.length ? 1 : 0);
