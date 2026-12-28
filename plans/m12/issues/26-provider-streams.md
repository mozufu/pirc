# 26 Provider errors are recognised and conversations stay usable

Status: resolved

Blocked by: none

Decision: P89. A stream that ends without its end signal keeps its text and is marked as
interrupted.

## 1. "Too long" and "overloaded" are not recognised for several providers

**Now.** The sentences of llama.cpp, GitHub Copilot, Groq, xAI and Kimi for a request
that is too long give only "Model provider request failed."; nothing is compacted and
every later message fails. An overload reported in the middle of a stream does not lead
to a retry or a fallback.

**Evidence.** mixed: **reported, reproduced twice**; **reported, read only**. The
sentences come from public sources; no real provider was called.

**Want.** They are treated like the others: compact and go on; retry, then fall back.
Unknown refusals show the provider's code and a shortened, filtered reason.

**Done when.** Table tests with each sentence.

## 2. A cut answer counts as complete

**Now.** Five of six routes show half an answer as finished when the end event is
missing. A `200` that is not an event stream gives an empty answer, and the connection
test passes.

**Evidence.** **reported, reproduced**.

**Want.** Text stays, marked "Interrupted", with Try again. A `200` that is not a stream
is an error, in the connection test too. A provider entry can state that its server
never sends an end event.

**Done when.** A test for each route.

## 3. An empty answer breaks the conversation on `openai-chat`

**Now.** After an answer without text each request holds an assistant message with
`content: null`, which strict servers refuse.

**Evidence.** **read**.

**Want.** Such a message is left out or sent as an empty text.

**Done when.** A route test.

## 4. After a change of model a request has two items with the same ID

**Evidence.** **reproduced**. Test:
[duplicate-item-ids.patch](../repro/duplicate-item-ids.patch), see the
[list](../repro/README.md).

**Want.** IDs are unique in each request.

**Done when.** The linked test passes, and a case for the official ChatGPT route.

## 5. The cache key is too long for OpenAI

**Now.** `prompt_cache_key` holds the node, session and provider names as JSON; OpenAI
accepts 64 characters. The connection test with an OpenAI key always fails.

**Evidence.** **reported, seen once**. Already right on the new ChatGPT route.

**Want.** A short hash of the same parts.

**Done when.** A test for the length and for its stability.

## 6. A model saved without `reasoning` loses its thinking levels

**Now.** Leaving the field out is stored as `false`, although the catalog knows better.

**Evidence.** **reported, read only**.

**Want.** Left out means the catalog's value; `false` stays `false`.

**Done when.** A test for left out, `true` and `false`.

## 7. A tool result larger than the window ends the run

**Evidence.** **reported, read only**.

**Want.** The result is shortened with a note, and the run goes on.

**Done when.** A test.

## 8. Titles of invisible characters

**Now.** A title of control characters only is saved and never replaced.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** They are removed; an empty title is asked for again.

**Done when.** A test.

## 9. One wrong role file hides the reason for all roles

**Now.** A subagent call says that only `general` exists, and `/recap` only fails.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The message names the file and its error. The other roles work.

**Done when.** A test with one broken file.

## 10. Tool descriptions the model never gets

**Now.** `recall`, `history_read` and `history_search` use fixed sentences instead of
their files under `crates/pirc-agent/prompts/tools`.

**Evidence.** **reported, read only**.

**Want.** The files are used, and the two history tools describe their difference.

**Done when.** A test compares the sent description with the file.

## Comments

All ten are done. No real provider was called.

1. The sentences are recognised on the Gateway and in the agent; the ones for a
   request that is too long come from public sources. A refusal pirc does not
   know shows the provider's code and a filtered reason.
2. Each route marks a cut answer as interrupted. The app shows **Try again**
   under the latest such reply in a work conversation; it sends those words as
   a new message, so the partial work stays in context. A provider entry can say
   that its server sends no end signal (`noEndEvent`, announced as
   `features.providerNoEndEvent`).
3. An answer without text or calls is left out of the request.
4. Item IDs are unique in each request.
5. The cache key is `pirc-` and 32 hex digits of the hash of the same parts. A
   session's first request after the update misses the cache once.
6. Left out means the catalog's value.
7. When a request does not fit, the largest tool results are shortened in that
   request only. The session keeps them whole.
8. Control and format characters are removed from a title.
9. A broken role file stays listed under its name with its path and error, and
   asking for it fails with them. The other roles work.
10. The three descriptions come from their files, and the two history files now
    say how they differ.

Owner checks: with a real provider, an OpenAI connection test, and a reply cut
by stopping the server in the middle.
