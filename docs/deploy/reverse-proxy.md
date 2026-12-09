# Reverse proxy and forward auth

The gateway has no login of its own. It trusts an identity header **only** from the peer addresses in `PIRC_TRUSTED_PROXIES`, so the proxy is part of the security boundary. This page lists what the proxy must do and gives nginx and Traefik examples. The [NixOS module](nixos.md) generates the nginx part.

## Routes

| Path                                             | Forward auth | Identity header                | Notes                                                                                    |
| ------------------------------------------------ | ------------ | ------------------------------ | ---------------------------------------------------------------------------------------- |
| `/` (static web bundle)                          | yes          | not needed                     | Serve the Flutter Web build ([Web bundle](#web-bundle)) with a fallback to `index.html`. |
| `/api/…`, browser requests                       | yes          | **set** from the auth response | HTTP and WebSocket (`/api/events`, terminal and browser streams). Long-lived upgrades.   |
| `/api/…` with `Authorization: Bearer pirc_dev_…` | **no**       | **stripped**                   | Phone device tokens; the gateway validates them itself.                                  |
| `/node/connect`                                  | **no**       | **stripped**                   | WebSocket from nodes, authenticated by `PIRC_NODE_TOKEN`. Only needed for remote nodes.  |

Rules that hold for every route:

- Always overwrite the identity header. A client-supplied `x-pirc-user` must never reach the gateway; on the device-token and node routes it must be removed. The gateway refuses a request carrying both a device token and an identity header (fail-closed), but that only protects you if the header is absent when it should be.
- Add `x-pirc-proxy-secret: <secret>` (the gateway's `PIRC_PROXY_SECRET`) to every `/api/` request, browser and device-token alike (see [below](#proxy-shared-secret)).
- Pass `Host` and `Origin` through unchanged; the gateway compares them exactly against `PIRC_ALLOWED_HOSTS` and `PIRC_ALLOWED_ORIGINS`.
- Use TLS end to end from the client to the proxy. The proxy → gateway hop is plain HTTP on loopback or a private interface.
- Do not expose the gateway or the proxy on the public Internet (no Tailscale Funnel). Forward auth is a second factor for a private network, not an Internet-facing login.
- Static serving: the bundle is immutable per build. The `index.html` and `sw.js` should be served with `Cache-Control: no-cache` so upgrades are seen; hashed files under `/assets/` may be cached for long.
- Send the [security response headers](#security-response-headers) with the static app.

## Web bundle

The gateway does not serve the Web client; a static server behind the proxy does.

The old Svelte client (`apps/web`) does not work with this Gateway. It sends no `X-Pirc-Client` header, so the Gateway answers its API calls `426 client_upgrade_required` ([Client version](../development/gateway-and-node.md#client-version)), and the page shows an error instead of sessions. The Nix package's `share/pirc/web`, the release archives' `share/pirc/web` and `apps/web/dist` still hold that client until the Web cutover (M11, see the [roadmap](../../plans/roadmap.md)); do not serve them.

What to serve is the Flutter Web build of `apps/app`:

```sh
cd apps/app
flutter build web
```

The files are in `apps/app/build/web`. Serve that directory at `/`. No release or Nix package carries this build yet. Its production setup (self-hosted CanvasKit and fonts, a content security policy, the service worker and cache headers) is part of M11 ([plans/client.md](../../plans/client.md#web-build-m11)), so treat a self-built bundle as a preview and check it behind your proxy before you rely on it. The [NixOS module](nixos.md)'s virtual host serves the package's `share/pirc/web`, so it serves the old client until M11; to serve your own build, set the virtual host's `root` with `lib.mkForce`.

## Device tokens

Phones pair from the web (**Settings → Devices → Phones**) and then send `Authorization: Bearer pirc_dev_…`. For these requests the proxy must:

1. skip forward auth (otherwise the phone gets the login page),
2. strip the identity header,
3. still route to the same gateway, which checks the token's hash, the trusted peer and `Host`.

Ordinary device tokens cannot reach `/api/devices*`, `/api/providers*`, `/api/provider-auth/*` or `/api/assistant/node/release`; everything else acts as the paired user. A paired App can request temporary management access through `/api/native-management/requests`. A same-owner browser must explicitly approve the displayed capabilities through normal forward auth. The device then redeems a verifier once and sends `X-Pirc-Management` beside its ordinary paired bearer on the approved management routes for up to 15 minutes. Preserve that header on device requests; it never replaces bearer authentication or the stripped identity policy. The confirmation URL `/?nativeManagement=<request-id>` must use the normal static bundle/SPA fallback and browser forward auth. Update both Gateway and web bundle to enable this flow.

Pairing expiry is `PIRC_DEVICE_TOKEN_IDLE_DAYS` / `PIRC_DEVICE_TOKEN_MAX_DAYS` on the gateway. Revoking or expiring the primary device token also prevents use of any temporary management grant. See [native management authorization](../architecture/native-management.md) for cancellation, restart and offline behavior.

## nginx (Authelia `auth_request`)

The NixOS module generates the equivalent of this; adapt paths and the auth endpoint.

```nginx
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
    proxy_set_header Host $http_host;
    proxy_set_header Origin $http_origin;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_read_timeout 1h;
  }

  # Remote nodes only.
  location = /node/connect {
    proxy_pass http://127.0.0.1:8787;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header x-pirc-user "";
    proxy_read_timeout 1h;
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
  }
}
```

`proxy_set_header x-pirc-user $pirc_user` with an empty variable removes the header, which is what the device-token branch relies on.

## Security response headers

The static app (not `/api/` or `/node/`) is sent with these headers:

| Header                                            | Why                                                                                                                |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| `Content-Security-Policy: frame-ancestors 'none'` | No other site can embed the app in a frame. Only a header works for this directive; a `<meta>` element ignores it. |
| `X-Frame-Options: DENY`                           | The same for browsers that do not read `frame-ancestors`.                                                          |
| `Referrer-Policy: no-referrer`                    | A link followed from the app does not tell the destination where the app is.                                       |
| `X-Content-Type-Options: nosniff`                 | Files are used as the type they are served as. The gateway already sets this on `/api/`.                           |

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
- No `form-action`: a form in a message may submit to another site on purpose.

Do not add a second, different `Content-Security-Policy` header with other directives for the same page: browsers apply every policy they are sent, so the strictest combination wins. The `frame-ancestors 'none'` header above has no other directive and combines safely.

nginx and Traefik: see the examples above. The NixOS module sets them on the static location. Caddy (a fragment for the static routes; keep the `/api/` and `/node/` handlers as they are):

```caddyfile
pirc.example.ts.net {
  @app not path /api/* /node/*
  header @app {
    Content-Security-Policy "frame-ancestors 'none'"
    Referrer-Policy "no-referrer"
    X-Content-Type-Options "nosniff"
    X-Frame-Options "DENY"
  }
  # … forward auth, /api/ and /node/connect handlers, static file server …
}
```

## Proxy shared secret

The trusted-proxy check is by peer address only, so on a shared host any local process connecting from `127.0.0.1` looks like the proxy. Set `PIRC_PROXY_SECRET` on the gateway (≥ 32 random characters, e.g. `openssl rand -base64 36`) and have the proxy prove itself with it on every `/api/` request; the gateway then refuses trusted-address requests without the matching `x-pirc-proxy-secret` header. The gateway refuses to start without it (unless `PIRC_PROXY_SECRET_REQUIRED=false`, for development only).

nginx: keep the header in a file readable only by root and the nginx account, outside any world-readable config or the Nix store, and include it in `location /api/`:

```nginx
# /etc/nginx/pirc-proxy-secret.conf (mode 0640, owner root, group nginx)
proxy_set_header X-Pirc-Proxy-Secret "<secret>";
```

```nginx
  location /api/ {
    # … as above …
    include /etc/nginx/pirc-proxy-secret.conf;
  }

  location = /node/connect {
    # … as above …
    proxy_set_header X-Pirc-Proxy-Secret "";
  }
```

Traefik: add a `headers` middleware with `customRequestHeaders: { X-Pirc-Proxy-Secret: '<secret>' }` to both `pirc-api` and `pirc-device`, defined in a file-provider file that only Traefik can read (not in container labels or a world-readable file).

The [NixOS module](nixos.md) does this for its nginx virtual host: it generates the secret at first start into the gateway's state directory and writes the nginx snippet to `/run/pirc-nginx` (root and the nginx group only); nothing reaches the Nix store.

Even with the secret, a node on the gateway host should run its agents network-sandboxed: they must not be able to talk to the gateway port at all.

## Traefik (Authelia forward-auth middleware)

Three routers on the same host, ordered by priority:

```yaml
http:
  routers:
    pirc-node: # remote nodes; no auth middleware, identity header removed
      rule: Host(`pirc.example.ts.net`) && Path(`/node/connect`)
      priority: 300
      service: pirc-gateway
      middlewares: [pirc-strip-identity]
    pirc-device: # phones; no auth middleware, identity header removed
      rule: Host(`pirc.example.ts.net`) && PathPrefix(`/api/`) && HeaderRegexp(`Authorization`, `(?i)^bearer\s+pirc_dev_`)
      priority: 200
      service: pirc-gateway
      middlewares: [pirc-strip-identity]
    pirc-api: # browsers
      rule: Host(`pirc.example.ts.net`) && PathPrefix(`/api/`)
      priority: 100
      service: pirc-gateway
      middlewares: [authelia]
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
        authResponseHeaders: [Remote-User]
    pirc-strip-identity:
      headers:
        customRequestHeaders:
          X-Pirc-User: '' # an empty value removes the header
    pirc-security-headers: # static app only
      headers:
        customResponseHeaders:
          Content-Security-Policy: "frame-ancestors 'none'"
          Referrer-Policy: no-referrer
          X-Content-Type-Options: nosniff
          X-Frame-Options: DENY
  services:
    pirc-gateway:
      loadBalancer:
        servers: [{ url: 'http://127.0.0.1:8787' }]
    pirc-web:
      loadBalancer:
        servers: [{ url: 'http://127.0.0.1:18788' }] # any static file server
```

- Authelia's `Remote-User` must be renamed to the gateway's identity header (`X-Pirc-User` by default). With Traefik that is a second `headers` middleware on `pirc-api`, or configure Authelia to emit the header name you set in `PIRC_IDENTITY_HEADER`.
- On Traefik v2 the matcher is `HeadersRegexp`.
- Serve the web bundle from any static server (nginx, Caddy, `python3 -m http.server` in a pinch); it is plain files.

## Verifying

Run these from a machine that goes through the proxy; replace the host.

```sh
H=https://pirc.example.ts.net

# 1. Browser path without a session cookie: the auth login redirect, not gateway JSON.
curl -s -o /dev/null -w '%{http_code}\n' $H/api/sessions

# 2. Forged identity header from outside: must NOT be accepted (redirect or 401/403; never 200).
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

# 6. The static app carries the security headers (all four lines appear).
curl -sI $H/ | grep -iE '^(content-security-policy|referrer-policy|x-content-type-options|x-frame-options):'
```

Then log in through the browser and confirm `GET /api/nodes` lists every node.
