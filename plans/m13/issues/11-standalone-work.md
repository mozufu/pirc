# 11 Work without a project

Status: resolved

Blocked by: 10, [m12 05](../../m12/issues/05-first-message.md)

Decision: P90. Schema: one additive step on the Gateway and one on the Node.

## 1. A conversation needs a project

**Want.** "+" on the Work page opens a new standalone Work at once. Nothing is created
before the first message; leaving an empty page leaves nothing. The agent names it. "+"
inside a project makes one of that project. The list has "Standalone" above the
projects.

**Done when.** Conformance test from "+" to the first answer; leaving without a message
creates neither rows nor folders.

## 2. Its own folder

**Want.** Each has `~/pirc/work/<date>-<short id>/`. The place can be changed for each
host in Settings and applies to new ones. It counts as one workspace of the Node, so the
limit of 100 is not touched. pirc's own files are not in it.

**Done when.** Node tests for the place, a full disk and a folder removed by hand (the
conversation says so and does not create it again silently).

## 3. It sees only its folder

**Now.** Today the sandbox can read almost everything except credentials.

**Want.** In standalone Work, reads outside its folder are refused, except system
programs and libraries, common tool folders (listed in the document) and temporary
folders. Work in a project stays as it is. The conversation shows "Only its own folder"
and leads to adding one.

**Done when.** Sandbox tests on Linux and macOS: the home folder and another Work are
not readable; `git`, `python3`, `node` and `cargo` run. The list is in
`docs/deploy/sandbox-and-browser.md`.

**Owner checks.** One day of normal use; tools that miss something are added to the
list.

## Out of scope

- Private Work, moving a standalone Work into a project and several main folders:
  0.11.1.

## Comments

- No step on the Gateway's database was needed: a conversation without a project is in
  the one workspace `standalone-work` of its node. The node has schema 2106, with the
  folder of each conversation and the place for new ones.
- "+" on the Work page opens it on the host of the newest standalone Work, when that is
  connected, else on the first host that has it. Once shown, the host changes only when
  the user changes it.
- A host with 200 projects offers standalone Work only after one is archived: the
  connection to the Gateway carries at most 200 workspaces.
- The folder stays when the conversation is deleted. [13](13-trash.md) asks about it.
- A conversation in it has no checkpoints, cannot switch host and cannot move into a
  project. Scheduled tasks and the places a pot may work in do not offer it; pots are
  ticket 22.
- The sandbox keeps an empty, write-protected `.pirc` in the folder.
- On macOS `git clone` into a folder below the workspace is refused, as in projects: the
  sandbox protects `.git/hooks` and `.git/config` of nested repositories. `git init` in
  the folder itself works.
