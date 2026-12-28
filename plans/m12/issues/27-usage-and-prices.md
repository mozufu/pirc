# 27 Usage and prices are recorded correctly

Status: resolved

Blocked by: none

Decision: P84. A price can be entered for a model of the user's own endpoint.

## 1. Tokens read wrongly from providers

**Now.** An Anthropic endpoint without `piProvider` loses the input count of
`message_delta`. OpenAI Responses and ChatGPT count cache writes at the normal input
price. A Chat Completions endpoint that reports cache reads and writes has the writes
taken off the reads. One-hour cache writes use the five-minute price.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Each is counted by the provider's rule.

**Done when.** Table tests with recorded answers.

## 2. Models without their price

**Now.** The settings API refuses a price for a custom endpoint. Eight Claude models on
GitHub Copilot have no estimate because of their spelling. Usage of a provider removed
during a request has none either.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Settings has price fields (input, output, cache read, cache write, US$ for a
million tokens). The names are matched. A request keeps the price it began with.

**Done when.** API and widget tests; a table test of the eight names.

## 3. The ledger never records which chain a cost belongs to

**Evidence.** **reported, reproduced**.

**Want.** `causal_root` is written for each pot request.

**Done when.** A test reads the cost of one chain.

## 4. "Today" on the usage page is the Gateway's day

**Now.** When device and Gateway have different dates, today's use, the streak and the
month can be wrong.

**Evidence.** **reported, reproduced**.

**Want.** The app sends its time zone.

**Done when.** A test with a device a day ahead and one a day behind.

## 5. Usage details are kept for ever

**Now.** `plans/usage.md` promises 400 days of details and daily totals after that.

**Evidence.** **reported, read only**.

**Want.** As planned: totals for each day, details removed after 400 days.

**Done when.** A test with rows of 500 days; the totals stay the same.

## 6. The connection test costs a request nobody records

**Evidence.** **reported, read only**.

**Want.** It is recorded as "Connection test".

**Done when.** A test.

## 7. Small defects seen while reading the model code

**Now.** "1 models" in English. A base URL without a scheme answers 500. Providers from
`models.json` can have an output limit equal to the window. Discovery stops at 1,000
models without a word. `open.bigmodel.cn` is not recognised as Z.ai.

**Want.** Correct plural; a refusal that names the field; an output limit below the
window; a note when more exist; the host is recognised.

**Done when.** One test for each.

## Comments

1. Cached tokens are counted by each provider's rule. A one-hour cache write is
   priced at twice the input price, and a write with no price of its own as input.
   The recorded answers are in `crates/pirc-llm/tests/usage.rs`.
2. A request keeps the price it began with, the Claude names on GitHub Copilot are
   matched to the catalog, and a price can be entered for a model in both provider
   dialogs (capability `providerModelPrices`). A blank cache read price means the
   input price; a blank cache write price is charged as input.
3. `causal_root` is written for each pot request.
4. The app sends the device's offset (capability `usageZoneOffset`). One offset is
   used for the whole range, so in a zone with daylight saving a row near midnight
   in the other half of the year can fall on the neighbouring day. The totals on a
   pot's page stay on the Gateway's days, as before.
5. Schema step 1144 adds `usage_events.requests`. Once an hour the rows of days
   older than 400 are replaced by one row of totals for each day, user, actor,
   purpose, provider, model, plan and price kind. The removed rows' time, session,
   node, chain, price revision and outcome are not kept. Old days are the Gateway
   zone's days. The 400 days are not a setting.
6. The connection test is recorded with the purpose `connection_test`. No screen
   lists purposes, so it shows only in the totals.
7. All five are done. An address with more models than were read is marked `more`
   by discovery. A `models.json` output limit that is not below the window becomes
   32000 or a quarter of the window, whichever is less.

Owner checks: compare a real provider's bill with a day of usage (cache writes in
particular), and try the price dialog on a phone.
