// The checks of scripts/package-macos-app.ts that need no Mac. The build, the
// zip, the signature and the start are run by the Client workflow's macos job,
// with the same script.
import { expect, it } from 'bun:test';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import {
  BUNDLE_ID,
  NOTICE_ASSETS,
  checkAppInfo,
  checkNotices,
  checkZipEntries,
  noticePackages,
  processOf,
} from '../package-macos-app.js';

const repo = path.resolve(import.meta.dir, '../..');

it('takes only an Info.plist of this very release', () => {
  const info = {
    CFBundleIdentifier: BUNDLE_ID,
    PircVersion: '0.11.0-dev.3',
    CFBundleShortVersionString: '0.11.0',
    CFBundleVersion: '81',
  };
  expect(() => checkAppInfo(info, '0.11.0-dev.3', 81)).not.toThrow();
  for (const [key, value] of [
    // What Flutter would put there by itself for dev.3.
    ['CFBundleShortVersionString', '0.11.0.3'],
    ['CFBundleShortVersionString', '0.11.0-dev.3'],
    ['PircVersion', '0.11.0-dev.2'],
    ['PircVersion', undefined],
    ['CFBundleVersion', '80'],
    ['CFBundleIdentifier', 'com.example.app'],
  ] as const)
    expect(() => checkAppInfo({ ...info, [key]: value }, '0.11.0-dev.3', 81), key).toThrow(key);
  expect(() => checkAppInfo(info, '0.11.0', 81)).toThrow('PircVersion');
});

it('uses the bundle identifier of the Xcode project', () => {
  expect(
    readFileSync(path.join(repo, 'apps/app/macos/Runner/Configs/AppInfo.xcconfig'), 'utf8'),
  ).toContain(`PRODUCT_BUNDLE_IDENTIFIER = ${BUNDLE_ID}\n`);
});

const rule = `\n${'-'.repeat(80)}\n`;
const notices = [
  'pirc_workspace\n\nGNU AFFERO GENERAL PUBLIC LICENSE',
  'skia\nharfbuzz\n\nCopyright (c) 2011 Google Inc.\n\nshare_plus is only named in this text',
  'connectivity_plus\n\nBSD',
].join(rule);

it('wants a licence for pirc, the engine and every macOS plugin', () => {
  expect([...noticePackages(notices)]).toEqual([
    'pirc_workspace',
    'skia',
    'harfbuzz',
    'connectivity_plus',
  ]);
  expect(() => checkNotices(notices, ['connectivity_plus'])).not.toThrow();
  // A name in a licence's text is not an entry.
  expect(() => checkNotices(notices, ['connectivity_plus', 'share_plus'])).toThrow(
    'no licence in the app for share_plus',
  );
  expect(() => checkNotices('connectivity_plus\n\nBSD', ['connectivity_plus'])).toThrow(
    'pirc_workspace, skia',
  );
});

it('looks for the notice files the app registers', () => {
  const registered = ['packages/pirc_render', 'packages/pirc_ui'].flatMap((member) =>
    [
      ...readFileSync(path.join(repo, member, 'lib/src/licenses.dart'), 'utf8').matchAll(
        /'([\w.-]+-license\.txt)'|\/assets\/([\w.-]+-license\.txt)'/g,
      ),
    ].map((found) => `${member}/assets/${found[1] ?? found[2]}`),
  );
  expect(registered.sort()).toEqual([...NOTICE_ASSETS].sort());
  for (const asset of NOTICE_ASSETS)
    expect(() => readFileSync(path.join(repo, asset))).not.toThrow();
});

it('takes a zip that holds the app and no metadata files', () => {
  const app = ['pirc.app/', 'pirc.app/Contents/', 'pirc.app/Contents/MacOS/pirc'];
  expect(() => checkZipEntries(app)).not.toThrow();
  for (const wrong of [
    [],
    [...app, 'pirc.app/Contents/MacOS/._pirc'],
    [...app, '__MACOSX/pirc.app/._Contents'],
    ['Contents/MacOS/pirc'],
  ])
    expect(() => checkZipEntries(wrong)).toThrow('zip');
});

it('finds the started app by the unpacked copy it runs from', () => {
  const listing = [
    '    1 /sbin/launchd',
    '  301 /Applications/pirc.app/Contents/MacOS/pirc',
    '  402 /private/var/folders/x/T/pirc-macos-app-Ab1/pirc.app/Contents/MacOS/pirc',
  ].join('\n');
  expect(processOf(listing, '/pirc-macos-app-Ab1/pirc.app/Contents/MacOS/pirc')).toBe(402);
  expect(processOf(listing, '/pirc-macos-app-Zz9/pirc.app/Contents/MacOS/pirc')).toBeUndefined();
});

it('opens the app on a CI runner only', () => {
  const source = readFileSync(path.join(repo, 'scripts/package-macos-app.ts'), 'utf8');
  const main = source.slice(source.indexOf('if (import.meta.main)'));
  expect(main.indexOf("process.env.GITHUB_ACTIONS !== 'true'")).toBeGreaterThan(0);
  expect(main.indexOf("process.env.GITHUB_ACTIONS !== 'true'")).toBeLessThan(
    main.indexOf('flutter'),
  );
});
