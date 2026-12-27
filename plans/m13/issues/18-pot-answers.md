# 18 Pots answer like an assistant, in the user's language

Status: ready-for-agent

Blocked by: 01

Decision: P93. One additive schema step: the length setting of a pot and the reply
language of the account.

## 1. Answers are too long

**Now.** `crates/pirc-config/src/modes/pot.md` says nothing about length, and the text
of `message_send` keeps a pot from sending several messages.

**Want.** The prompt asks for short answers in the way of a chat: first the result, no
headings for a few sentences, several messages rather than many paragraphs, and a file
for long material. A pot can send any number of messages in a round; they arrive as it
writes them. Each pot has "Short" (default), "Normal", "Detailed" (簡短／一般／詳細).

**Done when.** Prompt tests; a Gateway test with three messages in one round, in order,
with one notification for the round. A trial with a real model on ten fixed questions;
the lengths go into the comments.

**Owner checks.** The tone.

## 2. Answers come in another language

**Now.** The app's language never reaches the prompt. A "question language" exists for
questions only (`agent_preferences.rs`).

**Want.** One setting "Reply language" (回覆語言) for pots and Work, following the app by
default, which replaces the question language. The pot uses another language when the
user writes in it or asks for it.

**Done when.** Tests for the default, a set language and the change of the setting; the
old value is carried over.
