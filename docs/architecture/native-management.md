# Native management authorization

Paired apps use a device credential. Provider and device management additionally
require a short-lived grant approved by the same owner in the authenticated web
UI. Ordinary pairing never grants these management capabilities.

The Rust gateway implementation is `crates/pirc-gateway/src/management.rs` and
its authorization checks remain subject to the trusted proxy and allowed-Origin
rules. Android holds the temporary grant in memory and sends it only to matching
same-origin management routes. Pending requests expire after five minutes;
grants expire after fifteen minutes. Revoking or expiring the primary device
credential also prevents grant use.

## API contract

- `POST /api/native-management/requests`: authenticated paired device; SHA-256
  verifier challenge, explicit capability list (`providers`, `devices:read`,
  `devices:revoke`, `devices:pair`) and optional
  `replace`. Replacement revokes only that device's prior request/grant and still
  requires fresh browser approval. Creation is rate limited and storage bounded.
- `GET /api/native-management/requests/:id`: original device or same browser
  owner; only named device, capabilities, status and epoch-millisecond times.
  With `devices:pair` it also returns `pairing` (`idleDays`, `maxDays`): the
  approval screen states that the grant can add a long-lived device and shows
  that lifetime. Each capability has its own confirmation text.
- `POST .../:id/approve` and `POST .../:id/deny`: same-owner browser only, with
  the existing allowed-Origin and trusted-proxy checks.
- `POST .../:id/claim`: original device plus verifier, once; native transport
  consumes the secret without returning it to Flutter. Raw grants are not stored
  server-side; their hashes are indexed until revocation/expiry.
- `DELETE .../:id`: same-owner browser or original device cancels/revokes.
- `X-Pirc-Management` is sent beside a live paired bearer only to the granted
  management route family. Gateway checks the exact supported route and method.
  Provider access includes provider CRUD/default/discovery/test and subscription
  authorization; `devices:read` lists devices (`GET /api/devices`),
  `devices:pair` creates a pairing (`POST /api/devices`) and `devices:revoke`
  revokes one (`DELETE /api/devices/:id`); none implies another. Neither substitutes for
  normal device authentication or proxy identity.
- A grant may be **bound** to one stored object (`binding`: `kind` `update_plan`
  or `export_selection`, the object's `digest`, and a plain-text `summary`
  written by the Gateway from that object; never from client text). Only a
  Gateway feature that holds the object opens such a request (for an update plan,
  `POST /api/updates/plan/approval`, which reads the plan from the updater, and
  `POST /api/updates/plan/consent` spends it), so no request body can carry a
  binding, and the capabilities of a bound grant (`updates:apply`,
  `exports:create`) are refused in an ordinary request. The approval screen shows
  the summary as plain text (hidden and direction characters as escapes). The
  requesting device claims it once and must send the `digest` it saw in the claim
  (`409` if it differs, `400` if missing; an ordinary request refuses a digest).
  The claimed grant opens no management route; it is spent once by the Gateway
  feature that holds the object, which names the object's kind and digest: a
  different object is `409` and leaves the grant unused, an expired, revoked or
  spent grant is `403`, and a spent request reads `used`. Expiry and device
  revocation work as for any grant.
- Android uses monotonic remaining lifetime, clears access immediately on local
  revoke/pairing changes, and attempts old-account remote cleanup independently.
  Offline cleanup cannot promise server confirmation; the UI says so and server
  expiry remains authoritative. Process/gateway restarts and removed terminal
  request records support explicit reapproval; no grant is silently recreated.
- System browser consent is an authentication boundary. All App settings/content
  remain Flutter; no browser cookies, proxy secrets or credential extraction.

The browser and Gateway must be updated alongside the App for this feature.
Actual cloud-provider subscription login requires the relevant external account
and is not established by the isolated consent/CRUD acceptance.
