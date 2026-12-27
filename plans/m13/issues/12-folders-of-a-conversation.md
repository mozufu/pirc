# 12 Adding a host folder during a conversation

Status: ready-for-agent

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
