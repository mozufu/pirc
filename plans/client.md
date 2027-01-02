# Client (Flutter, Android and Web)

[Open work](README.md) · [Roadmap M5–M12](roadmap.md#m5-client-foundation) · Design: [handoff](../docs/design/README.md), [rules](../docs/design/design-rules.md), [tokens](../docs/design/tokens.json)

One Flutter codebase replaces the Svelte web app (`apps/web`) and the current Flutter
UI (`apps/android/lib/live`). The native rendering engine (`apps/android/lib/rendering`)
is kept and extracted. This document records the architecture; facts about the
current code come from the 2026-11-24 inventories and cite paths so they can be
re-checked.

## Layout

```
pubspec.yaml                 Dart pub workspace (Dart ≥ 3.6)
apps/app/                    the Flutter application (android/, web/, macos/, lib/)
packages/pirc_client/        API models, transport, timeline reducer, repositories
packages/pirc_ui/            design tokens, theme, shared components, adaptive scaffold
packages/pirc_render/        chat content: Markdown, code, math, tables, images, HTML (static and forms), Mermaid
packages/pirc_render_document/  fetched documents and the script runtime (Android only; tier 3 lives here)
```

The new app's Android application ID and macOS bundle ID are `org.mozufu.pirc`
(owner decision, 2026-11-26; M5 built it as `dev.pirc.mobile`). The old app is
`dev.pirc.mobile.preview`, so the two install side by side: a user of the old app
pairs the new one again and then uninstalls the old one by hand (P5, M8).

## Transport

**Decision (P17):** networking moves to Dart; Kotlin keeps only what needs Android.
Reasons:

- **Speed.** Today every request and event crosses the method channel twice as
  serialized maps, and Kotlin re-emits the whole reduced session snapshot to Dart up
  to every 32 ms (`GatewayRuntime.kt` `startSessionWatch`). With the reducer in Dart,
  events are applied in place and only changed widgets rebuild.
- **Resources.** The costly part on a phone is background work. Push receipt and the
  quick-reply overlay keep running in Kotlin without starting the Flutter engine, so
  moving foreground networking to Dart does not add background cost.
- **One implementation.** The Web and desktop builds need a Dart transport anyway;
  reconnect, cursors, command identities and the reducer are kept correct once
  instead of three times (TypeScript, Kotlin, Dart). Embedded Tailscale (0.11.1) then
  has one place to plug in a proxy.
- **Escape hatch.** HTTP goes through the `package:http` `Client` interface. If
  measurements show `dart:io`'s HTTP/1.1 client is a bottleneck on Android, swap in an
  OkHttp- or Cronet-backed `Client` (`ok_http`, `cronet_http`) without touching callers.

`pirc_client` defines a `Transport` with two adapters. The macOS desktop build uses
the Android (`dart:io`) adapter with a device token kept in the macOS login
keychain; it pairs like a phone.

| Concern                 | Android adapter                                                                                       | Web adapter                                                                      |
| ----------------------- | ----------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------- |
| Identity                | `Authorization: Bearer <device token>`; token read from the Keystore through a small platform channel | Forward-auth cookie, same origin (`credentials: include`)                        |
| State-changing requests | `X-Pirc-Request: 1` on every non-GET                                                                  | Same                                                                             |
| HTTP                    | `package:http` over `dart:io` `HttpClient` (redirects off, so credentials never cross origins)        | `package:http` `BrowserClient` with credentials                                  |
| WebSocket               | `dart:io` `WebSocket` with headers                                                                    | Browser `WebSocket` (cookies and `Origin` sent automatically; no custom headers) |
| Proxy                   | `HttpClient.findProxy` → loopback proxy when embedded Tailscale is on (0.11.1)                        | n/a                                                                              |
| Local storage           | Files and `shared_preferences`; drafts and first-send journal in app storage                          | IndexedDB / `localStorage`                                                       |

Shared logic in `pirc_client`:

- Event stream `/api/events` with cursor resume and the existing backoff
  (`min(20 s, 750 ms·2^n) + jitter`), early retry on connectivity regained or page
  visible, fatal close codes 4400/4401/4403/4404.
- The `/api/hints` socket reconnects after any close code with the same backoff (the
  backoff restarts only after a socket stayed open for 10 s); only 4401 and a refused
  401/426 upgrade stop it. The connection indicator says Connected only while it is open,
  and a missing connection is told only after 5 seconds when the app opens and after 3 in use.
- The timeline reducer, ported from `apps/android/android/.../core/timeline/*.kt` and
  `apps/web/src/lib/state.ts`/`pi-messages.ts`, tested against `fixtures/timeline/`.
- Commands with client-generated IDs, uncertain-outcome markers, and the rule that an
  accepted request is never re-sent through another path.
- Control lease heartbeat (10 s visible, 15 s hidden) tied to visibility.
- Error mapping (`request_shape_required`, `client_upgrade_required`, 401 → pair again).

**What stays in Kotlin** (`apps/app/android`): Keystore credential store, UnifiedPush
service, notifications and their actions, the quick-reply overlay service, the QR
scanner, file/save pickers, share, clipboard images, drag-and-drop, the
`JavaScriptSandbox` script host, Canvas text fonts, media playback, AVIF decoding.

**Background client**: push receipt and the quick-reply overlay run without the Flutter
engine. They keep a slim Kotlin client (OkHttp from one factory, the same proxy as
Dart). To avoid keeping a second reducer, the Gateway gains compact endpoints for
them (M8): the current state of one interaction (question, choices, epoch, expiry,
control holder) and of one scheduled run. Besides answers and schedule decisions, the
client sends one more request: the overlay's send takes the control lease
(`…/control/acquire` with `force`) when another device holds it.

**Management grants** move into Dart memory with the token. The earlier rule of keeping
them only in Kotlin added no real boundary inside one process.

## State

- Riverpod (`flutter_riverpod`), no code generation. Repositories in `pirc_client`
  expose streams; providers adapt them per screen. No controller over ~500 lines; the
  current `LiveController` (`apps/android/lib/live/gateway.dart`, 2,074 lines) is not
  ported as a unit.
- Every screen handles loading, empty, offline, failed, expired, read-only and retry
  (design rules).
- Layout changes keep the current conversation, scroll position, draft and right-pane
  content (design decision).
- **Startup and switching speed** (N3): measured first, then built (P80). The app times
  the first chat list, the first conversation's messages and the work list from the
  process start (cold) and from returning to the foreground (warm), by source (saved or
  from the Gateway); the numbers are in Settings → About and the debug log
  (`pirc.startup`), in memory only, with no request. The cached first paint below is
  done; paged history, incremental sync and on-demand panel loading stay later,
  separate decisions.

## Cached first paint and the app shell

Owner decision P80. Done on branch `startup-cache`.

- **Store.** `lib/src/cache/snapshot_store.dart`: JSON saved per (Gateway, account,
  request key), hand-written (no database package: the keys are few and the values are
  already JSON, so a package would add size and a version risk on three platforms for
  no query we need). Backends: files in the app cache directory on Android and macOS
  (written to a temporary file and renamed), IndexedDB on the Web, memory (shared
  computer, tests). Bounded: 20 MB in total, 4 MB per entry, the least recently used go
  first, a group (the threads, the activity feeds, the calendar ranges) keeps its newest
  N. Versioned: a marker of the format and the app version is stored with the data and
  everything is dropped on a mismatch, so an app update starts clean. Failing storage
  never reaches a screen: a read finds nothing, a write is lost.
- **What is saved.** The chat and group list, the pot directory with appearance and
  avatar images, the newest 50 messages of the 20 conversations opened last, the work
  list (sessions, workspaces, pot works, pending approvals), the activity feeds (the
  six last filters), the calendar range on screen (the month grid holds about two
  weeks either side of today; six ranges) and the capabilities. No full history.
  Answers are recorded and replayed at the transport level (`RecordingTransport`,
  `ReplayTransport`), so every existing parser reads a saved list as it reads the
  Gateway's and no model needs a `toJson`. Hints and refreshes that read a list again
  also save the answer.
- **Paint and update.** The identity (Gateway and account) is kept in the preferences
  so a start can read its saved answers before the first connection. The connection
  frame no longer blocks the screens while it connects when saved answers exist; a
  list shows the saved answer, then the Gateway's replaces it in place (scroll position
  and drafts stay, the router tree is never replaced).
