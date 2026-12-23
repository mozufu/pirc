# Cross-layer checks (scripts/e2e)

Scripted, re-runnable checks that start the real `pirc-gateway` and `pirc-node` with fresh temporary state and
exercise them through a reverse proxy. They run with the system `node` (no bun) and a built tree, and clean up after
themselves.

```sh
node scripts/e2e/run-all.mjs                    # V1 and V2 (builds the current Gateway and Node first)
node scripts/e2e/run-all.mjs --only v2          # a subset (v1 needs a local Chrome or Chromium)
apps/app/tool/build_web.sh                      # the bundle the next line tests
node scripts/e2e/run-all.mjs --only web         # the Web bundle (Chrome or Chromium); not in the default set
```

Each script can also run alone (`node scripts/e2e/v2-proxy.mjs`) and exits non-zero on a failure. Set
`PIRC_E2E_SKIP_BUILD=1` to reuse `target/debug`, or `PIRC_E2E_BIN_DIR` to the directory of already built
`pirc-gateway` and `pirc-node` (CI passes `target/release`; nothing is built then). Run directories are short paths under `/tmp` (`PIRC_E2E_TMP`
overrides): the nodes bind a Unix socket below them and macOS limits that path to about 100 characters.

## What is real, and what is not

- Real: the Gateway and Node executables, and their SQLite and file state (fresh per run).
- A local Node adapter (`startAdapter` in `lib.mjs`) plays the trusted proxy: it strips client-supplied identity and
  proxy-secret headers, adds the fixture identity, Host/Origin and the proxy secret, and forwards everything else.
- Real, for V1 and the Web bundle test: a headless Chrome or Chromium (see below).
- Not real: a nginx, Caddy or Traefik (none is installed; installing one needs the owner's approval), an APK, an
  emulator or a device.

Clients of these checks send `X-Pirc-Client: e2e/<API_VERSION>` themselves (`gatewayClient` and the client in
`v2-proxy.mjs`); `API_VERSION` is read from `crates/pirc-gateway/src/capabilities.rs`. The proxy forwards the header
unchanged and does not add it, so a client without it is refused `426 client_upgrade_required` through the proxy too
(one of the checks).

## V1 `v1-hostile-forms.mjs`: hostile HTML forms in a real browser

The request-shape rule says every state-changing request carries `X-Pirc-Request: 1` or is strict JSON, because a
plain HTML form can do neither. The threat is a page that rides the signed-in user's session (the proxy adds the
identity to whatever the browser sends). This check proves it in a real browser, with no client of ours involved:

- The Gateway and a directory Node run behind the local proxy adapter with `PIRC_PROXY_SECRET`. The adapter, not the
  Gateway, also serves the hostile pages, so they come from the same origin the app would be served from. A second
  local server is the "other origin".
- A headless Chrome opens one page per case; each page submits its form at once (a script clicks the submit button).
  Routes: `POST /api/pots` (creates a pot), `POST /api/pots/{id}/pause`, `/api/pots/settings` (PATCH-only: a form can
  only POST at it, the shape is refused before routing), `/api/sessions/{id}` (rename, also PATCH-only),
  `/api/sessions/{id}/control/acquire`, `/api/sessions/{id}/uploads`. Forms per route: `urlencoded`, `multipart`
  and `text/plain` (absolute and relative actions), a `text/plain` body that is valid JSON for the route (the form
  adds the `=` inside a string value), an empty form, and a `formaction` override; from the other origin the
  encodings and the JSON-shaped body again.
- Asserted from what the browser observed (CDP `Network` events): the form really was a POST to the route with the
  encoding under test and sent neither `X-Pirc-Request` nor `X-Pirc-Client` itself; from the app's origin the answer
  is exactly `415 request_shape_required`; from the other origin it is a 4xx (`403 invalid_origin`, the Origin check
  comes first). Asserted through the API: pots, pot settings, the session list and the session's control are
  unchanged afterwards (uploads are checked by status only).
