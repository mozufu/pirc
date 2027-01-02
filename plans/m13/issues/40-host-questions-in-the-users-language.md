# 40 The questions of a host are in the user's language

Status: ready-for-agent

Blocked by: none

Decision: the owner, 2027-01-02. P101: texts of the Gateway are shown in the app's language.

## 1. Some approvals are English in a Chinese app

**Now.** "Allow network access?", the question for a command outside the sandbox, and
reasons such as "deletes an entire workspace root" are shown as the Node wrote them.

**Evidence.** **read only**.

**Want.** The app, its notifications on every platform and the quick reply window show these
questions, their reasons and their choices in the app's language. The command, the path and
the address in them stay as they are. An unknown text is shown as it came.

**Done when.** A test that lists every fixed text of the Node's and the agent's questions
and fails when one has no translation; goldens of the cards in both languages.
