# 32 The app comes back quickly and tells the truth about the connection

Status: resolved

Blocked by: none

## 1. After the network returns the app waits up to 20 seconds

**Now.** Neither the network's return nor coming back to the foreground shortens the
back-off. `HintStream.retryNow` exists and nobody calls it.

**Evidence.** **reproduced**. Test:
[early-reconnect.patch](../repro/early-reconnect.patch), see the
[list](../repro/README.md).

**Want.** Both sockets try at once on either event, at most once a second.

**Done when.** The linked test passes for both sockets.

## 2. With the NixOS module every quiet connection is cut after 60 seconds

**Now.** nginx closes it. The banner opens, the composer is off for a second or two, ten
lists are read again, and a terminal does not return.

**Evidence.** **reported, reproduced twice**.

**Want.** The Gateway sends a ping within 30 s on every socket, and the module sets a
longer read limit. A break shorter than 3 s shows no banner.

**Done when.** The NixOS VM test keeps a socket open for 150 s; a Gateway test sees the
pings.

## 3. A connection that died silently looks connected

**Now.** Neither side got a close, and the app stays on old content.

**Evidence.** **reported, read only**.

**Want.** Without any frame for 45 s the app reconnects.

**Done when.** A test that swallows all frames.

## 4. Saved content is not used, or is overwritten, when a proxy answers for the Gateway

**Now.** A 502, 503 or 504, for example during an update, replaces saved lists by an
error page. Activity opened first after a break shows an error although a copy exists. A
sign-in page or captive portal that answers `200` empties the saved lists or shows
"Update the app". The saved list of hosts is deleted by one offline start. The status
does not say whether the network or the Gateway is missing.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Only an answer that is recognisably the Gateway's replaces saved content;
otherwise the copy stays, with the reason (P80).

**Done when.** A test for each of the five.

## 5. A 502 or 504 after a write counts as a clear refusal

**Now.** Settings and the retry of a first message say "failed", although the Gateway
may have done it; the user does it twice.

**Evidence.** mixed: **reported, seen once**; **reported, read only**. Already right in
pot chats.

**Want.** "Not sure it arrived" with a status check, as in chats.

**Done when.** Tests for settings writes and the retry.

## 6. One Keystore error costs the pairing or stops the app

**Now.** A single read error at a cold start leaves "Reconnecting" for good. A single
write error during token rotation is not repeated, and the pairing is lost after five
minutes. `UnrecoverableKeyException`, which Android also gives while the service is down
for a moment, deletes a token that could still be read.

**Evidence.** mixed: **reported, seen once**; **reported, assumed**.

**Want.** Reads and writes are repeated with back-off, also when the app returns. The
token is deleted only after repeated failures over at least a minute and never on the
first.

**Done when.** Kotlin and Dart tests with failing stores.

## 7. Does a normal token rotation cut a new connection?

**Evidence.** **reported, read only**. Neither confirmed nor ruled out.

**Want.** A test shows it. If it does, the rotation closes only connections of the old
token after the new one works.

**Done when.** The test exists; its result is written in the comments.

## 8. An expired sign-in or a new Gateway version is noticed late

**Now.** An open Web page shows only "Reconnecting" after 401 or 426. The 426 page never
tries again. After a Gateway update or rollback the app keeps the old capabilities.

**Evidence.** **reported, read only**.

**Want.** The page says so at once, tries again each minute, and reads the capabilities
after each reconnect.

**Done when.** A test for each.

## 9. Answers that arrive after a page was closed raise errors

**Now.** In 12 places.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** They are ignored.

**Done when.** `flutter analyze` with the async-context rule on for these files, and a
test of one.

## Comments

1. Both sockets try at once when the network returns or the app comes back, at
   most once a second.
2. The Gateway pings every socket every 25 s and the NixOS module reads `/api/`
   for up to an hour. A break shorter than 3 s shows no banner. The VM test has a
   new phase that keeps a socket quiet for 150 s; it was not run.
3. A socket asked for with `keepalive=1` also gets a small message with each
   ping (`features.socketKeepalive`); without any frame for 45 s the app
   replaces it. A Gateway without the feature is left as before.
4. An answer that is not the Gateway's keeps the saved content. All five cases
   have a test.
5. A write answered 502, 503 or 504 by a proxy, or 504 by the Gateway, counts
   as "not sure it arrived". The Gateway's own 502 and 503 bodies stay as they
   were, including `node_offline`, whose message says the outcome may be unknown.
6. Keystore reads and writes are repeated with a back-off and when the app
   returns; a token is deleted only after failures over at least a minute. macOS
   is not repeated unasked, as the keychain may prompt.
7. In the usual order the rotation did not cut a new connection: the first use
   of the new token closes only the sockets registered before it. A second
   socket of the new token arriving at the same moment could be closed too; the
   test `a_socket_of_the_new_token_is_not_closed_by_the_first_use_of_it` showed
   it, and it is fixed.
8. A lost socket makes the app read the capabilities again, so an expired
   sign-in and a new API version are said at once; both pages ask again each
   minute. A sign-in that answers with a redirect cannot be told from a lost
   network in a browser and still shows "Reconnecting".
9. Not done: optional, and the twelve places were not identified.

Owner checks: the NixOS VM test; on a phone, airplane mode off and on; an app
and Gateway behind a real proxy across an update of the Gateway.
