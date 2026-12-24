/** An Android phone's Chrome for web-perf.mjs, over `adb`.
 *
 * DevTools reaches Chrome through `adb forward` of its socket; the phone
 * reaches this machine's servers through `adb reverse`, on the same port, so
 * the page's address is `http://127.0.0.1:<port>` on both sides: a secure
 * context, and the Origin the proxy adapter expects. Taps, swipes and Back are
 * the phone's own input (`adb shell input`), so the real on-screen keyboard
 * opens and closes. No input is sent unless Chrome is the app in front.
 */
import { execFileSync } from 'node:child_process';
import { connectChrome } from './browser.mjs';
import { sleep } from './lib.mjs';

/** A reason the phone cannot be measured, said without a stack trace. */
export class PhoneError extends Error {}

const CHROME = 'com.android.chrome';

function run(adb, args) {
  try {
    return execFileSync(adb, args, {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
      timeout: 30000,
    });
  } catch (error) {
    if (error.code === 'ENOENT')
      throw new PhoneError(
        `adb was not found (${adb}). Install Android platform-tools, or set PIRC_ADB to its path.`,
      );
    throw new PhoneError(
      `adb ${args.join(' ')} failed: ${String(error.stderr || error.message).trim()}`,
    );
  }
}

/** The serial of the one phone to use. */
function pickDevice(adb) {
  const lines = run(adb, ['devices'])
    .split('\n')
    .slice(1)
    .map((line) => line.trim().split(/\s+/))
    .filter(([serial, state]) => serial && state);
  const chosen = process.env.ANDROID_SERIAL;
  const found = chosen ? lines.filter(([serial]) => serial === chosen) : lines;
  if (found.length === 0)
    throw new PhoneError(
      'No Android phone is connected. Connect it with a USB cable, turn on USB debugging ' +
        '(Settings > Developer options), unlock it, accept the "Allow USB debugging" prompt, ' +
        'and run this command again. `adb devices` must list it as "device".',
    );
  const ready = found.filter(([, state]) => state === 'device');
  if (ready.length === 0)
    throw new PhoneError(
      `The phone is connected but not usable (adb says "${found[0][1]}"). ` +
        'Unlock it and accept the "Allow USB debugging" prompt, then run this command again.',
    );
  if (ready.length > 1)
    throw new PhoneError(
      `More than one device is connected (${ready.map(([s]) => s).join(', ')}). ` +
        'Set ANDROID_SERIAL to the phone to measure.',
    );
  return ready[0][0];
}

/** Chrome on the connected phone, started if it is not running. */
export async function openPhone() {
  const adb = process.env.PIRC_ADB || 'adb';
  const serial = pickDevice(adb);
  const shell = (...args) => run(adb, ['-s', serial, 'shell', ...args]);
  const device = (...args) => run(adb, ['-s', serial, ...args]);
  if (!/mWakefulness=Awake/.test(shell('dumpsys', 'power')))
    throw new PhoneError('The phone screen is off. Unlock the phone and keep the screen on.');
  shell('am', 'start', '-n', `${CHROME}/com.google.android.apps.chrome.Main`);
  const reversed = new Set();
  let forwarded;
  let browser;
  let calibration;

  const inFront = () =>
    shell('dumpsys', 'window')
      .split('\n')
      .some((line) => /mCurrentFocus|mFocusedApp/.test(line) && line.includes(CHROME));
  const input = (...args) => {
    if (!inFront())
      throw new PhoneError(
        'Chrome is no longer the app in front on the phone, so no more input was sent. ' +
          'Keep the phone unlocked, leave it alone while the run lasts, and run it again.',
      );
    shell('input', ...args.map(String));
  };
  /** A point of the page (CSS pixels) on the screen. */
  const onScreen = ({ x, y }) => {
    if (!calibration) throw new Error('the phone was not calibrated');
    return {
      x: Math.round(calibration.x + x * calibration.dpr),
      y: Math.round(calibration.y + y * calibration.dpr),
    };
  };

  const phone = {
    serial,
    model: shell('getprop', 'ro.product.model').trim(),
    android: shell('getprop', 'ro.build.version.release').trim(),
    async connect() {
      const deadline = Date.now() + 20000;
      while (!shell('cat', '/proc/net/unix').includes('chrome_devtools_remote')) {
        if (Date.now() > deadline)
          throw new PhoneError(
            'Chrome on the phone offers no DevTools socket. Open Chrome, finish its first-run ' +
              'screens, check that USB debugging is on, and run this command again.',
          );
        await sleep(500);
      }
      forwarded = device('forward', 'tcp:0', 'localabstract:chrome_devtools_remote').trim();
      const version = await (await fetch(`http://127.0.0.1:${forwarded}/json/version`)).json();
      browser = await connectChrome(
        version.webSocketDebuggerUrl.replace(/^ws:\/\/[^/]*\//, `ws://127.0.0.1:${forwarded}/`),
      );
      return browser;
    },
    /** Let the phone reach port `port` of this machine as its own. */
    reverse(port) {
      device('reverse', `tcp:${port}`, `tcp:${port}`);
      reversed.add(port);
    },
    unreverse(port) {
      if (!reversed.delete(port)) return;
      device('reverse', '--remove', `tcp:${port}`);
    },
    /** Learn where the page is on the screen: one tap in the middle of a blank
     * page of ours, which reports where it landed. */
    async calibrate(page) {
      const size = /(\d+)x(\d+)\s*$/.exec(shell('wm', 'size').trim());
      if (!size) throw new PhoneError('`adb shell wm size` gave no screen size');
      const [x, y] = [Math.round(Number(size[1]) / 2), Math.round(Number(size[2]) / 2)];
      await page.send('Page.bringToFront');
      await sleep(500);
      await page.evaluate(`window.__tap = undefined;
        addEventListener('pointerdown', (e) => (window.__tap = [e.clientX, e.clientY]), { once: true })`);
      input('tap', x, y);
      await sleep(600);
      const tap = await page.evaluate('window.__tap');
      const dpr = await page.evaluate('devicePixelRatio');
      if (!tap)
        throw new PhoneError(
          'A tap in the middle of the screen did not reach the test page. Close any dialog on ' +
            'the phone, keep Chrome in front, and run this command again.',
        );
      calibration = { x: x - tap[0] * dpr, y: y - tap[1] * dpr, dpr };
    },
    tap(point) {
      const at = onScreen(point);
      input('tap', at.x, at.y);
    },
    swipe(from, to, ms) {
      const a = onScreen(from);
      const b = onScreen(to);
      input('swipe', a.x, a.y, b.x, b.y, Math.round(ms));
    },
    /** Back, which closes the keyboard when it is open. Only call it then:
     * with no keyboard it leaves the page. */
    back() {
      input('keyevent', 4);
    },
    keyboardShown: () => /mInputShown=true/.test(shell('dumpsys', 'input_method')),
    /** Take back every port this run opened; also when it is interrupted. */
    release() {
      for (const port of [...reversed]) phone.unreverse(port);
      if (forwarded) device('forward', '--remove', `tcp:${forwarded}`);
      forwarded = undefined;
    },
    async close() {
      phone.release();
      await browser?.close();
    },
  };
  process.once('exit', () => {
    try {
      phone.release();
    } catch {
      /* the phone is gone */
    }
  });
  return phone;
}
