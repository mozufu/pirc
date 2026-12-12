# Cross-layer checks (scripts/e2e)

Scripted, re-runnable checks that start the real `pirc-gateway` and `pirc-node` with fresh temporary state and
exercise them through a reverse proxy. They run with the system `node` (no bun) and a built tree, and clean up after
themselves.

```sh
node scripts/e2e/run-all.mjs                    # V1 and V2 (builds the current Gateway and Node first)
node scripts/e2e/run-all.mjs --only v2          # a subset (v1 needs a local Chrome or Chromium)
```

Each script can also run alone (`node scripts/e2e/v2-proxy.mjs`) and exits non-zero on a failure. Set
`PIRC_E2E_SKIP_BUILD=1` to reuse `target/debug`. Run directories are short paths under `/tmp` (`PIRC_E2E_TMP`
overrides): the nodes bind a Unix socket below them and macOS limits that path to about 100 characters.

## What is real, and what is not

- Real: the Gateway and Node executables, and their SQLite and file state (fresh per run).
- A local Node adapter (`startAdapter` in `lib.mjs`) plays the trusted proxy: it strips client-supplied identity and
  proxy-secret headers, adds the fixture identity, Host/Origin and the proxy secret, and forwards everything else.
- Real, for V1 only: a headless Chrome or Chromium (see below).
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
  `docs/deploy/reverse-proxy.md` for anything that would drop, overwrite or limit `X-Pirc-*` request headers.
  Informational lines (never failures) list what the docs do not say.

## Retired checks

The old V1 (hostile forms in the Svelte Web client's Markdown preview; today's V1 keeps its same-origin raw-form
half, without that client) and V3 (old and new Web clients against old and new Gateways) drove `apps/web`, which was
deleted on 2026-12-10, together with the dedicated test-browser helper they used. The old Android JVM App cells were retired with the M8 cutover. Both are described in
[historical records](../../docs/development/historical-records.md#removed-svelte-web-client).
