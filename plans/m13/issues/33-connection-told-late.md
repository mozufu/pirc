# 33 The app does not speak of a connection that is still being made

Status: resolved

Blocked by: none

Asked for by the owner on 2027-01-02.

## 1. Opening the app shows "Reconnecting…" or "Not connected" at once

**Now.** The banner, the line under "Chat", the drawer, the message boxes and the first loading
page each tell the state of the connection as soon as it is not there. Only the banner waits, for
3 seconds, and only after a connection was lost.

**Want.** One place decides what is told. After the app starts or comes back to the front it says
nothing for 5 seconds, and nothing at all when it connects meanwhile. In use a lost connection is
told after 3 seconds, everywhere. What a button may do still follows the real state at once.

**Done when.** Widget tests for a slow start, a first try that fails, a Gateway that stays away, the
return to the app and a short break.

## Comments

- 2027-01-02: 5 seconds, because a start connects within about a second
  ([measured](../../client.md)) and two more tries fit into the time.
- A new connection that blocks the screens while the app is in use is still told at once.
