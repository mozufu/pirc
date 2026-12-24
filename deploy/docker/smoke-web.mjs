// The checks of deploy/docker/smoke.sh on a running `web` container:
//
//   node deploy/docker/smoke-web.mjs <base URL> <version>
//
// The response headers expected are read from nix/module.nix, as for the
// static server of the browser checks (scripts/e2e/web-static.mjs).
import { frameHeaders, staticHeaders } from '../../scripts/e2e/web-static.mjs';

const [base, version] = process.argv.slice(2);
if (!base || !version) throw new Error('usage: smoke-web.mjs <base URL> <version>');

let failures = 0;
function check(name, problems) {
  console.log(problems.length ? `FAIL web: ${name}: ${problems.join('; ')}` : `ok   web: ${name}`);
  if (problems.length) failures += 1;
}

async function get(path, headers = {}) {
  const answer = await fetch(base + path, { headers, redirect: 'manual' });
  return {
    status: answer.status,
    headers: answer.headers,
    body: Buffer.from(await answer.arrayBuffer()),
  };
}

/** What differs from a 200 with the headers `want` and no ETag. */
function served(answer, want) {
  const problems = answer.status === 200 ? [] : [`status ${answer.status}`];
  for (const [name, value] of Object.entries(want)) {
    const got = answer.headers.get(name);
    if (got !== value) problems.push(`${name} is ${got}, not ${value}`);
  }
  if (answer.headers.get('etag')) problems.push('it has an ETag');
  return problems;
}

const shared = staticHeaders();
const javascript = 'application/javascript';
const files = [
  ['/', 'text/html'],
  ['/index.html', 'text/html'],
  ['/flutter_bootstrap.js', javascript],
  ['/flutter.js', javascript],
  ['/version.json', 'application/json'],
  ['/manifest.json', 'application/json'],
  ['/sw.js', javascript],
  ['/main.dart.js', javascript],
  ['/canvaskit/canvaskit.wasm', 'application/wasm'],
];
for (const [path, type] of files) {
  const answer = await get(path);
  const got = answer.headers.get('content-type');
  check(`${path} has the static app's headers`, [
    ...served(answer, shared),
    ...(got?.startsWith(type) ? [] : [`content type ${got}, not ${type}`]),
    ...(answer.body.length ? [] : ['it is empty']),
  ]);
}

const index = (await get('/index.html')).body;
for (const [path, what] of [
  ['/no/such/file', 'a missing file falls back to index.html'],
  // Your proxy sends these to the Gateway; nothing is passed on from here.
  ['/api/health', 'the API is not passed on'],
  ['/node/connect', 'the node link is not passed on'],
]) {
  const answer = await get(path);
  check(what, [...served(answer, shared), ...(answer.body.equals(index) ? [] : ['another body'])]);
}

check('sandbox.html has headers of its own', served(await get('/sandbox.html'), frameHeaders()));

// What a browser sends to ask whether its copy still holds.
const main = await get('/main.dart.js');
const again = await get('/main.dart.js', {
  'if-modified-since': main.headers.get('last-modified') ?? new Date().toUTCString(),
});
check('a conditional request is answered in full', [
  ...served(again, shared),
  ...(again.body.equals(main.body) ? [] : ['another body']),
]);

check(
  'large files are compressed',
  main.headers.get('content-encoding') === 'gzip' ? [] : ['main.dart.js is sent uncompressed'],
);

const redirect = await get('/canvaskit');
const location = redirect.headers.get('location');
check(
  "a redirect does not name the container's address",
  redirect.status === 301 && location === '/canvaskit/'
    ? []
    : [`status ${redirect.status} to ${location}`],
);

const built = JSON.parse((await get('/version.json')).body.toString()).version;
check(`the bundle is that of ${version}`, built === version ? [] : [`it is ${built}`]);

process.exit(failures ? 1 : 0);
