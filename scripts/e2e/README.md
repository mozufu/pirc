# Cross-layer checks (scripts/e2e)

Scripted, re-runnable checks that start the real `pirc-gateway` and `pirc-node` with fresh temporary state and
exercise them through a reverse proxy. They run with the system `node` (no bun) and a built tree, and clean up after
themselves.

```sh
node scripts/e2e/run-all.mjs                    # V2 (builds the current Gateway and Node first)
node scripts/e2e/run-all.mjs --only v2          # a subset; V2 is the only group left
```

Each script can also run alone (`node scripts/e2e/v2-proxy.mjs`) and exits non-zero on a failure. Set
`PIRC_E2E_SKIP_BUILD=1` to reuse `target/debug`. Run directories are short paths under `/tmp` (`PIRC_E2E_TMP`
overrides): the nodes bind a Unix socket below them and macOS limits that path to about 100 characters.

## What is real, and what is not

- Real: the Gateway and Node executables, and their SQLite and file state (fresh per run).
- A local Node adapter (`startAdapter` in `lib.mjs`) plays the trusted proxy: it strips client-supplied identity and
  proxy-secret headers, adds the fixture identity, Host/Origin and the proxy secret, and forwards everything else.
- Not real: a nginx, Caddy or Traefik (none is installed; installing one needs the owner's approval), a browser, an
  APK, an emulator or a device.

Clients of these checks send `X-Pirc-Client: e2e/<API_VERSION>` themselves (`gatewayClient` and the client in
`v2-proxy.mjs`); `API_VERSION` is read from `crates/pirc-gateway/src/capabilities.rs`. The proxy forwards the header
unchanged and does not add it, so a client without it is refused `426 client_upgrade_required` through the proxy too
(one of the checks).

## V2 `v2-proxy.mjs`, `v2-proxy-config.mjs`: a reverse proxy and `X-Pirc-Request`

- `v2-proxy.mjs`: writes and uploads through the Node proxy, the Gateway running with `PIRC_PROXY_SECRET`. JSON write,
  body-less write with the header, raw upload with the header: success. The same without the header: 415. Also a wrong
  value, a doubled header, a spoofed client identity, bypassing the proxy, and a "lossy" hop that drops the header
  (JSON still works, body-less and raw uploads get 415: the symptom of such a proxy).
- `v2-proxy-config.mjs`: a static reading of `nix/module.nix` (Nix is not evaluated) and
  `docs/deploy/reverse-proxy.md` for anything that would drop, overwrite or limit `X-Pirc-*` request headers.
  Informational lines (never failures) list what the docs do not say.

## Retired checks

V1 (hostile forms in the old Svelte Web client's Markdown preview) and V3 (old and new Web clients against old and
new Gateways) drove `apps/web`, which was deleted on 2026-12-10, together with the dedicated test-browser helper
they used. The old Android JVM App cells were retired with the M8 cutover. Both are described in
[historical records](../../docs/development/historical-records.md#removed-svelte-web-client).