- Other-origin `fetch`: a simple `no-cors` POST goes out and is refused; a request that carries the marker header
  or JSON, or uses PATCH, is stopped by the browser at the CORS preflight (the Gateway sends no CORS headers), so it
  never reaches the app.
- Control: the same bodies sent the legitimate way, by `fetch` from a page of the app's origin with
  `X-Pirc-Request: 1` and `X-Pirc-Client`, succeed (201 and 200) and change that state. A harness that submitted
  nothing, or bodies the routes reject anyway, could not pass.

The browser is the one installed on the machine, found in `PIRC_E2E_CHROME`, else common macOS and Linux paths
(Chrome, Chromium, Edge, Brave). It runs with `--headless=new`, a fresh profile and a debugging port it picks itself,
and is driven over the DevTools protocol with Node's built-in `WebSocket` (Node 22 or later); there is no npm
dependency (`browser.mjs`). With no browser the check prints `SKIP` and exits 0; set `PIRC_E2E_REQUIRE_BROWSER=1` to
make that a failure (for a CI job that is meant to have one). `node scripts/e2e/run-all.mjs --only v1` runs just this.

## V2 `v2-proxy.mjs`, `v2-proxy-config.mjs`: a reverse proxy and `X-Pirc-Request`

- `v2-proxy.mjs`: writes and uploads through the Node proxy, the Gateway running with `PIRC_PROXY_SECRET`. JSON write,
  body-less write with the header, raw upload with the header: success. The same without the header: 415. Also a wrong
  value, a doubled header, a spoofed client identity, bypassing the proxy, and a "lossy" hop that drops the header
  (JSON still works, body-less and raw uploads get 415: the symptom of such a proxy).
- `v2-proxy-config.mjs`: a static reading of `nix/module.nix` (Nix is not evaluated) and
  `docs/deploy/reverse-proxy.md` and the nginx example of `docs/deploy/quickstart-linux.md` for anything that would
  drop, overwrite or limit `X-Pirc-*` request headers.
  Informational lines (never failures) list what the docs do not say. It also reads the rules of the two pairing
  routes without identity (nginx in the module and the docs, Traefik in the docs): `POST` only, the whole path, the
  Gateway's id length, the proxy secret added and the identity, management and cookie headers removed, the client's
  address stated by the proxy, the same limits in every source, and that both nginx documents let a paired device's
  token past forward auth. Each planted fault (`GET` allowed, a prefix match, a
  missing secret, an identity header or a client's own address passed through and others) must make that review fail.

## V2 `v2-pairing.mjs`: pairing without identity

The adapter's `anonymousPairing` option forwards `POST /api/pairing/requests` and
`POST /api/pairing/requests/<id>/claim` with no identity, as the proxy rules do, and an adapter whose identity has no
user stands for the app, which is not signed in. Against a real Gateway with `PIRC_PROXY_SECRET`: a request without
identity is accepted; a claim with an identity header attached by mistake is anonymous; a bearer header is refused
`401 bearer_not_allowed`; the view, approve and deny routes, ordinary `/api/` routes and other spellings of the two
paths are refused without identity; and the whole exchange ends with a working device token. The adapter's
`clientAddress` option states the address as the proxy rules do: an address the client states itself is replaced, one
address has at most eight open requests, and with all twenty places taken a new address still pairs while an approved
request and one a browser has read keep theirs.

The module's nginx itself runs on CI in a NixOS VM (`nix/pairing-proxy-test.nix`, the **NixOS browser renderer
sandbox** workflow). check.yml runs the V2 group.

## Web bundle `web-bundle.mjs`: the production Web build in a real browser

It serves an already built `apps/app/build/web` (build it with `apps/app/tool/build_web.sh`) behind the proxy
adapter, in front of a real Gateway and Node with a pot and a session, and checks in headless Chrome:

