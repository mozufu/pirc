# 13 Budgets hold money back correctly and say which limit was reached

Status: resolved

Blocked by: 11

Decisions: P84. Each pot uses its own allowance at the moment of each request. A causal
root no longer keeps a copy of the remaining allowance taken when it was made; the
shared depth and loop limits of P8 stay. An approved increase works at once. Without
enough allowance a message waits and the user is told; it is not dropped.

## 1. The root's copy of the allowance refuses work that is affordable

**Now.** An approved increase does not help the work that asked for it. A message sent
while the pot answers starts with the allowance minus the whole reservation of the
running request. In a group every member uses the host's allowance. Work opened by a pot
stays tied to the first chain and stops for good when that is used up.

**Evidence.** mixed: **reproduced**; **reported, reproduced**; **reported, read only**.
Test: [budget-increase.patch](../repro/budget-increase.patch), see the
[list](../repro/README.md).

**Want.** Admission looks at the pot's and the account's remaining allowance now.

**Done when.** The linked test passes. Tests for the message during an answer, a message
to five members with separate allowances, and work resumed the next day.

## 2. Messages are refused and dropped when the rest does not cover one request

**Now.** With some allowance left, but less than one request may cost, wakes are taken,
refused and dropped. A pot with a low limit never answers its first message. After a
change to a subscription model messages still wait for the next month.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The message waits. The chat says so once, with the choices: raise the limit,
choose another model, take it back. A change of model or limit wakes what waits.

**Done when.** Tests for a low limit, a raise and a change to a subscription model.

## 3. Models without a price count as costing nothing

**Now.** With only a money limit, a model without price data is never stopped. A router
model whose catalog price is 0 is recorded as US$0, and the usage page shows 0.

**Evidence.** mixed: **reported, reproduced**; **reported, seen once**; **reported, read
only**.

**Want.** Such a model can be used. The usage page says "No price known". The token
limit applies, and a pot with only a money limit gets a notice once and a default token
limit. A price can be entered in Settings ("Usage and prices are recorded correctly").

**Done when.** Gateway tests for unknown against zero cost, a widget test for the text.

## 4. An answer without usage counts as nothing

**Now.** When the endpoint reports no usage, neither the money nor the token count
moves, and the ledger cannot tell 0 from unknown.

**Evidence.** **reported, reproduced**.

**Want.** The request is counted with an estimate from its size and marked as estimated.

**Done when.** A test with a silent endpoint sees the token limit reached.

## 5. A conversation with pictures is refused as "allowance used up"

**Now.** Image data is reserved by its encoded size. After about 0.8 MB of pictures
every message is refused although US$0.13 was spent.

**Evidence.** **reported, read only**.

**Want.** Pictures are reserved at the provider's image rule, or a fixed upper bound for
each.

**Done when.** A test with 2 MB of pictures is admitted.

## 6. The warning at 80% never reaches the pot

**Now.** The notice travels with the next request, but at 80% the rest no longer covers
one.

**Evidence.** **reported, read only**.

**Want.** The warning comes early enough to be sent, and the user gets one notification.

**Done when.** A test with the default model and limit sees the notice in a request.

## 7. Every refusal says "this month's allowance is used up"

**Now.** The text is the same for the pot's, the chain's and the account's limit.
`remainingMicros` of a model approval is always null, so the app says there is no money
limit.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The text names the limit and what is left, in both languages.

**Done when.** Tests for the three limits and for the field.

## 8. Reservations around their edges

**Now.** An answer that comes after its reservation expired is counted twice. A request
running over midnight belongs to neither window. A Gateway stop between two writes keeps
a reservation for good. `budget_status` does not show what the chain has left.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** Each request counts once, in the window it began; open reservations are
settled on start.

**Done when.** One test for each.

## Comments

Done:

1. A causal root no longer keeps a copy of the allowance; admission looks at the pot's
   and the account's remaining allowance at the moment of each request. The root's
   budget columns stay and hold zero. The linked patch's driver showed the fix in two
   runs and was not committed.
2. A request refused for allowance puts its wake back in the queue. The chat says so
   once, the message shows it waits and can be taken back, and a raised limit, another
   model or a new window wakes it.
3. A catalog price of zero is unknown; an owner's own zero is free. The usage page names
   the models without a price, and a pot with only a money limit gets a daily limit of
   5,000,000 tokens (owner, 2026-12-30) and a notice, once. A backend without an API key is treated as free.
4. An answer without usage is recorded with an estimate and marked (schema 1143).
5. A picture is reserved by a fixed bound, not by its encoded size.
6. The warning also fires once half a limit is used and the rest does not cover two
   requests like the last one. The user gets one notice and one push.
7. The notice and the failure text name the limit and what is left, in both languages.
   A model approval carries `remainingMicros`.

Not done:

8. Optional; skipped.

For the owner to check:

- The waiting line, the two usage-page notes and the new notices have golden images
  (`budget_*.png`) and have not been looked at on a device.
