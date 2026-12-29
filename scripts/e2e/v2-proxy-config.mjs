/** V2(b): static review of the reverse-proxy configuration the repository ships.
 *
 * Reads nix/module.nix (the nginx virtual host it generates; Nix is NOT
 * evaluated here) and docs/deploy/reverse-proxy.md (nginx and Traefik
 * examples; Caddy appears only as a static-file server), the nginx example
 * of docs/deploy/quickstart-linux.md and the Compose examples of
 * docs/deploy/docker.md, and looks for
 * anything that would drop, overwrite or limit the X-Pirc-Request request
 * header. It also reads the rules for the two pairing routes without identity
 * (docs/deploy/reverse-proxy.md, "Pairing routes") and fails if they would let
 * more through, and it checks that this very review catches such a change.
 * It also compares the nginx of the Compose install's `web` image
 * (deploy/docker/web.nginx.conf) with the static locations of the module: the
 * same files, headers and caching, and nothing passed on to the Gateway.
 * A pass here is a reading of text, not a run of a proxy: the module's nginx
 * runs for real in nix/pairing-proxy-test.nix (CI), the image's in
 * deploy/docker/smoke.sh (CI), and no Traefik runs.
 */
import fs from 'node:fs';
import path from 'node:path';
import { Results, repoRoot, coverage } from './lib.mjs';

const results = new Results('V2b');
const read = (rel) => fs.readFileSync(path.join(repoRoot, rel), 'utf8');
const files = {
  'nix/module.nix': read('nix/module.nix'),
  'docs/deploy/reverse-proxy.md': read('docs/deploy/reverse-proxy.md'),
  'docs/deploy/quickstart-linux.md': read('docs/deploy/quickstart-linux.md'),
  'docs/deploy/docker.md': read('docs/deploy/docker.md'),
};
console.log('V2b coverage: HEAD', coverage().head);

