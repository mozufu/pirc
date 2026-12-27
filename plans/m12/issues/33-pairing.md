# 33 Pairing survives a proxy error and a lost answer

Status: ready-for-agent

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