- The app boots and shows the signed-in app. It paints on a canvas, so the check reads Flutter's semantics tree
  (turned on by clicking the engine's placeholder): the four tabs and the pot read from the Gateway.
- The `/api/hints` and `/api/events` sockets connect (101) with `client=pirc-app/<API_VERSION>`.
- The app-shell service worker installs and activates; after a reload it controls the page, and Cache Storage holds
  the shell and nothing under `/api/` or `/node/`.
- Chrome finds the page installable (`Page.getInstallabilityErrors`, `Page.getAppManifest`) and the manifest locks no
  orientation.
- With the network off the app still opens. "Off" is the adapter stopped and the browser's HTTP cache emptied: the
  page and its worker have no other way to the origin, so only the worker's cache can supply the files. (The
  DevTools network emulation of a page need not reach a worker's own requests.)
- No CSP violation, no uncaught error, and no request or socket to another origin from any target: the page and
  every worker are attached before their first script (`browser.watch()`). Chrome is also told to resolve no
  other host, so nothing leaves the machine.

Then **Reload** and push, each in a browser of its own:

- Two builds are made from the bundle, each with its own `sw.js` from `apps/app/tool/generate_web_sw.py` (so
  `python3` is needed) and a small script in `index.html` that drives the page; the second has one sentence of the "too
  old" page changed in `main.dart.js`. The adapter drops `X-Pirc-Client`, so the real Gateway refuses the app as too
  old. With the first build's worker in control, the second takes its place on the server, and one press of **Reload**
  must put the second build's sentence on screen within 20 seconds. Its control loads the page again the plain way,
  with the second worker waiting, and must still see the first build. Both run in a browser with no DevTools: the page
  presses the button and reports to the server itself, so what is timed is what a user's browser does. In a browser
  that draws without a GPU, such as a CI runner, the time limit also covers the check for the new worker while the
  button's progress ring turns: asked with `registration.update()`, Chrome held it back for about a minute.
- Push messages are delivered with the DevTools `ServiceWorker.deliverPushMessage` command: the page told the worker
  its language; a push with nothing to show while no window is visible leaves a silent notification that closes
  itself; a push about a session is shown, its click takes the open window there, and the same push is not shown
  while that session is on screen; with no window, the click asks for the address of the session, and the app
  started at that address shows it.

- Web Push is turned on and off with the switch in Settings → Notifications, with real mouse clicks. In one browser
  Chrome's own `pushManager.subscribe` runs and, with no push service to reach, the page must say so and register
  nothing. In another, the page's `PushManager` and notification permission are stand-ins (the endpoint is a closed
  port of this machine): the permission is asked while the click is being handled, with and without Flutter's
  semantics tree; the Gateway gets one `web` target; turning push off, and choosing "This is a shared computer",
  each end the subscription and its entry. Nothing asks the Gateway to send a test.

The browser that receives push keeps notifications to itself (`--disable-features=NativeNotifications,SystemNotifications`): handed
to macOS, one that the system does not put on screen drops out of `getNotifications()` again.

Then **message content**: the fake model answers a real first message with pictures and media that name the page's
own server (relative, protocol-relative, absolute, in HTML `img`, `srcset`, `picture`, a table cell, a CSS background,
inline SVG, a `data:` SVG and a video poster) and with two addresses elsewhere.

- Showing the reply and tapping every picture of the own server asks the Gateway for none of them and opens no tab.
  "Asks" is read at the proxy adapter, which sees the page and its worker alike, and in the browser's requests.
- A tap on the remote picture and on the remote clip opens that address in a new tab, inside the user's gesture, with
  `noopener` and `noreferrer`.
- Control: with a stand-in for the browser's `URL` that calls every reference whole and foreign, the same tap does
  reach the Gateway.

What headless Chrome does not allow here:

- DevTools cannot click a notification. The check dispatches `notificationclick` inside the worker. That is not a
  user's gesture, so `focus()` and `openWindow()` are refused (`InvalidAccessError`): the address given to
  `openWindow` is recorded and loaded by the check, and that a window comes to the front is not checked.
- A message delivered by DevTools does not pass through Chrome's push service code, so Chrome never adds its own
  "updated in the background" notification, whatever the worker shows. Nothing here proves that Chrome stays quiet
  after a real push.
