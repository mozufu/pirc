# 12 Status texts, editing messages, tidying up

Status: ready-for-agent

Blocked by: [m13 04](../../m13/issues/04-reply-status.md)

Decision: P103.

## 1. A pot says what it is doing

**Want.** At most 30 characters, sent together with a tool call, never with a request of
its own. It stands beside the dots and in the list, and goes with the end of the reply.
It is not in notifications and is marked as the pot's words. One switch.

**Done when.** Tests for length, line breaks, the end of a reply and a restart.

## 2. Editing a sent message in Work

**Now.** The Gateway and the Node can do it; the app has no button.

**Want.** "Edit" opens the text and starts a new branch from there. The old one stays
and can be chosen again. Files are not brought back; the page says so and leads to the
checkpoints.

**Done when.** Widget and conformance tests for two branches and for control lost in the
middle.

## 3. Offering to tidy a project

**Want.** A switch for each project, off by default. After finished work the leading pot
gives a list of files it thinks are not needed, each with a reason. The user ticks them.
They move to a folder for removal and go after 7 days; until then "Bring back". Files
not made by an agent start without a tick. Nothing is ever deleted by the pot itself.

**Done when.** Tests that nothing outside the list moves, and for a file changed since.