- **Stale rules.** Saved answers are display-only. The connection status says why and
  from when in words ("No internet connection" or "Not connected to the Gateway",
  "· showing 10:42", "Updating…"); the chat list header and the drawer use the same
  wording. The sheets and forms read their item again and the Gateway checks versions,
  so no action runs from a saved answer. Gated while the list is a saved answer, with
  the reason "Waiting for the latest state": a pending model approval or effect
  approval in the Work list, and an approval, budget request or effect approval row in
  an Activity feed; and, while a conversation shows its saved page (until the
  Gateway's page arrives), its model approval, effect approval, budget request,
  handover and loop-guard cards, in pots and groups alike. A reply cannot be stopped
  while not connected. The saved answers of
  an account are deleted on sign-out, unpair, a refused token, a changed Gateway and an
  account switch.
- **Offline send.** No queue. The conversation composers stay open offline; a send
  that cannot reach the Gateway keeps the draft and shows "Not sent" with Retry and the
  reason: "No internet connection" when the device reports no network (connectivity_plus
  on Android and macOS, `navigator.onLine` on the Web), else "Not connected to the
  Gateway". The report only chooses the words; Retry is never held back by it.
- **Web.** Saved answers are kept in IndexedDB by default. The sign-in page and
  Settings → Account offer "This is a shared computer, do not keep data on this
  device": saved answers, Work drafts and the first-send journal then live in memory
  only, what the browser already held is deleted and the identity is not remembered.
  A Web sign-out or account switch also deletes saved drafts and the first-send
  journal. Native builds always keep.
- **Service worker.** `apps/app/web/sw.js` is a template; `tool/generate_web_sw.py`
  (run by `tool/build_web.sh`, so CI, the release and `nix/web.nix` all get it) lists
  the build's static files, derives a build id from their bytes and the worker, and
  writes `build/web/sw.js`. Scope: the whole app (the file is at the root). It stores
  54 files in the cache `pirc-shell-<id>` when it installs (the page, the bootstrap,
  the app, the two CanvasKit builds browsers use, `assets/`, `icons/`; about 30 MB
  uncompressed) and the 143 font slices the first time they are asked for. It answers
  only a `GET` of this origin for such a file, from the cache, and a page navigation:
  network first for three seconds, then the cached page; a redirect or an error page is
  never stored. A file is stored, at install or later, only when it is no page and its
  bytes are those this build has (the worker holds a hash of every listed file); what
  cannot be stored is still answered from the network. It never sees `/api/`, `/node/`, the auth endpoint, sockets, other
  origins or range requests, and caches no API answer. A new build installs next to
  the old and never takes over by itself (no `clients.claim`, and `skipWaiting` only
  on a message): it waits until the old build's pages are closed or until the user
  presses **Reload** (`lib/src/updates/web_reload.dart`: the update banner, About and
  the "too old" page). Reload checks for the new worker, waits until it has its files
  (up to 6 minutes, with progress on the button), sends the message and reloads once
  the worker has activated; a failed download, a time limit, no network or a worker
  that does not take over is said beside the button, which tries again. With no worker
  or none waiting it reloads at once. Activation deletes the old build's cache: other
  open tabs keep the code they have loaded, and an image, font or shader they ask for
  later comes from the new build (or the network, for a file the new build no longer
  lists). Headers: `sw.js`
  is in the nginx module's no-validators, `no-cache` entry-file group, like
  `index.html`; the page's CSP already has `worker-src 'self'`. Without the generated
  ids (`flutter run`) the worker unregisters itself. Registered by
  `web/flutter_bootstrap.js` after the first frame. Tested by `scripts/test/web-sw.test.ts`
  (the worker in a small stand-in scope: install, redirect refusal, what it never
  touches, navigation, cache cleanup) and `test/web_shell_test.dart`, and in a real
  browser by `scripts/e2e/web-bundle.mjs` (the worker installs, the app opens with the
  network off with what it saved, no `/api/` answer is in Cache Storage, one Reload
  starts a newly deployed build, and a delivered push is shown and its click routed).
- **Measured** (Chrome 1000 x 700, headless, a real Gateway with 12 pots of 55
  messages; ms from the start of `main`; "300 ms" is a delay of 300 ms per request in
  front of the Gateway and the static server):

| Time to first                       | Before (ms) | After, 3rd visit (ms) | Source                                                 |
| ----------------------------------- | ----------- | --------------------- | ------------------------------------------------------ |
| chat list, no delay                 | 484-606     | 556-636               | fresh (answers beat the saved read)                    |
| conversation messages, no delay     | 1023-1513   | 1080-1294             | fresh                                                  |
| work list, no delay                 | 949-971     | 1032-1095             | fresh                                                  |
| chat list, 300 ms delay             | 2361-2902   | 816-1003              | saved, Gateway's follows at 1.25-1.35 s                |
| conversation messages, 300 ms delay | 3488-3522   | 1425                  | saved, Gateway's follows at 1.96 s                     |
| work list, 300 ms delay             | 2844-3382   | 1390-1488             | Gateway's (a faster shell; the saved read did not win) |

Reading it. On a fast link the Gateway answers before a saved read finishes, so
nothing changes (the worker adds about 50-100 ms of cache lookups to a start: within the
noise of the run, not a gain). On a slow link the saved answer and the cached shell
(service worker, from the third visit: the first visit has no cache, the second installs
the worker, the third is the first to be controlled) cut the first chat list from about
2.4-2.9 s to about 0.9 s and the first conversation from about 3.5 s to about 1.4 s, and
the Gateway's answer replaces it about 0.4-0.5 s later. The runs before the third are
the cold ones (no saved answer or no controlling worker) and show no gain. Method: the
app's `pirc.startup` marks read through a Chrome DevTools driver against a real
Gateway and node (not a stub); a proxy in front adds the delay per request; each run
starts a new page in the same profile. The Web
numbers are headless Chrome on one laptop, so read the ratios, not the milliseconds.

**Native cold starts (`996afbde`).** Each cell lists median milliseconds for
the chat list, conversation and Work list, in that order, over five launches
per case. Online requests each had 300 ms of added latency. The clock starts
in `main` and ends at the content's post-frame callback, not screen presentation.
The isolated app used persistent snapshots, a local Gateway and node, and
a test-only initial route for the conversation. Offline means the fixture
proxy was unavailable.

| Platform             | Empty, fresh     | Saved, first    | Saved, fresh     | Offline, saved  |
| -------------------- | ---------------- | --------------- | ---------------- | --------------- |
| macOS 15.7.7 profile | 727 / 1029 / 716 | 83 / 90 / 80    | 715 / 1022 / 723 | 81 / 68 / 51    |
| macOS 15.7.7 release | 729 / 1029 / 723 | 86 / 91 / 81    | 727 / 1006 / 725 | 87 / 83 / 82    |
| Android 17 profile   | 746 / 1047 / 759 | 126 / 123 / 120 | 744 / 1035 / 747 | 134 / 140 / 120 |

Without added latency the Gateway sometimes beat the disk read. Offline
launches showed saved content only. The macOS fixture used an isolated login
keychain entry, the kind of keychain the macOS app uses (M11 step 11). Raw results
are outside Git in `startup/evidence/macos-996afbde/` and
`startup/evidence/android-996afbde-d/measurement/`. The Xiaomi 24122RKC7G
used an isolated profile APK and a loopback proxy via USB. With no added
latency, saved content appeared before the fresh response in three of five
chat list launches, all five conversations and four of five Work lists.

## Rendering

The engine stays native on Android (N1). Tiers:

| Tier       | Scope                                                                                                                                                                                                     | Commitment                                                 |
| ---------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------- |
| 1 mainline | Markdown, code blocks (highlight, copy, scroll), tables, images and attachments, KaTeX-subset math, selection and copy, streaming without reflow, long conversations, keyboard and IME, common HTML forms | Regression tests, performance budget, defects are bugs     |
| 2 maintain | Mermaid (implemented diagram types), static HTML layout, SVG as image, fragment links, less common form controls                                                                                          | Keep and fix regressions; no expansion                     |
| 3 frozen   | Script runtime and DOM APIs, document cookies and storage, script resource lifecycle, advanced dialogs, Chromium pixel parity                                                                             | No expansion; safety, crash and isolation fixes still made |

Extraction (M5.2), from the inventory of `apps/android/lib/rendering`:

1. Break the import cycle: `native_html.dart`, `native_markdown.dart` and the
   background files import `live/` (`document_navigation_state`, `html_media`,
   `remote_content_gate`, `html_file_picker`, `document_object_urls`,
   `document_background_image`). Replace these with interfaces in a `RenderHost`
   passed down the tree: image loader, media factory, file picker, remote-content
   policy, link and form-submission handlers, document scope.
2. Inject localization (82 files call the app's `tr()`) and theme (7 files use
   `PircColors`) through a delegate and a `ThemeExtension`.
3. Split `native_html.dart` (6,895 lines) so the chat path no longer compiles in script
   hooks, Canvas, computed-style export and dialog top-layer code; those move to
   `pirc_render_document` with the `live/document_*` files (~13.5k lines) and their
   Kotlin counterparts.
4. Replace `dart:io` uses (`native_raster_images.dart`, `document_cache_policy.dart`)
   and the 64-bit `ByteData` accessors in `mermaid/mindmap_cose.dart` so the package
   compiles for Web.
5. Pin `flutter_math_fork` (42 imports of its internals) and record why.

**Web** (P15, P75): `pirc_render` (tiers 1 and 2) runs on Web. The app shows
message HTML statically and does not run its scripts. The Canvas-text
WebAssembly and the script runtime bundle are not shipped to Web.

The frame (`DocumentFrameView`, `apps/app/lib/src/document_frame.dart`; M11 step 5) is
built and tested, and nothing in the app opens it.

- It is the static page `web/sandbox.html`, sent with headers of its own
  (`sandbox allow-scripts; frame-ancestors 'self'` and `Connection-Allowlist: ()`,
  [reverse proxy](../docs/deploy/reverse-proxy.md#the-frame-for-agent-html)). A frame
  made of the app's markup would keep the app's policy and run no script. The app's
  page may frame that one address (`frame-src`, added by `flutter_bootstrap.js`), so a
  document cannot move its frame elsewhere.
- The frame never gets network. The page's policy stops what a document would load.
  Connection hints, prerendering and WebRTC are outside such a policy, so the page
  takes a document only when the browser shows that `Connection-Allowlist` holds
  its requests and WebRTC back: Chromium 157 or newer (measured with 152 to 159).
  Other browsers say that the document is not shown.
- The page takes one document, once. Only its height comes back, which the app clamps
  and applies at most ten times a second.
- The document is laid out in standards mode and keeps its own colours, on white in
  both themes. While something of the app lies over the frame, the frame takes no
  pointer and no focus. Tab goes into the document and out of it again.

**Addresses in message content** (P34). Content never makes the app ask for
anything by itself. A remote image placeholder shows the alternative text
when present and the address (shortened if long); inline `data:` images
display. In a chat HTML shows as text and an image as its description and
address, so nothing there loads even by a tap. A tap on a link shows its whole
address first, and only **Open** there hands it to the browser
([M13 ticket 35](m13/issues/35-open-links.md)); only `http` and `https` addresses that
are not the Gateway's own can be opened. Message forms can validate input but cannot
submit it. The renderer draws supported Mermaid blocks
with Flutter; unsupported input can fall back to source. A complete `svg` block,
or an `<svg>` on lines of its own, is a still picture, on paper only where it could
not be read on the theme; scripts, embedded pictures and every address outside the
document are taken out before it is drawn, and one over 256 KiB stays text. In a
chat pictures and diagrams stand between the texts as if they had been sent, several
together as an album. A tap opens them on the whole screen, where the source can be
shown.

- Web: the app shares its origin with the Gateway, so an address is read as the
  browser's URL parser reads it. It may be used only if it is a whole `http(s)`
  address that means the same without the page to resolve it, carries no credentials
  and does not name the page's own host and port (`publicContentAddress`). A tap or
  key on the placeholder opens such an address in a new tab with
  `noopener,noreferrer`; the page itself never loads it (the CSP allows images and
  media of its own origin and inline data only). Anything else says that it cannot
  be opened. The image provider refuses the same addresses, so no other path loads
  one.
- Web offers the first permitted remote audio or video address in a new
  tab. On macOS the media placeholder says it cannot play here and has no
  action. On both native platforms a tap loads a remote image through the
  checked fetcher.
- Android's audio and video placeholder shows a prompt and, for a remote
  source, its host, not the full address. A tap loads supported media for
  playback in the app. Remote media is fetched without credentials.
- No code of the app puts a document or markup into the page (no frame, `srcdoc`,
  `document.write` or `innerHTML`); `apps/app/test/web_guard_test.dart` checks the
  app and its packages, and the sandboxed frame's one file is its only exception.

**Desktop** (P14, P34): macOS uses `pirc_render` for tiers 1 and 2. Like Android
today, pirc 0.11.0 opens no script document on macOS: script-bearing HTML is shown
statically, its scripts not run, with a note that it holds scripts. When script
documents get an entry point on every platform, macOS shows them in a `WKWebView` with
a non-persistent data store, no script message handlers (no bridge to the app, no app
credentials), an opaque origin (no base URL), every network load blocked by a
`WKContentRuleList` unless the user activates remote content, navigation and new
windows refused, and no file access: the desktop counterpart of the Web iframe.
Desktop has no background push; notifications are shown while the app runs
(macOS: while its window is not in front; roadmap M11 step 12).

## Embedded Tailscale

Planned as the last ticket of [0.11.1](v0.11.1/spec.md) (P81).

Android first (P16). The deployment is reachable only inside the tailnet (Gateway,
nginx and Authelia), on the official Tailscale service.

- **Two Android build variants**, both shipped for every release:
  - `standard`: no Tailscale code; reaches the Gateway through the device's network
    (system Tailscale app, LAN or VPN). Smaller, and the default for development.
  - `tailscale`: the same app plus the embedded node described below.

  They are Gradle product flavors (`flutter build apk --flavor standard|tailscale`)
  with the Dart side selected by `--dart-define=PIRC_TAILSCALE=true|false`; the
  `standard` flavor must not link the native library. They share the application ID
  base but install side by side (`org.mozufu.pirc` and `org.mozufu.pirc.tailscale`),
  so both can be tested on one device; pairing and data are per install. Release
  artifacts are named `pirc-<version>-standard.apk` and `pirc-<version>-tailscale.apk`.
  CI builds both variants. Desktop and Web have only the standard build for now.

- The `tailscale` flavor links a userspace tailnet node (`tsnet` through libtailscale
  or a gomobile binding). It does not use Android's `VpnService`, so it works while the
  system Tailscale app is off and does not take the device's single VPN slot.
- The node exposes a loopback HTTP CONNECT proxy. The Dart `HttpClient` (via
  `findProxy`) and the Kotlin background client (OkHttp `proxy`) both use it; nothing
  else in the app needs to change.
- Sign-in: the app starts the node, shows Tailscale's login URL in an in-app browser
  tab, and stores the node state (its keys) in app-private storage encrypted with a
  Keystore key. The phone becomes its own device in the tailnet; tailnet ACLs apply.
- Background: the node runs while the app process runs. Push still arrives through
  UnifiedPush (outside the tailnet); handling a push that needs the Gateway starts the
  node first, with a timeout, before the background client calls it.
- Spike questions: binary size, battery use with the node idle, start-up time from a
  push, behavior when both the system Tailscale and the embedded node are on.

## Web build (M11)

The packaging part of this section was done ahead of the M11 cutover (2026-12), so
that the release archives and the Nix package ship a Web bundle the Gateway accepts.
M11 did the rest and was closed on 2026-12-26.

- **Done.** CanvasKit and fonts are self-hosted (`--no-web-resources-cdn`, font
  fallback base URL `fonts/`). The app bundles no fonts of its own, so the engine's
  fallback fonts are mirrored in `apps/app/web/fonts`: Roboto, Noto Sans, Noto Sans
  TC, Noto Color Emoji, Noto Sans Symbols and Math, plus the minimal slices of Noto
  Sans HK, SC and KR that CanvasKit requests for the drawer mark and Settings labels
  (143 WOFF2 slices, 5.7 MB, OFL licence file, SHA-256 list, `tool/mirror_web_fonts.py`).
  Other scripts and most Japanese, Korean, Simplified Chinese and Hong Kong Han glyphs
  draw as empty boxes; add slices or families to the mirror if needed. First load in
  Chrome: about 20 MB uncompressed (`main.dart.js` 10 MB, CanvasKit 5.8 MB, icon and
  math fonts 4 MB); the whole bundle is 56 MB, 37 MB of it unused `canvaskit/`
  variants that a later pass can prune. `apps/app/tool/build_web.sh` is the single
  build command.
- **Done.** Web Traditional Chinese font loading stays lazy: English loads only the
  three label slices when the Traditional Chinese language row appears, and other
  glyphs stay lazy. Starting the Chinese UI loads the 25 UI slices first; exact
  browser languages `zh-TW` and `zh-Hant` leave the remaining 80 slices to
  CanvasKit's on-demand same-origin fallback requests. Every other browser language
  (including `zh-Hant-TW`, `zh-HK`, `zh-Hans` and `en-US` with the app switched to
  Chinese) paces the remaining slices one at a time through quiet browser idle
  windows, pausing for pointers, scrolling, route transitions and hidden tabs,
  stopping when Chinese is deselected and resuming later; loaded slices stay cached.
  Reloading with saved Chinese loads the 25 UI slices first and follows the same
  browser-language rule (lazy only for exact `zh-TW`/`zh-Hant`, paced otherwise); an
  English reload loads no CJK slices until the language row or a glyph needs them.
- **Done.** CSP: the old policy plus `'wasm-unsafe-eval'` in `script-src`, with
  `base-uri 'self'` (Flutter's `<base>`), in `apps/app/web/index.html`; no inline
  scripts (`web/flutter_bootstrap.js` is the external bootstrap configuration);
  `test/web_shell_test.dart` guards both. Checked in Chrome: boots with no violation
  and no request to another host. `frame-ancestors` and the other headers stay in the
  web server (nginx module, deploy docs).
- **Done.** Service worker: Flutter's generated one stays disabled; the app's own
  `sw.js` keeps the app shell (see "Cached first paint and the app shell") and
  handles Web Push (next bullet).
- **Done.** Web Push in the worker (M11). A push shows the Gateway's title and
  body, or their Traditional Chinese wording once the page has told the worker that
  the app is in Chinese; an answer elsewhere closes the question's notification; a
  push about the session on screen is not shown. A click opens the hash route that
  the Android app would open (`fixtures/push-targets/targets.json`), in an open
  window if there is one. The worker does not see hash routes, so it asks the focused
  window which page it shows. It keeps the language and the IDs of answered
  questions in a cache of its own (`pirc-push-v1`: 500 answers, two days), never
  message text. A push with nothing to show, with no window visible and no
  notification on screen, shows a silent one that closes itself, so that the browser
  does not put up its own. WebKit counts every push that shows nothing and ends the
  subscription after three ([Apple](https://developer.apple.com/documentation/usernotifications/sending-web-push-notifications-in-web-apps-and-browsers)),
  so there the worker shows that notification for each such push, whatever windows
  are open.
- **Done.** The frame for agent HTML (see Rendering). `web/sandbox.html` is in the
  bundle and not among the service worker's files: the worker leaves it to the
  network, because it must always come with the server's headers.
- **Done.** Web Push in the app (M11): Settings → Notifications on the Web turns it on
  and off for this browser, with the categories, quiet hours and summary time of its
  target and Send test. What it shows comes from the browser and the Gateway
  together: the permission, the subscription the browser holds, the VAPID key it was
  made with and the Gateway's list. It ends on sign-out, when another account is
  signed in and when "This is a shared computer" is chosen. A new endpoint is sent to
  the Gateway when the app is next open: the worker does not handle
  `pushsubscriptionchange`, because it does not know who is signed in.
- **Done.** nginx: `Cache-Control: no-cache` for every file (Flutter's output has no
  content-hashed names, so there is no long-cache class), and no validators for
  `index.html`, `flutter_bootstrap.js`, `flutter.js`, `version.json`, `manifest.json`
  and `sw.js`, because files in the Nix store share one modification time.
- **Done.** Packaging: the release archives and `nix/web.nix`
  (`flutter344.buildFlutterApplication`) ship the Flutter Web build; the Client
  workflow builds it with the same script.
- Web-only features: the management approval screen (`/?nativeManagement=<id>`) and
  the pairing v2 approval screen (`/?pair=<id>`), both query parameters of the page
  address; on Settings → Devices, "Pair a phone" (the QR of the Gateway address for
  pairing v2, the only way to pair since M11 step 17); PWA install, held to no orientation; the update
  prompt. Links from notifications and inside the app are `#/` router locations
  (`open=`, `side=`, …); the old Web client's query keys (`/?session=`) are not
  kept, and `/` with an unknown query opens the start tab.
- Development: a same-origin dev proxy to the Gateway with WebSockets; the dev origin
  goes in the allowlists.

## Design system and layouts

- **Required for every screen and change (P72)**: follow the [UI acceptance rules](app-ui-consistency.md#ui-gate)
  and [F plan](app-ui-f.md), including when the design shows only part of a flow.
  Reuse a styled pirc component or extend the design system first. Never ship stock
  framework styling. Open each menu, dropdown, picker and nested overlay in tests;
  checking the closed field or the global theme alone is insufficient.
- Tokens from `docs/design/tokens.json` (C, D and E): colors (primary #4B6BA6, ink send
  button, avatar colors, working-status color), type scale, radii, shadows, sizes.
  F adds motion and pot geometry in stage 0 of the linked plan.
- One separation per surface: raised = shadow, grouped = fill, hairlines only in lists
  and tables. Dark mode by lightness steps. Lucide line icons. Touch targets ≥ 44–48.
- Layouts by available width (design decisions):

| Width    | Structure                                                                                    |
| -------- | -------------------------------------------------------------------------------------------- |
| ≥ 1200   | Rail 72, list 340, content (conversation max 760, settings max 720), optional right pane 400 |
| 900–1199 | Rail 76, list 320, content; right-pane content replaces the middle                           |
| 600–899  | Rail 76, one pane; opening an item replaces the list; info slides in from the right at 440   |
| < 600    | One screen and a bottom tab bar (56)                                                         |

- The drawer (☰) slides over a stationary page. Tab badges are yellow and do not move the icons.

## Inherited from the Flutter 0.5 prototype

The prototype (`apps/mobile`) and its handoff (`pirc-mobile-handoff`) are no longer kept in
the repository. What the client takes over from them:

- Quick-reply overlay above other apps; buttons disabled until state is confirmed;
  answered elsewhere, expired, offline, no-control and unknown-outcome states.
- Rich notifications with up to three preselected answers that open the app, re-fetch
  state and only then show the preselection; nothing is sent from the notification.
- Notification settings: categories, lock screen, do-not-disturb, per-workspace mute.
- `pirc-artifact` result blocks with explicit version switching that keeps each
  version's reading position (C 3A).

## Testing

- Default suite per package: fast, no device, no Node, no macOS-only fonts. Tags:
  `tier3`, `node` (needs the JS runtime in Node), `fonts` (needs Arial/Menlo),
  `device` (integration tests). `dart_test.yaml` declares them.
- Safety regressions (credential attachment, opaque origins, remote-content gating,
  content containment, request shapes) are in the default suite regardless of tier.
- Old Flutter tests are deleted with the code they test; renderer tests move with the
  renderer and are tagged.
- Visual checks: golden screenshots at phone, tablet portrait and landscape, and
  desktop widths, light and dark, compared with `docs/design/screenshots/`.
