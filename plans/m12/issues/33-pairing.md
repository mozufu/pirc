# 33 Pairing survives a proxy error and a lost answer

Status: resolved

Blocked by: none

## 1. One 502, 503 or 504 ends an open pairing request

**Now.** Seen while reading the state or sending the code; `429` is already treated as
temporary.

**Evidence.** **reported, reproduced twice**.

**Want.** These are temporary too, until the request's own expiry (5 minutes).

**Done when.** Tests with each code in both steps.

## 2. A lost answer to the right code says "Too many wrong codes"

**Now.** The Gateway has already made the device, which nobody can use. A state read
still on its way can also end the pairing and drop the token just received.

**Evidence.** **reported, reproduced**.

**Want.** The same request, code and device key get the same token again for a minute.
The app ignores state answers once the code was sent.

**Done when.** A test loses the answer and presses again: paired, one device in the
list. This changes only the Gateway's answer to a repeat.

## 3. A comment describes the removed way of pairing

**Want.** `_save` in `pairing_v2.dart` no longer refers to it.

**Done when.** `git grep` finds no mention.

## Comments

1. A 502, 503 or 504 on a state read or on the code leaves the request open, with
   or without a body of the Gateway's own. The Gateway's request lasts 10
   minutes, not the 5 written above; that was not changed.
2. The same request, verifier and code within a minute of the claim get the same
   token and no second device; the Gateway keeps neither the token nor the
   verifier for it. A removed device gets nothing back, and wrong codes count
   with those sent before the claim. The app ignores state reads that a sent
   code overtook.
3. The comment describes the present way only.

Owner checks: pair a phone through the real proxy.
