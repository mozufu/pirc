# 24 Notifications for each chat

Status: ready-for-agent

Blocked by: [m12 34](../../m12/issues/34-notification-registration.md)

Decision: P95 (changes `docs/architecture/security-decisions.md`, "What leaves pirc",
which this ticket rewrites, and the defaults of M8). One additive schema step for a
chat's level and mute.

## 1. Answers of pots wait for a summary at 18:00

**Now.** They belong to "Done", whose default is the daily summary
(`push/preferences.rs`). Messages a pot sends by itself (`message_send`) send no
notification at all.

**Want.** A category "Messages", at once by default. It covers answers and messages a
pot sends by itself. Several from one pot are joined; the chat that is open shows none;
reading on one device removes it on the others.

**Done when.** Gateway tests for each source, joining and removal; quiet hours apply.

## 2. Levels for each chat

**Want.** "All messages", "Only when I am mentioned", "None". Direct chats start with
the first, groups with the second. Pots can mention the user (`@` and the user's name).
None leaves the unread count only.

**Done when.** Tests for the three levels in both kinds of chat.

## 3. A menu on the rows of the Chat list

**Now.** Rows only open.

**Want.** Long press or right click: Mute (1 hour, 8 hours, until I turn it on),
notification level, mark as read, pause, settings, new group with this pot, delete
(trash). Muted chats show a sign. Things that need the user still notify while muted,
but not at "None"; the menu says so.

**Done when.** Widget tests on phone and desktop; goldens of the open menu in both
themes and languages.

## 4. Notifications show what was written

**Want.** Title: the pot or group, made by pirc. Text: the first lines as plain text, no
links to tap, marked as from the pot. A switch in Settings → Notifications hides the
text; then "New message" is shown. An approval never shows secrets or the full command.

**Done when.** Tests of the payload with the switch on and off, with Markdown, links and
a very long text. The lock screen setting is respected.
