# 12 Adding a host folder during a conversation

Status: resolved

Blocked by: 11

Decision: P90.

## 1. Access is given by typing a path under a configured root

**Now.** Grants work only below `PIRC_GRANT_ROOTS`, empty by default, and each change
stops the agent.

**Want.** In the conversation's environment page and through the agent's request, a
folder can be added with the chooser: read-only unless "May write" is chosen; it can be
removed at any time. Without `PIRC_GRANT_ROOTS` the home folder is allowed, except what
the chooser never shows. The change applies from the next message; a running command
keeps what it had, and the page says so.

**Done when.** Node tests for adding, writing, removing and a refused folder. An agent
can ask, only the user can agree.

## Comments

- "No access" and its removal stop what runs at once, as before. Only what opens a folder
  or takes it back waits for the next message.
- The agent is started anew with the next message when its folders changed. While it has
  background tasks it is kept, and the change waits for them. Hosts that were approved
  for the session stay approved.
- Without `PIRC_GRANT_ROOTS` the home folder itself cannot be given, nor a folder that
  holds a private one; the folders in it can. With it, folders come only from there, as
  before.
- The node asks the question, with the path as it resolved it. Pots, their work and chats
  are refused without a card.
- An older node offers what it did before.
