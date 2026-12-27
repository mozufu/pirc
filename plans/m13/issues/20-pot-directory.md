# 20 Pots find and reach each other

Status: ready-for-agent

Blocked by: none

Decision: P97.

## 1. A pot cannot write to another by name

**Now.** `message_send.toPot` takes an ID only, and no tool, prompt or wake names any
pot's ID.

**Evidence.** Read on `327fdb9fb`; reported by the owner.

**Want.** A read tool lists the pots this pot may write to: name, work description,
state. `toPot` accepts a name. Two with the same name are returned as a choice, and the
pot asks the user which one. Refusals say why (not allowed, paused, unknown).

**Done when.** Tests for a name, a double name, a pot that does not accept messages and
one that is paused.

## 2. Messages between pots are invisible to the user

**Now.** They can be found in Activity only.

**Want.** In both pots' chats with the user a small line says "Sent a message to X"
(傳了訊息給 X) or "Got a message from X". A tap opens that conversation as the pot sees it.
Several in a row are joined with a count. It is not a message: no unread mark, no
notification.

**Done when.** Gateway and widget tests; a golden.