- No real subscription is made and nothing is sent to a push service. Encryption is the Gateway's (`fake_push.rs`).
  That a real push service accepts the subscription, and delivers, is checked on real devices.

Then **the frame for agent HTML** (`web-frame.mjs`): `sandbox.html` of the bundle, framed in the app's page as
`web_document_frame.dart` frames it, with documents that try to get out. The page takes a document only in Chromium 157
and newer; where `PIRC_E2E_CHROME` is older, `PIRC_E2E_FRAME_CHROME` names the browser for these checks. One of them
still runs in the older one, where the page refuses.

- A document runs with the origin `null`, tells its height (with and without a doctype) and reads nothing of the app:
  no page, storage, cookie, cache, service worker or API. Its control runs the same attempts in the app's page.
- A document and the frames it makes send nothing anywhere, moving in fifteen ways and asking with connection hints,
  prerendering and WebRTC, to ICE servers and to an address the document names itself. What listens is a server of this machine for each kind of request. Controls: without the
  `Connection-Allowlist` header and the app's `frame-src` it all arrives, and with `frame-src` alone only the moves
  stop. A DNS lookup cannot be seen here and is not checked.
- The page takes one document, once, from its parent only; it runs none when the header is missing or lets something
  through, and the app's other headers stop the browser from loading it at all. With a list that allows WebRTC it
  still refuses when no candidate reaches it in time, and when the browser says the connection failed. Where the
  browser cannot set a description it asks again, and refuses when it never can.
- A click in a document opens no window or dialog, starts no download, and moves neither the app nor its focus.
- Opened by its address or framed by another site, the page does nothing, with its `Content-Security-Policy` header
  and without it; its control is the same page with its own two conditions taken out.
- The service worker neither stores the page nor answers for it, online, offline or with a new build waiting.

Its headers are read from `nix/module.nix` like the others. The app's side of the frame is tested by
`apps/app/test/document_frame_test.dart` and, in Chrome, `apps/app/test/browser/web_document_frame_test.dart`.

Then **pairing** (`web-pairing.mjs`), the two approval pages of the Web build. "The phone" is a second adapter that
adds no identity, as a proxy does for a client without a login; "the browser" is the bundle behind the adapter that
adds it.

- The phone creates a pairing request, the browser opens `/?pair=<id>` and presses **Approve**, the check reads the
  6-digit code from the page as a screen reader gets it, the phone claims its token with it and uses it on `GET /api/device`. Control: a code
  that is not the one on the screen gets no token. A second request is denied with **Deny** and ends.
- The paired phone asks for management access, the browser opens `/?nativeManagement=<id>` and approves, and the
  phone's grant lists the devices.
- Settings → Devices shows the page's address and says that a phone cannot reach it (it is `127.0.0.1` here), and
  `/` with an unknown query opens the start tab.
- Control: a copy of the bundle that drops the query of its address shows no approval page.

Negative controls always run afterwards, each on a temporary copy of the bundle (`build/web` is never changed) with
one planted fault, and pass only when the matching check catches it: an inline script in `index.html` (CSP check),
a worker that stores an `/api/` answer (cache check), a worker that calls another origin (origin check) and a manifest
that asks for a browser tab (install check).

The server of `web-static.mjs` sends the static headers of `nix/module.nix` (read from the module; `sandbox.html`
its own), no validators, and `index.html` for a path that names no file. `staticApp().serve(dir)` puts another build in its place.

A missing bundle is a failure. A missing browser is a skip unless `PIRC_E2E_REQUIRE_BROWSER=1`, which CI sets (the
release job of `.github/workflows/check.yml`).

## Retired checks

The old V1 (hostile forms in the Svelte Web client's Markdown preview; today's V1 keeps its same-origin raw-form
half, without that client) and V3 (old and new Web clients against old and new Gateways) drove `apps/web`, which was
deleted on 2026-12-10, together with the dedicated test-browser helper they used. The old Android JVM App cells were retired with the M8 cutover. Both are described in
[historical records](../../docs/development/historical-records.md#removed-svelte-web-client).
