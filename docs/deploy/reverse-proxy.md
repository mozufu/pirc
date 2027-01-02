# Reverse proxy and forward auth

The gateway has no login of its own. It trusts an identity header **only** from the peer addresses in `PIRC_TRUSTED_PROXIES`, so the proxy is part of the security boundary. This page lists what the proxy must do and gives nginx and Traefik examples. The [NixOS module](nixos.md) generates the nginx part.

## Routes

| Path                                             | Forward auth | Identity header                | Notes                                                                                    |
| ------------------------------------------------ | ------------ | ------------------------------ | ---------------------------------------------------------------------------------------- |
| `/` (static web bundle)                          | yes          | not needed                     | Serve the Flutter Web build ([Web bundle](#web-bundle)) with a fallback to `index.html`. |
| `/sandbox.html`                                  | yes          | not needed                     | One file of the bundle, with [headers of its own](#the-frame-for-agent-html).            |
| `/api/…`, browser requests                       | yes          | **set** from the auth response | HTTP and WebSocket (`/api/events`, terminal and browser streams). Long-lived upgrades.   |
| `/api/…` with `Authorization: Bearer pirc_dev_…` | **no**       | **stripped**                   | Phone device tokens; the gateway validates them itself.                                  |
| `POST /api/pairing/requests`                     | **no**       | **stripped**                   | An app with no token asks to pair ([Pairing routes](#pairing-routes)).                   |
| `POST /api/pairing/requests/<id>/claim`          | **no**       | **stripped**                   | The app reads that request and claims its token. No other method or path.                |
| `/node/connect`                                  | **no**       | **stripped**                   | WebSocket from nodes, authenticated by `PIRC_NODE_TOKEN`. Only needed for remote nodes.  |

Rules that hold for every route:

- Always overwrite the identity header. A client-supplied `x-pirc-user` must never reach the gateway; on the device-token and node routes it must be removed. The gateway refuses a request carrying both a device token and an identity header (fail-closed), but that only protects you if the header is absent when it should be.
- Add `x-pirc-proxy-secret: <secret>` (the gateway's `PIRC_PROXY_SECRET`) to every `/api/` request, browser, device-token and pairing alike (see [below](#proxy-shared-secret)).
- Pass `Host` and `Origin` through unchanged; the gateway compares them exactly against `PIRC_ALLOWED_HOSTS` and `PIRC_ALLOWED_ORIGINS`.
- Pass the client's `X-Pirc-Request` and `X-Pirc-Client` headers through unchanged, and never add them: the gateway refuses a state-changing request without `X-Pirc-Request`, which an HTML form cannot send, so a proxy that adds it would let a hostile page's form through.
- Allow request bodies of at least 12 MiB on `/api/` (`client_max_body_size 12m;` in nginx, whose default is 1 MiB): uploads go up to `PIRC_UPLOAD_MAX_BYTES`, at most 11 MiB, plus the multipart framing. Larger files go in pieces of 1 MiB.
- Do not buffer downloads, or the proxy keeps a file of up to 1 GiB on its own disk: nginx follows the `X-Accel-Buffering: no` the gateway sends with them. Pass `Range`, `If-Range`, `ETag` and `Content-Range` through, so that a broken download goes on.
- When a sign-in has expired, answer `/api/` requests with `401`, never with a redirect to a login page: the Web app's uploads and API calls cannot use one. Page loads may redirect. The nginx examples (here, in `deploy/docker/` and in the NixOS module) pass the `401` of `auth_request` on, so do not add an `error_page` redirect for it to `/api/`. With Traefik the client gets Authelia's own answer, which is `401` for a request that is not a page navigation; check another forward-auth service with [the first check](#verifying).
- Use TLS end to end from the client to the proxy. The proxy → gateway hop is plain HTTP on loopback or a private interface.
- Do not expose the gateway or the proxy on the public Internet (no Tailscale Funnel). Forward auth is a second factor for a private network, not an Internet-facing login.
- Static serving: send `Cache-Control: no-cache` (store, but revalidate) with every file. The Flutter Web build has no content-hashed file names (`main.dart.js`, `flutter_bootstrap.js`, `canvaskit/` and `assets/` keep their names from build to build), so nothing may be cached for long, and a stale entry file would pair a new page with old code. See [Web bundle](#web-bundle).
- Send the [security response headers](#security-response-headers) with the static app, and `sandbox.html` with [its own](#the-frame-for-agent-html).

## Web bundle

The gateway does not serve the Web client; a static web server behind the proxy does. The Web client is the Flutter Web build of `apps/app`. It is the only Web client this Gateway accepts: the old Svelte client (deleted from the repository on 2026-12-10) sent no `X-Pirc-Client` header, so the Gateway answers a leftover copy's API calls `426 client_upgrade_required` ([Client version](../development/gateway-and-node.md#client-version)).

Where the bundle is:

- **Release archives**: `share/pirc/web` in `pirc-v<version>-darwin-arm64.tar.gz`, `pirc-v<version>-linux-x86_64.tar.gz` and `pirc-v<version>-linux-arm64.tar.gz` (the same files in each), and `web/` in `pirc-web-v<version>.tar.gz`.
- **Nix**: the gateway package's `share/pirc/web`, which the [NixOS module](nixos.md)'s virtual host serves.
- **Docker Compose**: in the `pirc-web` image, which the `web` service serves with these headers ([Docker Compose](docker.md#reverse-proxy) has the proxy examples for it).
- **From source**: `apps/app/tool/build_web.sh` (needs the Flutter SDK the repository pins, and Python 3) writes `apps/app/build/web`. It runs `flutter build web --release --no-web-resources-cdn --pwa-strategy=none` and checks that the fallback fonts are mirrored.

Serve that directory at `/` with a fallback to `index.html` (the app routes in the browser). What the bundle contains and what it loads:

- **Self-hosted engine and fonts.** CanvasKit is in `canvaskit/`, not loaded from `gstatic.com`. Text uses Roboto; the Noto fonts for Chinese (Noto Sans TC), emoji, symbols and math are in `fonts/`, together with the minimal Noto Sans and Noto Sans HK/SC/KR slices CanvasKit requests for the drawer mark and Settings labels (the engine's fallback fonts, mirrored; their license is `fonts/LICENSE.txt`). The page loads nothing from another host. Other scripts, such as Arabic or Devanagari, and the rest of the Japanese, Korean and CJK variants of Han characters draw as empty boxes: they are not mirrored, to avoid a third-party request.
- **No inline scripts.** The Flutter loader's configuration is the external `flutter_bootstrap.js`. The page's [content security policy](#security-response-headers) is the old client's plus `'wasm-unsafe-eval'` for CanvasKit.
- **A small service worker, for the app shell only.** `sw.js` (at the root, so its scope is the whole app) keeps this build's static files (the page, the bootstrap, the engine, the app, its assets) in a cache named after the build, so the app opens with no network or a bad one and then paints from what it saved itself. It never sees `/api/`, `/node/`, the forward-auth endpoint, a WebSocket, a pairing or a sign-in: only a `GET` of this origin for a file of the build, or a page navigation, goes through it, and a navigation goes to the network first (3 seconds), so the proxy can still send a signed-out user to its login page; a redirect or an error page is never stored. Flutter's own generated worker stays disabled. The same worker shows Web Push notifications and opens what one is about when it is clicked; a browser subscribes in **Settings → Notifications**, and the Gateway then has to reach that browser's push service ([Web Push](gateway.md#web-push)). Serve `sw.js` with `Cache-Control: no-cache` like the other entry files (the Nix module does), and do not put it behind a rule that rewrites it. The worker file differs for every build (it carries the build id), so a browser finds the new build on its next start or when the user presses **Reload**. A new build never takes over by itself: it waits until the pages of the old one are closed, or until **Reload** (on the update banner, About and the "too old" page) has downloaded it, told it to take over and reloaded the page. When you replace the files of a running deployment, publish `sw.js` last, after every file it lists, and serve those files unchanged: the worker checks each one's hash and type, and keeps the build it has when one is not its own. While the new page is out before its worker, a browser with the old worker goes on showing the old build's page. A browser that visited the old client may still hold its service worker; the new one replaces it, and clearing site data for the host removes it.
- **No content-hashed files**, so nothing may be cached without revalidation (see [Routes](#routes)). When the server cannot tell builds apart by modification time, as with files in the Nix store (every file there has the same fixed time), send every file of the bundle without `ETag` and `If-Modified-Since` handling (nginx: `etag off; if_modified_since off;`): the validators nginx derives from the time and the size would otherwise let a new build of the same size answer `304` and the browser keep the old bytes, for `main.dart.js` and the assets as much as for the entry files. The release archives do not need this: every file in them carries the time of the release's commit, so two releases differ in their validators when extracted with the times kept (the default of `tar`).
- **Size.** The bundle is about 56 MB, 37 MB of it `canvaskit/` (CanvasKit builds for several browsers and modes; a browser fetches one). A first load in Chrome transfers about 20 MB uncompressed: `main.dart.js` 10 MB, CanvasKit 5.8 MB, and 4 MB of icon and math fonts. Enable compression for `.js`, `.wasm`, `.json` and font files (the app and CanvasKit shrink to about a third), and serve `.wasm` as `application/wasm` (nginx and Caddy do by default).

## Device tokens

A phone or a Mac pairs through a signed-in browser ([pairing v2](../development/gateway-and-node.md#pairing-v2), [Pairing routes](#pairing-routes)) and then sends `Authorization: Bearer pirc_dev_…`. The first native launch shows a short welcome and then the pairing screen. The Web app shows the Gateway address as a QR code under **Settings → Devices → Pair a phone**. On a phone with a camera, **Scan QR code** is the primary action and **Enter the address manually** opens the fields; on a Mac or a build without a scanner, the fields are shown directly. The app asks the Gateway, opens the browser to approve, and takes the 6-digit code the browser shows. The app shows **Paired and connected** only after the token is saved and the connection is online.

Before pairing, make sure the phone can reach the Gateway host on your private network over TLS, and that the proxy routes device-token requests as below. **Help** on the pairing screen opens the public repository docs ([Device tokens](#device-tokens), [Troubleshooting](troubleshooting.md), [Linux quick start](quickstart-linux.md)); when no browser can open, it shows the address to copy instead. Never put a device token or a pairing code into a help request.

For these requests the proxy must:

1. skip forward auth (otherwise the phone gets the login page),
2. strip the identity header,
3. still route to the same gateway, which checks the token's hash, the trusted peer and `Host`.

Ordinary device tokens cannot reach `/api/devices*`, `/api/providers*`, `/api/provider-auth/*` or `/api/assistant/node/release`; everything else acts as the paired user. A paired App can request temporary management access through `/api/native-management/requests`. A same-owner browser must explicitly approve the displayed capabilities through normal forward auth. The device then redeems a verifier once and sends `X-Pirc-Management` beside its ordinary paired bearer on the approved management routes for up to 15 minutes. Preserve that header on device requests; it never replaces bearer authentication or the stripped identity policy. The confirmation URL `/?nativeManagement=<request-id>` must use the normal static bundle/SPA fallback and browser forward auth. Update both Gateway and web bundle to enable this flow.

Pairing expiry is `PIRC_DEVICE_TOKEN_IDLE_DAYS` / `PIRC_DEVICE_TOKEN_MAX_DAYS` on the gateway. Revoking or expiring the primary device token also prevents use of any temporary management grant. See [native management authorization](../architecture/native-management.md) for cancellation, restart and offline behavior.

## Pairing routes

An app that has no token yet has no login session either, so it cannot pass forward auth. [Pairing v2](../development/gateway-and-node.md#pairing-v2) needs exactly two routes without it:

- `POST /api/pairing/requests`
- `POST /api/pairing/requests/<id>/claim`, where `<id>` is 32 characters of `A-Z`, `a-z`, `0-9`, `-` and `_`

Anyone who can reach the proxy can then ask to pair. A token is handed out only after a signed-in browser approves the request and the 6-digit code that browser shows is typed into the app that asked. The routes that show, approve and deny a request (`/api/pairing/approvals/…`) stay behind forward auth like every other route.

For these two the proxy must:

- match the method and the whole path, nothing shorter or longer, and forward the route it matched rather than the path as the client wrote it where the two can differ (nginx matches a decoded, normalised path);
- leave out forward auth, with its redirect and its cookies;
- remove the identity header, `X-Pirc-Management` and `Cookie`, add the proxy secret, and pass `Host`, `Origin`, the client address and the scheme as on `/api/`;
- state the client's address in a header of its own, replacing whatever the client sent in it ([Client address](#client-address));
- pass `Authorization` on, so that the Gateway refuses a request that carries a bearer token (`401 bearer_not_allowed`);
- refuse a body over 4 KiB, the Gateway's own limit;
- limit the rate per client address.

The limits of the examples below, which the [NixOS module](nixos.md) uses too:

| Route                                   | Rate per client address | At once |
| --------------------------------------- | ----------------------- | ------- |
| `POST /api/pairing/requests`            | 1 a minute              | 6       |
| `POST /api/pairing/requests/<id>/claim` | 10 a second             | 21      |

- An app reads its request every 2 seconds until a browser has approved it, then sends the code; the fifth wrong code ends the request. 10 a second is 20 apps pairing from one address, as many requests as the Gateway keeps open.
- New requests are rare. A request lives 10 minutes and the Gateway keeps 20 open, at most 8 of them from one address it is told ([Client address](#client-address)).
- A limited request is answered `429` by the proxy. An app that is asking then says that too many pairing requests are open and to try again in a few minutes; an app that is waiting for its approval asks again 2 seconds later.
- The limit counts the address the proxy sees. Behind another proxy (a load balancer, a tunnel, `tailscale serve`) every client has that one address and shares its budget: tell the proxy which header holds the real one (nginx: `set_real_ip_from <that proxy>;` and `real_ip_header X-Forwarded-For;`; Traefik: `sourceCriterion.ipStrategy.depth` on the rate limits).
- Access logs record the path, which holds the request's id (it claims nothing alone). The verifier, the code and the token travel in bodies, which the examples do not log.

### Client address

The Gateway shares the open requests fairly between the addresses they come from, and the approval page shows the address a request came from. It learns the address from the proxy:

- the proxy sets one header to the address it sees, on the two pairing routes, and replaces whatever the client sent in that header. A list the proxy appends to, such as `X-Forwarded-For`, is not such a header;
- `PIRC_CLIENT_ADDRESS_HEADER` on the Gateway names that header. The Gateway reads it only from a peer in `PIRC_TRUSTED_PROXIES`, with the proxy secret when one is set, and takes it only when it is there once with one IP address. Anything else counts as unknown.

| Proxy        | What the proxy does                                                              | Gateway setting                                    |
| ------------ | -------------------------------------------------------------------------------- | -------------------------------------------------- |
| NixOS module | The pairing locations set `X-Pirc-Client-Address`                                | Set by the module                                  |
| nginx        | `proxy_set_header X-Pirc-Client-Address $remote_addr;` in both pairing locations | `PIRC_CLIENT_ADDRESS_HEADER=x-pirc-client-address` |
| Traefik      | Sets `X-Real-Ip` itself and drops the client's                                   | `PIRC_CLIENT_ADDRESS_HEADER=x-real-ip`             |

Set this up with any proxy configuration other than the ones in the table. Without it the Gateway cannot tell one source from another, so all pairing requests share the same 20 places, and a new one may have to wait up to ten minutes for a place. `PIRC_CLIENT_ADDRESS_HEADER` is the setting.

**With an existing proxy configuration**, add the nginx line (or nothing, for Traefik) and then the Gateway setting, in that order: name a header only once the proxy replaces it, because the Gateway believes what it says. If you add neither, pairing works as before: every request is of unknown source, the only limit is the 20 open requests, and the approval page says that the address is unknown.

Behind another proxy, the address the pairing proxy sees is that other one's, so set it up to use the real one as for the rate limits above (nginx: `set_real_ip_from` and `real_ip_header`). Traefik keeps the `X-Real-Ip` of a peer in `forwardedHeaders.trustedIPs`; that peer must then replace the client's itself. Otherwise everyone shares one address and its 8 open requests.

How the places are shared:

- one source, an IPv4 address or an IPv6 /64, has at most 8 open requests;
- when all 20 places are taken, a new request takes the place of the oldest waiting request of the source that holds most, if its own source holds none or at least two fewer. An approved request, and one that a signed-in browser has opened, keep their places. The app whose request lost its place says so and can ask again;
- requests of unknown source have no limit of their own, take nobody's place and give way to those of a known source.

**To keep them closed**, leave the two rules out (NixOS: `services.pirc.nginx.exposePairingRoutes = false;`). The requests then go through forward auth like the rest of `/api/`, an app with no login cannot pair with a browser, and pairing with a link or QR code is unaffected.

## nginx (Authelia `auth_request`)

The NixOS module generates the equivalent of this; adapt paths and the auth endpoint.

```nginx
# In http {}: the rate limits of the two pairing routes, per client address.
limit_req_zone $binary_remote_addr zone=pirc_pairing_create:1m rate=1r/m;
limit_req_zone $binary_remote_addr zone=pirc_pairing_claim:1m rate=10r/s;

server {
  listen 443 ssl http2;
  server_name pirc.example.ts.net;
  # ssl_certificate …; ssl_certificate_key …;

  root /srv/pirc/web;

  location = /_pirc_auth {
    internal;
    # Device tokens: no identity, the gateway checks the token.
    if ($http_authorization ~* "^bearer\s+pirc_dev_") { return 200; }
    proxy_pass http://127.0.0.1:9091/api/authz/auth-request;
    proxy_pass_request_body off;
    proxy_set_header Content-Length "";
    proxy_set_header X-Original-URL $scheme://$http_host$request_uri;
    proxy_set_header X-Original-Method $request_method;
    proxy_set_header Host $http_host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
  }

  location /api/ {
    auth_request /_pirc_auth;
    auth_request_set $pirc_user $upstream_http_remote_user;   # Authelia's Remote-User
    proxy_pass http://127.0.0.1:8787;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header x-pirc-user $pirc_user;                  # empty for device tokens
    include /etc/nginx/pirc-proxy-secret.conf;                # see "Proxy shared secret"
    proxy_set_header Host $http_host;
    proxy_set_header Origin $http_origin;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_read_timeout 1h;
    client_max_body_size 12m;   # uploads: PIRC_UPLOAD_MAX_BYTES is at most 11 MiB
  }

  # Pairing: an app with no token ("Pairing routes"). nginx matches the decoded,
  # normalised path, so both locations forward the route they matched and not
  # the path as written. \z, not $, which also matches before a final newline.
  # Keep the second above any regex location of yours that matches /api/.
  location = /api/pairing/requests {
    limit_except POST { deny all; }
    limit_req zone=pirc_pairing_create burst=5 nodelay;
    limit_req_status 429;
    auth_request off;
    client_max_body_size 4k;
    proxy_pass http://127.0.0.1:8787/api/pairing/requests;
    proxy_set_header x-pirc-user "";
    proxy_set_header X-Pirc-Management "";
    proxy_set_header Cookie "";
    proxy_set_header X-Pirc-Client-Address $remote_addr;      # PIRC_CLIENT_ADDRESS_HEADER
    include /etc/nginx/pirc-proxy-secret.conf;
    proxy_set_header Host $http_host;
    proxy_set_header Origin $http_origin;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  }

  location ~ "^/api/pairing/requests/(?<pairing_id>[A-Za-z0-9_-]{32})/claim\z" {
    limit_except POST { deny all; }
    limit_req zone=pirc_pairing_claim burst=20 nodelay;
    limit_req_status 429;
    auth_request off;
    client_max_body_size 4k;
    rewrite ^ /api/pairing/requests/$pairing_id/claim? break;
    proxy_pass http://127.0.0.1:8787;
    proxy_set_header x-pirc-user "";
    proxy_set_header X-Pirc-Management "";
    proxy_set_header Cookie "";
    proxy_set_header X-Pirc-Client-Address $remote_addr;      # PIRC_CLIENT_ADDRESS_HEADER
    include /etc/nginx/pirc-proxy-secret.conf;
    proxy_set_header Host $http_host;
    proxy_set_header Origin $http_origin;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  }

  # Remote nodes only.
  location = /node/connect {
    proxy_pass http://127.0.0.1:8787;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header x-pirc-user "";
    proxy_set_header X-Pirc-Proxy-Secret "";
    proxy_read_timeout 1h;
  }

  # The Flutter Web build has no hashed file names: revalidate everything. Both
  # locations also go without validators, which matters when a file's
  # modification time never changes (the Nix store); drop the `etag` and
  # `if_modified_since` lines of both if yours does (a release archive extracted
  # with `tar` keeps its commit time, which differs between releases).
  location ~ ^/(?:index\.html|flutter_bootstrap\.js|flutter\.js|version\.json|manifest\.json|sw\.js)$ {
    auth_request /_pirc_auth;
    add_header Content-Security-Policy "frame-ancestors 'none'" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "DENY" always;
    add_header Cache-Control "no-cache" always;
    etag off;
    if_modified_since off;
  }

  # The sandboxed page for HTML an agent wrote ("The frame for agent HTML"):
  # the one file with these headers, and without the fallback to index.html.
  location = /sandbox.html {
    auth_request /_pirc_auth;
    add_header Content-Security-Policy "sandbox allow-scripts; frame-ancestors 'self'" always;
    add_header Connection-Allowlist "()" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Cache-Control "no-cache" always;
    etag off;
    if_modified_since off;
  }

  location / {
    auth_request /_pirc_auth;
    try_files $uri $uri/ /index.html;
    # Static app only; see "Security response headers". `add_header` in a location
    # replaces the ones of the enclosing blocks, so keep them together here.
    add_header Content-Security-Policy "frame-ancestors 'none'" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "DENY" always;
    add_header Cache-Control "no-cache" always;
    etag off;
    if_modified_since off;
  }
}
```

`proxy_set_header x-pirc-user $pirc_user` with an empty variable removes the header, which is what the device-token branch relies on.

## Security response headers

The static app (not `/api/` or `/node/`, and not [`sandbox.html`](#the-frame-for-agent-html)) is sent with these headers (the first four are security headers; `Cache-Control` rides along, see [Web bundle](#web-bundle)):

| Header                                            | Why                                                                                                                |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| `Content-Security-Policy: frame-ancestors 'none'` | No other site can embed the app in a frame. Only a header works for this directive; a `<meta>` element ignores it. |
| `X-Frame-Options: DENY`                           | The same for browsers that do not read `frame-ancestors`.                                                          |
| `Referrer-Policy: no-referrer`                    | A link followed from the app does not tell the destination where the app is.                                       |
| `X-Content-Type-Options: nosniff`                 | Files are used as the type they are served as. The gateway already sets this on `/api/`.                           |
| `Cache-Control: no-cache`                         | Every file is revalidated: the bundle has no hashed file names.                                                    |

The rest of the page policy (what the page may load) is a `<meta http-equiv="Content-Security-Policy">` element in the Web bundle's `index.html` (`apps/app/web/index.html`), so every deployment has it without proxy configuration:

```text
default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline';
img-src 'self' data: blob:; media-src 'self' blob:; font-src 'self' data:; connect-src 'self';
worker-src 'self'; manifest-src 'self'; object-src 'none'; base-uri 'self'
```

- `script-src 'self' 'wasm-unsafe-eval'`: the page has no inline script (the Flutter loader's configuration is the external `flutter_bootstrap.js`) and no `eval`. `'wasm-unsafe-eval'` only lets CanvasKit compile its WebAssembly.
- `style-src 'unsafe-inline'`: Flutter's engine and rendered content set inline styles. Styles cannot fetch anything; `img-src`, `font-src` and `default-src` still apply to every `url()` inside them.
- Images and media come only from the page's own origin or inline data. CanvasKit and the fallback fonts (Roboto, Noto) are part of the bundle (`canvaskit/`, `fonts/`); nothing is fetched from `gstatic.com` or any other host.
- `base-uri 'self'`, not `'none'`: `index.html` keeps its `<base href="/">`, which Flutter's loader needs to find its files from a deep link such as `/?nativeManagement=…`.
- The page policy omits `form-action`. The app renders message forms itself: they may validate input but never submit it.

Do not add a second, different `Content-Security-Policy` header with other directives for the same page: browsers apply every policy they are sent, so the strictest combination wins. The `frame-ancestors 'none'` header above has no other directive and combines safely.

nginx and Traefik: see the examples above. The NixOS module sets them on the static location. Caddy (a fragment for the static routes; keep the `/api/` and `/node/` handlers as they are):

```caddyfile
pirc.example.ts.net {
  @app not path /api/* /node/* /sandbox.html
  header @app {
    Content-Security-Policy "frame-ancestors 'none'"
    Referrer-Policy "no-referrer"
    X-Content-Type-Options "nosniff"
    X-Frame-Options "DENY"
    Cache-Control "no-cache"
  }
  @frame path /sandbox.html
  header @frame {
    Content-Security-Policy "sandbox allow-scripts; frame-ancestors 'self'"
    Connection-Allowlist "()"
    Referrer-Policy "no-referrer"
    X-Content-Type-Options "nosniff"
    X-Frame-Options "SAMEORIGIN"
    Cache-Control "no-cache"
  }
  # … forward auth, /api/ and /node/connect handlers, static file server …
}
```

## The frame for agent HTML

`sandbox.html` is the page the Web app frames to show HTML an agent wrote, with its scripts running and no way to the app or to the network. Nothing in the app opens it yet. The server must send it, and only it, with these headers:

| Header                                                                                       | Why                                                                                                                                                                                             |
| -------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `Content-Security-Policy: sandbox allow-scripts; frame-ancestors 'self'`                     | The page has no origin, so what runs in it has no cookie, storage or API of the app, even when it is opened by its address. Only the app may frame it.                                          |
| `Connection-Allowlist: ()`                                                                   | The page may connect to no server. The page's own policy stops what a document would load; this header also stops what such a policy does not cover: connection hints, prerendering and WebRTC. |
| `X-Frame-Options: SAMEORIGIN`                                                                | In place of `DENY`, which would keep the app from framing its own page.                                                                                                                         |
| `Referrer-Policy: no-referrer`, `X-Content-Type-Options: nosniff`, `Cache-Control: no-cache` | As on the rest of the static app.                                                                                                                                                               |

- **The page checks its own situation.** It takes a document only when it has no origin and the browser shows that the `Connection-Allowlist` header is in force: a request to its own address fails, a WebRTC connection is reported as failed as soon as it has a description, and it finds no candidate. Browsers built on Chromium 157 or newer pass both. In any other browser the app says that the document is not shown there, whatever the server sends.
- **A server not yet configured for it** (the rule of the other files applies to `sandbox.html` too) sends `X-Frame-Options: DENY`, so the browser does not load the frame and the app says that the document could not be loaded. The rest of the app is unaffected.
- **Nothing else may add to these headers.** A second `X-Frame-Options`, or a second policy with `frame-ancestors 'none'`, from an outer block, an entry point middleware or another proxy blocks the frame.
- **The other files keep `frame-ancestors 'none'` and `X-Frame-Options: DENY`.**

## Proxy shared secret

The trusted-proxy check is by peer address only, so on a shared host any local process connecting from `127.0.0.1` looks like the proxy. Set `PIRC_PROXY_SECRET` on the gateway (≥ 32 random characters, e.g. `openssl rand -base64 36`) and have the proxy prove itself with it on every `/api/` request; the gateway then refuses trusted-address requests without the matching `x-pirc-proxy-secret` header. The gateway refuses to start without it (unless `PIRC_PROXY_SECRET_REQUIRED=false`, for development only).

nginx: keep the header in a file readable only by root and the nginx account, outside any world-readable config or the Nix store. The [example](#nginx-authelia-auth_request) includes it in `location /api/` and in the two pairing locations, and sends none to `/node/connect`:

```nginx
# /etc/nginx/pirc-proxy-secret.conf (mode 0640, owner root, group nginx)
proxy_set_header X-Pirc-Proxy-Secret "<secret>";
```

Traefik: the `pirc-proxy-secret` middleware of the [example](#traefik-authelia-forward-auth-middleware) adds it to `pirc-api`, `pirc-device` and the two pairing routers. Define it in a file-provider file that only Traefik can read (not in container labels or a world-readable file).

The [NixOS module](nixos.md) does this for its nginx virtual host: it generates the secret at first start into the gateway's state directory and writes the nginx snippet to `/run/pirc-nginx` (root and the nginx group only); nothing reaches the Nix store.

Even with the secret, a node on the gateway host should run its agents network-sandboxed: they must not be able to talk to the gateway port at all.

## Traefik (Authelia forward-auth middleware)

Set `PIRC_IDENTITY_HEADER=remote-user` on the Gateway: it is the header Authelia answers with, and Traefik replaces it on every request it authenticates. Every other router removes it.

Routers on the same host, ordered by priority:

```yaml
http:
  routers:
    pirc-node: # remote nodes; no auth middleware, identity header removed
      rule: Host(`pirc.example.ts.net`) && Path(`/node/connect`)
      priority: 300
      service: pirc-gateway
      middlewares: [pirc-strip-identity]
    pirc-pair-request: # an app with no token ("Pairing routes"); no auth middleware
      rule: Host(`pirc.example.ts.net`) && Method(`POST`) && Path(`/api/pairing/requests`)
      priority: 250
      service: pirc-gateway
      middlewares: [pirc-pair-request-limit, pirc-pair-body, pirc-pair-headers, pirc-proxy-secret]
    pirc-pair-claim:
      rule: Host(`pirc.example.ts.net`) && Method(`POST`) && PathRegexp(`^/api/pairing/requests/[A-Za-z0-9_-]{32}/claim$`)
      priority: 250
      service: pirc-gateway
      middlewares: [pirc-pair-claim-limit, pirc-pair-body, pirc-pair-headers, pirc-proxy-secret]
    pirc-device: # phones; no auth middleware, identity header removed
      rule: Host(`pirc.example.ts.net`) && PathPrefix(`/api/`) && HeaderRegexp(`Authorization`, `(?i)^bearer\s+pirc_dev_`)
      priority: 200
      service: pirc-gateway
      middlewares: [pirc-strip-identity, pirc-proxy-secret]
    pirc-api: # browsers
      rule: Host(`pirc.example.ts.net`) && PathPrefix(`/api/`)
      priority: 100
      service: pirc-gateway
      middlewares: [authelia, pirc-proxy-secret]
    pirc-sandbox: # the frame for agent HTML: headers of its own
      rule: Host(`pirc.example.ts.net`) && Path(`/sandbox.html`)
      priority: 60
      service: pirc-web
      middlewares: [authelia, pirc-frame-headers]
    pirc-web:
      rule: Host(`pirc.example.ts.net`)
      priority: 50
      service: pirc-web
      middlewares: [authelia, pirc-security-headers]
  middlewares:
    authelia:
      forwardAuth:
        address: http://127.0.0.1:9091/api/authz/forward-auth
        trustForwardHeader: true
        authResponseHeaders: [Remote-User] # replaces what the client sent
    pirc-strip-identity:
      headers:
        customRequestHeaders:
          Remote-User: '' # an empty value removes the header
    pirc-proxy-secret: # in a file only Traefik can read ("Proxy shared secret")
      headers:
        customRequestHeaders:
          X-Pirc-Proxy-Secret: '<secret>'
    pirc-pair-headers: # nothing of the client's identity or login
      headers:
        customRequestHeaders:
          Remote-User: ''
          X-Pirc-Management: ''
          Cookie: ''
    pirc-pair-body:
      buffering:
        maxRequestBodyBytes: 4096
    pirc-pair-request-limit:
      rateLimit: { average: 1, period: 5m, burst: 6 }
    pirc-pair-claim-limit:
      rateLimit: { average: 10, period: 1s, burst: 21 }
    pirc-security-headers: # static app only
      headers:
        customResponseHeaders:
          Content-Security-Policy: "frame-ancestors 'none'"
          Referrer-Policy: no-referrer
          X-Content-Type-Options: nosniff
          X-Frame-Options: DENY
          Cache-Control: no-cache
    pirc-frame-headers: # sandbox.html only
      headers:
        customResponseHeaders:
          Content-Security-Policy: "sandbox allow-scripts; frame-ancestors 'self'"
          Connection-Allowlist: '()'
          Referrer-Policy: no-referrer
          X-Content-Type-Options: nosniff
          X-Frame-Options: SAMEORIGIN
          Cache-Control: no-cache
  services:
    pirc-gateway:
      loadBalancer:
        servers: [{ url: 'http://127.0.0.1:8787' }]
    pirc-web:
      loadBalancer:
        servers: [{ url: 'http://127.0.0.1:18788' }] # any static file server
```

- `PIRC_IDENTITY_HEADER` and `authResponseHeaders` must name the same header: it is the only one Traefik takes from Authelia's answer in place of what the client sent. A `headers` middleware cannot rename a header; it only sets a fixed value.
- Traefik gives an address its whole burst back once it has asked nothing for a little longer than one request takes at the average rate. With `average: 1, period: 5m`, that is 6 new pairing requests in 5 minutes.
- On Traefik v2 the matcher is `HeadersRegexp`, and the claim rule's path is ``Path(`/api/pairing/requests/{id:[A-Za-z0-9_-]{32}}/claim`)``.
- A middleware attached to the entry point applies to the pairing routers too: forward auth must not be one of them. No check of this repository runs Traefik; verify the two rules with the commands below.
- Serve the web bundle from any static server (nginx, Caddy, a plain file server in a pinch) with a fallback to `index.html` and the headers above; it is plain files.

## Verifying

Run these from a machine that goes through the proxy; replace the host.

```sh
H=https://pirc.example.ts.net

# 1. An API call of the Web app without a session cookie: 401, not a redirect and not gateway JSON.
curl -s -o /dev/null -w '%{http_code}\n' -H 'Sec-Fetch-Mode: cors' -H 'Accept: application/json' $H/api/sessions

# 2. Forged identity header from outside: must NOT be accepted (redirect or 401/403; never 200).
#    Use the name in PIRC_IDENTITY_HEADER if you set one (Traefik: remote-user).
curl -s -o /dev/null -w '%{http_code}\n' -H 'x-pirc-user: alice@example.com' $H/api/sessions

# 2b. On the gateway host, with PIRC_PROXY_SECRET set: a direct request without the secret is refused (401).
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: pirc.example.ts.net' -H 'x-pirc-user: alice@example.com' http://127.0.0.1:8787/api/sessions

# 3. A fake device token reaches the gateway (JSON error with code "unauthenticated"), not the login page.
curl -s -H 'Authorization: Bearer pirc_dev_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx' $H/api/sessions

# 4. A real device token works and is scoped: sessions 200, providers 403.
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $TOKEN" $H/api/sessions
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $TOKEN" $H/api/providers

# 5. A node without a token gets HTTP 401 on the handshake (never 101, never an auth redirect).
curl -s -o /dev/null -w '%{http_code}\n' -H 'Upgrade: websocket' -H 'Connection: Upgrade' \
  -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGVzdA==' $H/node/connect

# 6. Pairing: the two routes reach the gateway without a login (JSON with code "invalid_input"), refuse a
#    bearer token ("bearer_not_allowed") and nothing else is open (a refusal or the login, never JSON data).
pair() { curl -s -X POST -H 'content-type: application/json' -H 'x-pirc-client: pirc-app/2' "$@"; echo; }
pair -d '{}' $H/api/pairing/requests
pair -d '{}' -H 'Authorization: Bearer x' $H/api/pairing/requests
curl -s -o /dev/null -w '%{http_code}\n' $H/api/pairing/requests
curl -s -o /dev/null -w '%{http_code}\n' $H/api/pairing/approvals/x

# 7. The static app carries the security headers and is revalidated (all five lines appear).
curl -sI $H/ | grep -iE '^(content-security-policy|referrer-policy|x-content-type-options|x-frame-options|cache-control):'

# 8. The frame's page carries its own, each once: the sandbox policy, `()` and SAMEORIGIN.
#    Use the session cookie of a signed-in browser.
curl -sI -H "Cookie: $SESSION_COOKIE" $H/sandbox.html | grep -iE '^(content-security-policy|connection-allowlist|x-frame-options):'
```

Then log in through the browser and confirm `GET /api/nodes` lists every node.