/** Directives that would drop, overwrite or limit a custom request header. */
const hazards = [
  [
    /proxy_pass_request_headers\s+off/i,
    'nginx: proxy_pass_request_headers off (drops every client header)',
  ],
  [
    /proxy_set_header\s+["']?x-pirc-request/i,
    'nginx: proxy_set_header X-Pirc-Request (overwrites the marker)',
  ],
  [/proxy_set_header\s+["']?x-pirc-\*/i, 'nginx: a wildcard X-Pirc-* header rewrite'],
  [
    /more_(clear|set)_input_headers[^\n]*x-pirc/i,
    'nginx (headers-more): clears or sets X-Pirc-* input headers',
  ],
  [
    /underscores_in_headers/i,
    'nginx: underscores_in_headers (irrelevant to a hyphenated name; reported if present)',
  ],
  [/ignore_invalid_headers\s+off/i, 'nginx: ignore_invalid_headers off'],
  [/large_client_header_buffers/i, 'nginx: large_client_header_buffers (a header size limit)'],
  [/header_up[^\n]*x-pirc-request/i, 'Caddy: header_up on X-Pirc-Request'],
  [/request_header[^\n]*x-pirc-request/i, 'Caddy: request_header on X-Pirc-Request'],
  [
    /customRequestHeaders[\s\S]{0,200}x-pirc-request/i,
    'Traefik: customRequestHeaders touching X-Pirc-Request',
  ],
  [
    /authRequestHeaders/i,
    'Traefik forwardAuth: authRequestHeaders allowlist (limits what the AUTH server sees, not the upstream)',
  ],
];
for (const [name, text] of Object.entries(files)) {
  const found = hazards.filter(([pattern]) => pattern.test(text)).map(([, label]) => label);
  results.check(
    `${name}: nothing drops, overwrites or limits X-Pirc-Request`,
    found.length === 0,
    found.join('; ') || 'no matching directive',
  );
}

// Which headers does each generated/documented location set explicitly?
const setHeaders = (text) =>
  [...text.matchAll(/proxy_set_header\s+(\S+)/g)].map((m) => m[1].replace(/^["']|["']$/g, ''));
const moduleApi = files['nix/module.nix'].slice(
  files['nix/module.nix'].indexOf('locations."/api/"'),
  files['nix/module.nix'].indexOf('locations."= /api/pairing/requests"'),
);
const docApi = files['docs/deploy/reverse-proxy.md'].slice(
  files['docs/deploy/reverse-proxy.md'].indexOf('location /api/ {'),
  files['docs/deploy/reverse-proxy.md'].indexOf('# Pairing:'),
);
for (const [label, block] of [
  ['nix/module.nix location "/api/"', moduleApi],
  ['docs nginx location /api/', docApi],
]) {
  const names = [...new Set(setHeaders(block))];
  results.check(
    `${label}: sets only named headers, none of them X-Pirc-Request`,
    names.length > 0 && !names.some((n) => /^x-pirc-request$/i.test(n)),
    names.join(', '),
  );
}
results.check(
  'nix/module.nix: /api/ proxies with proxy_http_version 1.1 semantics of the Nix helper (proxyWebsockets) and no header allowlist',
  /proxyWebsockets\s*=\s*true/.test(moduleApi) && !/proxy_pass_request_headers/.test(moduleApi),
  'proxyWebsockets = true; no proxy_pass_request_headers directive',
);

reviewPairingRules();
reviewWebImage();
reviewComposeExamples();
reviewStaticHeaders();

// Informational findings (never fail the run).
const mentions = /x-pirc-request/i.test(files['docs/deploy/reverse-proxy.md']);
results.add(
  'info: docs/deploy/reverse-proxy.md tells operators to pass X-Pirc-Request through unchanged',
  mentions ? 'pass' : 'not-run',
  mentions
    ? 'mentioned'
    : 'NOT mentioned (nothing there removes it either; recommend one sentence)',
);
const caddyConfig = /^\s*reverse_proxy\b/m.test(files['docs/deploy/reverse-proxy.md']);
results.add(
  'info: a Caddy reverse_proxy example exists',
  caddyConfig ? 'pass' : 'not-run',
  caddyConfig
    ? 'present'
    : 'no Caddyfile is shipped; Caddy is only named as a static-file server, so nothing to review (Caddy reverse_proxy forwards request headers unchanged by default)',
);
const bodyLimit = /client_max_body_size|clientMaxBodySize/.test(
  files['nix/module.nix'] + files['docs/deploy/reverse-proxy.md'],
);
results.add(
  'info: client_max_body_size is configured for uploads',
  bodyLimit ? 'pass' : 'not-run',
  bodyLimit
    ? 'present'
    : 'not set by the module or docs (nginx default 1m applies unless the host sets it; unrelated to the header, but uploads above 1 MiB would get 413 from nginx; Nix not evaluated so the NixOS default of services.nginx.clientMaxBodySize is not confirmed)',
);
results.add(
  'info: a real nginx/Caddy/Traefik run',
  'not-run',
  "not installed here; would need the owner's approval to install",
);

console.log(
  `V2b: ${results.rows.filter((r) => r.status === 'pass').length} passed, ${results.failed.length} failed, ${results.rows.filter((r) => r.status === 'not-run').length} informational/not-run`,
);
process.exit(results.failed.length ? 1 : 0);

// ---------------------------------------------------------------------------
// The two pairing routes without identity

/** What may pass and what must not, as the path nginx or Traefik matches. The
 * id length is the Gateway's. */
function pairingPaths() {
  const source = read('crates/pirc-gateway/src/management.rs');
  const length = Number(/const REQUEST_ID_LENGTH: usize = (\d+);/.exec(source)?.[1]);
  if (!length) throw new Error('REQUEST_ID_LENGTH not found');
  const id = 'Ab0_-'.padEnd(length, 'z');
  const create = '/api/pairing/requests';
  const claim = `${create}/${id}/claim`;
  return {
    create,
    claim,
    refused: [
      `${create}/`,
      `${create}x`,
      `${create}\n`,
      `${create}/${id}`,
      `${create}/${id}/approve`,
      `${claim}/`,
      `${claim}/x`,
      `${claim}x`,
      `${claim}\n`,
      `${create}/${id.slice(1)}/claim`,
      `${create}/${id}z/claim`,
      `${create}/${id.slice(1)}./claim`,
      `${create}/${id.slice(1)}//claim`,
      `${create}/a/b/claim`,
      `/x${create}`,
      `/x${claim}`,
      '/API/pairing/requests',
      `/api/pairing/approvals/${id}/approve`,
      '/api/sessions',
    ],
  };
}

/** `location <name> {` blocks of an nginx example. */
function docLocations(text) {
  const nginx = /```nginx\n([\s\S]*?)```/.exec(text)?.[1] ?? '';
  const locations = [];
  for (const match of nginx.matchAll(/^ {2}location (.+) \{\n([\s\S]*?)^ {2}\}$/gm))
    locations.push({ name: match[1], body: match[2] });
  return { locations, http: nginx };
}

/** The same from the Nix module: each location with the shared directives it
 * interpolates, and its proxyPass written as the directive. */
function moduleLocations(text) {
  const shared = /pairingRouteConfig = ''\n([\s\S]*?)\n {2}'';/.exec(text)?.[1] ?? '';
  const unescape = (s) => s.replace(/\\(["\\])/g, '$1');
  const locations = text
    .split(/^ {8}(?=locations\.)/m)
    .slice(1)
    .map((part) => {
      const name = /^locations\."((?:\\.|[^"\\])*)"/.exec(part)?.[1] ?? '';
      const pass = /proxyPass = "?([^";]+)"?;/.exec(part)?.[1];
      const body = part.replaceAll('${pairingRouteConfig}', shared);
      return { name: unescape(name), body: `proxy_pass ${pass};\n${body}` };
    });
  return { locations, http: text };
}

/** Whether a location named `name` takes `path`, as nginx would (PCRE's `$`
 * also matches before a final newline; `\z` does not). */
function takes(name, path) {
  if (name.startsWith('= ')) return path === name.slice(2);
  if (name.startsWith('~ ')) {
    const pattern = name
      .slice(2)
      .replace(/^"|"$/g, '')
      .replace(/\$$/, '(?=\\n?$)')
      .replace(/\\z$/, '$');
    return new RegExp(pattern).test(path);
  }
  return path.startsWith(name);
}

/** The limits a source states: `{create: [rate, burst], claim: [...]}`. */
function nginxLimits({ locations, http }) {
  const limits = {};
  for (const { body } of locations) {
    const use = /limit_req zone=pirc_pairing_(create|claim) burst=(\d+) nodelay;/.exec(body);
    if (!use) continue;
    const zone = new RegExp(
      `limit_req_zone \\$binary_remote_addr zone=pirc_pairing_${use[1]}:\\w+ rate=([\\w/]+);`,
    ).exec(http);
    limits[use[1]] = [zone?.[1], Number(use[2]) + 1];
  }
  return limits;
}

/** What is wrong with a source's nginx rules; [] when nothing is. */
function reviewNginx(source, parse) {
  const paths = pairingPaths();
  const parsed = parse(source);
  const problems = [];
  const rules = parsed.locations.filter((l) => l.name.includes('/api/pairing'));
  const api = parsed.locations.find((l) => l.name === '/api/');
  if (rules.length !== 2 || !api) return [`${rules.length} pairing locations, /api/: ${!!api}`];
  for (const path of [paths.create, paths.claim]) {
    const taken = rules.filter((l) => takes(l.name, path)).length;
    if (taken !== 1) problems.push(`${path} is taken by ${taken} locations`);
  }
  for (const path of paths.refused)
    if (rules.some((l) => takes(l.name, path))) problems.push(`lets ${JSON.stringify(path)} in`);
  // The value `body` gives a header, as written.
  const header = (body, name) =>
    new RegExp(`proxy_set_header ${name.replace(/[${}.]/g, '\\$&')} ([^;]*);`, 'i').exec(body)?.[1];
  for (const { name, body } of rules) {
    const need = (ok, what) => ok || problems.push(`${name}: ${what}`);
    const methods = [...body.matchAll(/limit_except ([A-Z ]+?) ?\{\s*deny all;\s*\}/g)];
    need(methods.length === 1 && methods[0][1] === 'POST', 'not limited to POST');
    need(/auth_request off;/.test(body) && !/auth_request \//.test(body), 'forward auth');
    need(/client_max_body_size 4k;/.test(body), 'body limit');
    need(/limit_req zone=\S+ burst=\d+/.test(body), 'no rate limit');
    need(/limit_req_status 429;/.test(body), 'limited requests are not 429');
    const identity = header(body, '${cfg.identityHeader}') ?? header(body, 'x-pirc-user');
    need(identity === '""', 'the identity header is passed on');
    need(header(body, 'X-Pirc-Management') === '""', 'X-Pirc-Management is passed on');
    need(header(body, 'Cookie') === '""', 'Cookie is passed on');
    // Replaced with what the proxy sees, not appended to what was sent.
    need(
      header(body, 'X-Pirc-Client-Address') === '$remote_addr',
      "the client's address is not stated by the proxy",
    );
    need(/include [^;]*proxy-secret[^;]*;/.test(body), 'no proxy secret');
    need(header(body, 'Authorization') === undefined, 'Authorization is changed');
    for (const forwarded of ['Host', 'Origin', 'X-Forwarded-Proto', 'X-Forwarded-For'])
      need(
        header(body, forwarded) !== undefined &&
          header(body, forwarded) === header(api.body, forwarded),
        `${forwarded} is not as on /api/`,
      );
    // The Gateway gets the route that matched, not the path as written.
    const pass = /proxy_pass ([^;]+);/.exec(body)?.[1] ?? '';
    need(
      pass.endsWith('/api/pairing/requests') ||
        /rewrite \^ \/api\/pairing\/requests\/\$\w+\/claim\? break;/.test(body),
      'forwards the path as written',
    );
  }
  const limits = nginxLimits(parsed);
  if (!limits.create?.[0] || !limits.claim?.[0])
    problems.push('a rate limit has no zone per client address');
  return problems;
}

/** `name: { rule, priority, service, middlewares }` and the middlewares of the Traefik
 * example, read line by line (it is block YAML of one shape). */
function traefik(text) {
  const yaml = /```yaml\n(http:\n[\s\S]*?)```/.exec(text)?.[1] ?? '';
  const section = (name) => {
    const body = new RegExp(`^  ${name}:\\n((?: {4}.*\\n)+)`, 'm').exec(yaml)?.[1] ?? '';
    return Object.fromEntries(
      [...body.matchAll(/^ {4}([\w-]+):.*\n((?: {6}.*\n)+)/gm)].map((m) => [m[1], m[2]]),
    );
  };
  const routers = Object.entries(section('routers')).map(([name, body]) => ({
    name,
    rule: /rule: (.*)/.exec(body)?.[1] ?? '',
    priority: Number(/priority: (\d+)/.exec(body)?.[1]),
    service: /service: ([\w-]+)/.exec(body)?.[1],
    middlewares: (/middlewares: \[(.*)\]/.exec(body)?.[1] ?? '').split(', ').filter(Boolean),
  }));
  return { routers, middlewares: section('middlewares') };
}

function reviewTraefik(source) {
  const paths = pairingPaths();
  const { routers, middlewares } = traefik(source);
  const problems = [];
  const rules = routers.filter((r) => r.rule.includes('/api/pairing'));
  if (rules.length !== 2) return [`${rules.length} pairing routers`];
  const shapes = rules.map((r) =>
    /^Host\(`[^`]+`\) && Method\(`POST`\) && (Path|PathRegexp)\(`([^`]+)`\)$/.exec(r.rule),
  );
  if (shapes.some((shape) => !shape)) return ['a rule is not Host, Method POST and one whole path'];
  const takesPath = (shape, path) =>
    shape[1] === 'Path' ? path === shape[2] : new RegExp(shape[2]).test(path);
  for (const path of [paths.create, paths.claim]) {
    const taken = shapes.filter((shape) => takesPath(shape, path)).length;
    if (taken !== 1) problems.push(`${path} is taken by ${taken} routers`);
  }
  for (const path of paths.refused)
    if (shapes.some((shape) => takesPath(shape, path)))
      problems.push(`lets ${JSON.stringify(path)} in`);
  const others = routers.filter(
    (r) => !rules.includes(r) && r.rule.includes('PathPrefix(`/api/`)'),
  );
  // Forward auth replaces only the headers it is told to take from the answer,
  // so that is the Gateway's identity header, and every router to the Gateway
  // without forward auth removes it.
  const identity = /authResponseHeaders: \[([\w-]+)\]/.exec(middlewares.authelia ?? '')?.[1];
  if (!identity) return ['forward auth names no single identity header'];
  if (!source.includes(`\`PIRC_IDENTITY_HEADER=${identity.toLowerCase()}\``))
    problems.push(`the Gateway is not told that ${identity} is the identity header`);
  for (const { name, service, middlewares: used } of routers) {
    if (service !== 'pirc-gateway' || used.includes('authelia')) continue;
    if (!used.some((m) => middlewares[m]?.includes(`${identity}: ''`)))
      problems.push(`${name}: the identity header is passed on`);
  }
  for (const rule of rules) {
    const need = (ok, what) => ok || problems.push(`${rule.name}: ${what}`);
    const all = rule.middlewares.map((name) => middlewares[name] ?? '').join('');
    need(
      rule.middlewares.every((name) => name in middlewares),
      'an unknown middleware',
    );
    need(!/forwardAuth/.test(all), 'forward auth');
    need(
      others.every((other) => rule.priority > other.priority),
      'not above the other /api/ routers',
    );
    need(/X-Pirc-Management: ''/.test(all), 'X-Pirc-Management is passed on');
    need(/Cookie: ''/.test(all), 'Cookie is passed on');
    need(/X-Pirc-Proxy-Secret: '<secret>'/.test(all), 'no proxy secret');
    need(/maxRequestBodyBytes: 4096\b/.test(all), 'body limit');
    need(/rateLimit:/.test(all), 'no rate limit');
    // Traefik sets X-Real-Ip itself; a middleware must not set it.
    need(!/X-Real-Ip:/i.test(all), "the client's address is overwritten");
  }
  return problems;
}

/** The limits of the Traefik example, as `nginxLimits` states nginx's:
 * `[requests a second, burst]`. */
function traefikLimits(source) {
  const { middlewares } = traefik(source);
  return Object.fromEntries(
    [
      ['create', 'pirc-pair-request-limit'],
      ['claim', 'pirc-pair-claim-limit'],
    ].map(([route, name]) => {
      const m = /average: (\d+), period: (\d+)([sm]), burst: (\d+)/.exec(middlewares[name] ?? '');
      const seconds = m && Number(m[2]) * (m[3] === 'm' ? 60 : 1);
      return [route, m ? [Number(m[1]) / seconds, Number(m[4])] : undefined];
    }),
  );
}

function reviewPairingRules() {
  const module = files['nix/module.nix'];
  const doc = files['docs/deploy/reverse-proxy.md'];
  const quickstart = files['docs/deploy/quickstart-linux.md'];
  const compose = files['docs/deploy/docker.md'];
  const sources = [
    ['nix/module.nix', module, (text) => reviewNginx(text, moduleLocations)],
    ['docs nginx example', doc, (text) => reviewNginx(text, docLocations)],
    ['quickstart nginx example', quickstart, (text) => reviewNginx(text, docLocations)],
    ['docs Traefik example', doc, reviewTraefik],
    ['Compose nginx example', compose, (text) => reviewNginx(text, docLocations)],
    ['Compose Traefik example', compose, reviewTraefik],
  ];
  for (const [label, text, review] of sources) {
    const problems = review(text);
    results.check(
      `${label}: only the two pairing routes go without identity`,
      problems.length === 0,
      problems.join('; ') || 'POST, whole path, secret, no identity, limits',
    );
  }

  results.check(
    'nix/module.nix names the header it sets for the Gateway',
    /PIRC_CLIENT_ADDRESS_HEADER = "x-pirc-client-address";/.test(module),
    'PIRC_CLIENT_ADDRESS_HEADER = "x-pirc-client-address"',
  );
  results.check(
    'docs name the Gateway setting for the nginx and Traefik examples',
    doc.includes('`PIRC_CLIENT_ADDRESS_HEADER=x-pirc-client-address`') &&
      doc.includes('`PIRC_CLIENT_ADDRESS_HEADER=x-real-ip`'),
    'x-pirc-client-address, x-real-ip',
  );
  // A paired app sends its token and has no login: without this line forward
  // auth would turn it away after it paired.
  const deviceTokens = 'if ($http_authorization ~* "^bearer\\s+pirc_dev_") { return 200; }';
  results.check(
    'the nginx examples let a paired device past forward auth, and name the client address',
    doc.includes(deviceTokens) &&
      quickstart.includes(deviceTokens) &&
      compose.includes(deviceTokens) &&
      quickstart.includes('`PIRC_CLIENT_ADDRESS_HEADER=x-pirc-client-address`'),
    'device token line in all three, PIRC_CLIENT_ADDRESS_HEADER in the quickstart',
  );

  const stated = {
    module: nginxLimits(moduleLocations(module)),
    nginx: nginxLimits(docLocations(doc)),
    quickstart: nginxLimits(docLocations(quickstart)),
    composeNginx: nginxLimits(docLocations(compose)),
  };
  results.check(
    'all nginx sources state the same rate limits',
    new Set(Object.values(stated).map((limits) => JSON.stringify([limits.create, limits.claim])))
      .size === 1,
    JSON.stringify(stated.module),
  );
  // Traefik gives an idle address its whole burst back, so its rate for new
  // requests is lower: a burst has to last for five minutes.
  const wanted = { create: [1 / 300, 6], claim: [10, 21] };
  results.check(
    'both Traefik examples state its rate limits, with the bursts of nginx',
    [traefikLimits(doc), traefikLimits(compose)].every(
      (limits) => JSON.stringify(limits) === JSON.stringify(wanted),
    ) &&
      stated.module.create?.[1] === wanted.create[1] &&
      stated.module.claim?.[1] === wanted.claim[1],
    '6 new requests, then 1 in 5 minutes; 21 claims, then 10 a second',
  );

  // Negative cases: the review must catch each of these planted faults.
  const nginxFaults = [
    ['GET allowed', /limit_except POST/, 'limit_except GET POST'],
    ['prefix match', /= \/api\/pairing\/requests/, '/api/pairing/requests'],
    ['regex without an end', /claim\\+z/, 'claim'],
    ['$ for the end', /claim\\+z/, 'claim$'],
    ['any id', /\[A-Za-z0-9_-\]\{32\}/, '[^/]+'],
    // The first one after a rate limit: /api/ has an include of its own.
    ['missing secret', /(limit_req_status 429;[\s\S]*?)include [^\n]*proxy-secret[^\n;]*;/, '$1'],
    ['identity passed through', /proxy_set_header (x-pirc-user|\$\{cfg\.identityHeader\}) "";/, ''],
    // The directive on a line of its own, not the one the docs quote in a table.
    ['address passed through', /^ +proxy_set_header X-Pirc-Client-Address \$remote_addr;/m, ''],
    [
      'address appended to',
      /^( +proxy_set_header X-Pirc-Client-Address )\$remote_addr;/m,
      '$1$$proxy_add_x_forwarded_for;',
    ],
    ['the path as written', /(proxy_?[Pp]ass[^\n;]*?)\/api\/pairing\/requests/, '$1'],
  ];
  const traefikFaults = [
    ['GET allowed', / && Method\(`POST`\)/, ''],
    ['prefix match', /Path\(`\/api\/pairing\/requests`\)/, 'PathPrefix(`/api/pairing/requests`)'],
    ['regex without an end', /claim\$`/, 'claim`'],
    ['missing secret', /pirc-pair-headers, pirc-proxy-secret/, 'pirc-pair-headers'],
    ['identity passed through', /(pirc-pair-headers:[\s\S]*?)Remote-User: ''\n/, '$1\n'],
    [
      'identity passed through for devices',
      /(pirc-strip-identity:\n[\s\S]*?)Remote-User: ''/,
      "$1X-Pirc-User: ''",
    ],
    [
      'another identity header',
      /authResponseHeaders: \[Remote-User\]/,
      'authResponseHeaders: [X-User]',
    ],
    ['forward auth', /\[pirc-pair-claim-limit, /, '[authelia, pirc-pair-claim-limit, '],
    [
      'address overwritten',
      /(pirc-pair-headers:[\s\S]*?)(Remote-User: '')/,
      "$1X-Real-Ip: ''\n          $2",
    ],
  ];
  for (const [label, text, review] of sources) {
    const faults = label.includes('Traefik') ? traefikFaults : nginxFaults;
    const missed = faults
      .filter(([, find, replacement]) => {
        const faulty = text.replace(find, replacement);
        return faulty === text || review(faulty).length === 0;
      })
      .map(([name]) => name);
    results.check(
      `${label}: the review fails on each planted fault`,
      missed.length === 0,
      missed.length ? `not caught: ${missed.join(', ')}` : faults.map(([name]) => name).join(', '),
    );
  }
}

// ---------------------------------------------------------------------------
// The Compose install's Web image

/** The directives of a block of nginx configuration, comments left out. */
function directives(block) {
  return block
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith('#'));
}

/** The module's locations that serve the static app, with the shared header
 * blocks written out. Forward auth is left out: your proxy does it. */
function moduleStatic(text) {
  const shared = (name) =>
    new RegExp(`\\n {2}${name} = ''\\n([\\s\\S]*?)\\n {2}'';`).exec(text)?.[1] ?? `missing ${name}`;
  const unescape = (name) => name.replace(/\\(["\\])/g, '$1');
  return text
    .split(/^ {8}(?=locations\.)/m)
    .slice(1)
    .map((part) => {
      const name = unescape(/^locations\."((?:\\.|[^"\\])*)"/.exec(part)?.[1] ?? '');
      const config = /extraConfig = ''\n([\s\S]*?)'';/.exec(part)?.[1] ?? '';
      const tryFiles = /tryFiles = "([^"]*)";/.exec(part)?.[1];
      const body = directives(config)
        .flatMap((line) => {
          const block = /^\$\{(staticHeaders|sandboxHeaders|staticCaching)\}$/.exec(line)?.[1];
          return block ? directives(shared(block)) : [line];
        })
        .filter((line) => !line.startsWith('auth_request'));
      if (tryFiles) body.push(`try_files ${tryFiles};`);
      return { name, body };
    })
    .filter(({ body }) => body.some((line) => /^(add_header|etag|if_modified_since)\b/.test(line)));
}

/** What differs between the image's nginx and the module's static locations. */
function reviewImageNginx(config) {
  const problems = [];
  const expected = moduleStatic(files['nix/module.nix']);
  if (expected.length !== 3) return [`${expected.length} static locations in nix/module.nix`];
  const found = [...config.matchAll(/^ {4}location (.+) \{\n([\s\S]*?)^ {4}\}$/gm)].map((m) => ({
    name: m[1],
    body: directives(m[2]),
  }));
  const names = (locations) => locations.map((location) => location.name).sort();
  if (JSON.stringify(names(found)) !== JSON.stringify(names(expected)))
    return [`locations ${JSON.stringify(names(found))}, not ${JSON.stringify(names(expected))}`];
  for (const { name, body } of expected) {
    const own = found.find((location) => location.name === name).body;
    const missing = body.filter((line) => !own.includes(line));
    const extra = own.filter((line) => !body.includes(line));
    if (missing.length || extra.length || own.length !== body.length)
      problems.push(`${name}: missing ${JSON.stringify(missing)}, extra ${JSON.stringify(extra)}`);
  }
  // Outside the locations: nothing that changes a response's headers or
  // passes a request on.
  const all = directives(config);
  const headers = (lines) =>
    lines.filter((line) => /^(add_header|etag|if_modified_since|expires)\b/.test(line)).length;
  if (headers(all) !== found.reduce((count, location) => count + headers(location.body), 0))
    problems.push('headers or caching are set outside the locations');
  if (all.filter((line) => /^location\b/.test(line)).length !== found.length)
    problems.push('a location this review does not read');
  const passes = all.filter((line) => /^([a-z_]*_pass|rewrite|return|if|upstream)\b/.test(line));
  if (passes.length) problems.push(`passes requests on: ${passes.join(' ')}`);
  return problems;
}

function reviewWebImage() {
  const config = read('deploy/docker/web.nginx.conf');
  const problems = reviewImageNginx(config);
  results.check(
    'the web image answers as the static locations of nix/module.nix do',
    problems.length === 0,
    problems.join('; ') || 'same locations, headers, caching and fallback; nothing passed on',
  );
  const faults = [
    ['a header dropped', /^ +add_header X-Frame-Options "DENY" always;\n/m, ''],
    ['a weaker header', /frame-ancestors 'none'/, "frame-ancestors 'self'"],
    ['the frame page connects', /^ +add_header Connection-Allowlist [^\n]*\n/m, ''],
    ['validators', /^ +etag off;\n/m, ''],
    ['files cached', /"no-cache"/, '"max-age=60"'],
    ['no fallback', /^ +try_files [^\n]*\n/m, ''],
    ['a file left out', /\|sw\\\.js/, ''],
    ['a header for every location', /^( +listen 8080;\n)/m, '$1    add_header X-Test "1";\n'],
    [
      'the API passed on',
      /^( +location \/ \{)/m,
      '    location /api/ {\n      proxy_pass http://gateway:8787;\n    }\n$1',
    ],
  ];
  const missed = faults
    .filter(([, find, replacement]) => {
      const faulty = config.replace(find, replacement);
      return faulty === config || reviewImageNginx(faulty).length === 0;
    })
    .map(([name]) => name);
  results.check(
    'web image: the review fails on each planted fault',
    missed.length === 0,
    missed.length ? `not caught: ${missed.join(', ')}` : faults.map(([name]) => name).join(', '),
  );
}

// ---------------------------------------------------------------------------
// The headers of the static app in the examples

/** `name: value`, sorted, of the headers each example sends with the static
 * app and with sandbox.html. `value` is as written, without quotes. */
function exampleHeaders(kind, text) {
  const list = (lines) => lines.map(([name, value]) => `${name}: ${value}`).sort();
  if (kind === 'nginx')
    return docLocations(text)
      .locations.filter(({ body }) => /^\s*add_header /m.test(body))
      .map(({ name, body }) => ({
        name,
        frame: name === '= /sandbox.html',
        headers: list(
          [...body.matchAll(/^\s*add_header (\S+) "([^"]*)" always;/gm)].map((m) => m.slice(1)),
        ),
      }));
  const block =
    kind === 'traefik'
      ? (name) =>
          new RegExp(`^    ${name}:.*\\n.*\\n\\s*customResponseHeaders:\\n((?: {10}.*\\n)+)`, 'm')
      : (name) => new RegExp(`^  header @${name} \\{\\n([\\s\\S]*?)\\n  \\}`, 'm');
  const line = kind === 'traefik' ? /^ +([\w-]+): (.*)$/gm : /^ +([\w-]+) (.*)$/gm;
  const names =
    kind === 'traefik' ? ['pirc-security-headers', 'pirc-frame-headers'] : ['app', 'frame'];
  return names.map((name, index) => ({
    name,
    frame: index === 1,
    headers: list(
      [...(block(name).exec(text)?.[1] ?? '').matchAll(line)].map(([, header, value]) => [
        header,
        value.replace(/^(["'])(.*)\1$/, '$2'),
      ]),
    ),
  }));
}

/** What an example sends that differs from nix/module.nix. */
function reviewExampleHeaders(kind, text) {
  const module = files['nix/module.nix'];
  const shared = (name) => {
    const block = new RegExp(`\\n  ${name} = ''\\n([\\s\\S]*?)\\n  '';`).exec(module)?.[1] ?? '';
    return [...block.matchAll(/add_header (\S+) "([^"]*)" always;/g)].map(
      (m) => `${m[1]}: ${m[2]}`,
    );
  };
  const expected = (frame) =>
    [...shared(frame ? 'sandboxHeaders' : 'staticHeaders'), ...shared('staticCaching')].sort();
  const found = exampleHeaders(kind, text);
  const problems = found
    .filter(({ frame, headers }) => JSON.stringify(headers) !== JSON.stringify(expected(frame)))
    .map(({ name, headers }) => `${name} sends ${JSON.stringify(headers)}`);
  if (!found.some((one) => one.frame) || !found.some((one) => !one.frame))
    problems.push('the static app and sandbox.html do not both have headers');
  return problems;
}

function reviewStaticHeaders() {
  const examples = [
    ['docs nginx example', 'nginx', files['docs/deploy/reverse-proxy.md']],
    ['quickstart nginx example', 'nginx', files['docs/deploy/quickstart-linux.md']],
    ['docs Traefik example', 'traefik', files['docs/deploy/reverse-proxy.md']],
    ['docs Caddy example', 'caddy', files['docs/deploy/reverse-proxy.md']],
  ];
  for (const [label, kind, text] of examples) {
    const problems = reviewExampleHeaders(kind, text);
    results.check(
      `${label}: the headers of the static app and sandbox.html are those of nix/module.nix`,
      problems.length === 0,
      problems.join('; ') || 'the same names and values',
    );
    // Planted in the example's own block: a header gone, and a weaker one.
    const from = text.indexOf(
      { nginx: '```nginx', traefik: '```yaml\nhttp:', caddy: '```caddyfile' }[kind],
    );
    const missed = [
      ['a header dropped', /^.*Connection-Allowlist.*\n/m, ''],
      ['a weaker header', /frame-ancestors 'none'/, "frame-ancestors 'self'"],
    ]
      .filter(([, find, replacement]) => {
        const block = text.slice(from);
        const faulty = text.slice(0, from) + block.replace(find, replacement);
        return faulty === text || reviewExampleHeaders(kind, faulty).length === 0;
      })
      .map(([name]) => name);
    results.check(
      `${label}: the header review fails on each planted fault`,
      missed.length === 0,
      missed.length ? `not caught: ${missed.join(', ')}` : 'a header dropped, a weaker header',
    );
  }
}

// ---------------------------------------------------------------------------

/** The Compose examples send the API and the node link to the port
 * compose.yaml publishes for the Gateway, and the rest to that of `web`, which
 * sends the headers itself. */
function reviewComposeExamples() {
  const compose = read('deploy/docker/compose.yaml');
  const published = (to) =>
    new RegExp(`- 127\\.0\\.0\\.1:(\\d+):${to}\\b`).exec(compose)?.[1] ?? `no port for ${to}`;
  const [gateway, web] = [published(8787), published(8080)].map(
    (port) => `http://127.0.0.1:${port}`,
  );
  const doc = files['docs/deploy/docker.md'];
  const problems = [];
  // What setup.sh fills in is the example of the guide, so every check of that
  // one holds for it too.
  if (read('deploy/docker/pirc.nginx.conf.example') !== docLocations(doc).http)
    problems.push('deploy/docker/pirc.nginx.conf.example is not the nginx example of docker.md');
  for (const { name, body } of docLocations(doc).locations) {
    if (name === '= /_pirc_auth') continue;
    const pass = /proxy_pass (http:\/\/[^/;]+)/.exec(body)?.[1];
    const want = name === '/' ? web : gateway;
    if (pass !== want) problems.push(`nginx ${name} goes to ${pass}, not ${want}`);
    if (name === '/' && (!/auth_request \/_pirc_auth;/.test(body) || /add_header/.test(body)))
      problems.push('nginx / lacks forward auth or adds headers');
  }
  const { routers } = traefik(doc);
  for (const { name, middlewares } of routers.filter((r) => r.name === 'pirc-web'))
    if (middlewares.join() !== 'authelia') problems.push(`Traefik ${name}: ${middlewares}`);
  for (const [service, url] of [
    ['pirc-gateway', gateway],
    ['pirc-web', web],
  ])
    if (!doc.includes(`    ${service}:\n      loadBalancer:\n        servers: [{ url: '${url}' }]`))
      problems.push(`Traefik ${service} is not ${url}`);
  results.check(
    'the Compose examples send each path to the port compose.yaml publishes',
    problems.length === 0 && routers.some((r) => r.name === 'pirc-web'),
    problems.join('; ') || `API and nodes to ${gateway}, the rest to ${web}`,
  );
}
