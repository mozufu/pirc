# 31 Removing a workspace frees its place

Status: resolved

Blocked by: none

Decision: the owner, 2026-12-30. Additive frames between Gateway and Node, announced by
the Node.

## 1. A removed workspace still counts

**Now.** Removing a workspace in the app only hides it. The Node keeps it and counts it
toward its limit of 200; only `pirc-node archive`, run while the Node is stopped, frees
the place.

**Evidence.** **read only**.

**Want.** Removing a workspace also archives it on the running Node, with the same rules
as `pirc-node archive`: a workspace with work under way is refused and the app says what
is still running, and pot, managed and recovery workspaces are not touched. The files of
the folder and the conversations stay. The confirmation says so. When the host is away,
the workspace is hidden at once, "Waiting for the host" is shown, and the host archives
it when it returns. With an older Node, removal only hides, as today.

**Done when.** Node tests for each refusal, for a repeated request and for a restart in
the middle; Gateway tests for an absent and an older host; a test that adds and removes
more than 200 workspaces one after another.

## 2. Bringing it back

**Want.** Adding the same folder again brings the archived workspace back with its ID,
conversations and settings, instead of an error or a second entry. When the Node is full
it says so and changes nothing. A workspace named in `PIRC_WORKSPACES` cannot be removed
in the app; the app names the setting.

**Done when.** A test for each; [node.md](../../../docs/deploy/node.md) describes removal
in the app beside the command.

## Comments

1. `POST /api/workspaces/:id/archive` on the Node applies the rules and the list of
   `pirc-node archive` while it runs. The Node looks and writes under one lock. An agent
   that only waits for a message is ended first. Recovery and managed workspaces answer
   `archived: false` and are only hidden, as before.
2. The Gateway keeps "Waiting for the host" in the `token` of `workspace_removals`, so
   there is no new database step. A host that returns is asked for everything that waits
   and for what was removed before this version; a busy one is asked again every 30 s.
   A removal made while the host was away and that the host refuses for good (a workspace
   of `PIRC_WORKSPACES`) is undone: the project is listed again.
3. A conversation in the trash of a removed project can still be removed for good.
4. A start no longer refuses an archive list because a crash left a run open in an
   archived workspace; the same start closes that run.
