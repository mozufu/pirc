# Antigravity in Work conversations

[User guides](README.md) · [All documentation](../README.md)

A Work conversation can run your own, installed Antigravity CLI (`agy`) on the node
of its folder, in place of pirc's agent. pirc starts the unmodified program through
its Agent Client Protocol server (`agy acp`). It does not ship it, install it or
update it, takes no part in its sign-in and never opens the file that holds it.

It has been tested against a stand-in program, not yet with a real Google account
([plan](../../plans/antigravity.md)).

## Before you switch it on

Your use is under Google's
[Antigravity Additional Terms](https://antigravity.google/terms), and its limits
apply. The app asks you to accept this before it switches Antigravity on:

> Google's terms permit this use, but some users report that their Antigravity access
> was suspended, possibly by mistake. Google's forum support cannot see the reason or
> speed up an appeal. Under the terms, a suspension affects Antigravity only, not your
> Google account.

The terms do not allow sharing or pooling an account: one node's sign-in serves one
person.

## What the node needs

- A Linux or macOS node with the
  [native sandbox](../deploy/sandbox-and-browser.md#antigravity-conversations).
- Antigravity CLI 1.6.4 or newer, as `agy` on the node's `PATH` or at
  `PIRC_ANTIGRAVITY_PATH` ([node configuration](../deploy/node.md#agent-process)).
  The node's account must be able to run it there: the sample systemd units and the
  NixOS module hide `/home`.
- A sign-in made with pirc's command, below.

On macOS, `agy` inside the sandbox accepts the certificates listed in
`/etc/ssl/cert.pem`, which comes with the system. If your network needs another list,
name it as `SSL_CERT_FILE` under `env` in the node's `config.json`.

## Signing in

pirc keeps a home folder for `agy` in the node's state directory
(`antigravity/home`, mode 0700), which only Antigravity conversations reach. Your own
`~/.gemini` and the system keyring are not used, so a sign-in you made for yourself
does not count. Sign in once per node, in a terminal of the node, as the account the
node runs as.

The app shows the command for each node that needs it, under the node's state. It
looks like this:

```sh
env PIRC_STATE_DIR=/var/lib/pirc-code/state PIRC_ANTIGRAVITY_PATH=/usr/local/bin/agy /usr/local/bin/pirc-node antigravity login
```

It starts Google's own `agy login --no-browser` with that home and with the keyring
closed, and passes your terminal through. Follow what it prints.

| The node runs as                       | Run the command                                                                |
| -------------------------------------- | ------------------------------------------------------------------------------ |
| your own account (a macOS launchd job) | in your terminal                                                               |
| a service account (systemd, NixOS)     | with `sudo -H -u <account>` in front (`pirc` for the NixOS module's node)      |
| in a container                         | inside it: `docker exec -it <container>` in front, as the container's own user |

The Docker Compose images run the chat node only, which runs no Work conversations.
On Linux the command needs bubblewrap, as the node does.

Two more commands take the same prefix. `antigravity status`, in place of
`antigravity login`, says whether the node is signed in; it asks Google.
`antigravity logout` removes the saved sign-in from the node; it does not revoke it
with Google.

## Switching it on

In the app, open Settings, then "Model providers and default model". Under
"Antigravity", switch on "Run Antigravity", read the notice, tick "I understand and
accept this risk" and turn it on. A paired device needs the grant that manages model
providers. If the notice changes in a later version, the switch turns off until you
accept the new one.

The app then lists each node with its state. A check runs `agy`, which contacts
Google and may renew the sign-in, so pirc never checks on a schedule: only when you
open this page, choose a folder for a new conversation, start one or press "Check
again". While an Antigravity conversation of the node is running, the node answers
with its last result.

To use it, start a new Work conversation in a folder whose node is ready, open the
model choice and pick "Its own default model" under "Antigravity".

Without the app, `PUT /api/antigravity` with
`{"enabled": true, "noticeVersion": 1}` switches it on, and a new conversation names
the model `antigravity/default`. `GET /api/antigravity/nodes/{nodeId}` answers the
node's state: `node_too_old`, `unsupported`, `not_installed`, `too_old`,
`not_signed_in`, `could_not_check` or `ready`. An app or a Gateway from before this
feature shows nothing of it.

## In a conversation

The conversation carries an "Antigravity" label where the model is chosen, and says
at its start that it runs your own Antigravity CLI on that node. Controls that do not
apply are not shown. Its panels are Files, Git, Terminal and Checkpoints.

- **Approvals** are pirc's cards. "Ask", the default, shows a card for each call
  Antigravity asks about. "Full access" allows them without a card, except those your
  node's `autoMode.deny` list matches. Either way an allowance is for that one call,
  and the folder's write lease is taken first. "Auto" is not offered.
- Antigravity can run commands, read and change files and search the web. pirc
  refuses its other tools when they ask, such as workflow scripts. Antigravity starts
  its own subagents, swarms and timers without asking; the commands they run and the
  files they change ask like its own.
- The model and thinking level are Antigravity's own defaults.
- A message sent during a run is queued and sent after it. Stop asks Antigravity to
  stop, then ends the process if it does not.
- A command still running when a turn ends is ended: nothing runs between messages.
- A later message resumes Antigravity's session. If it no longer has it, pirc asks
  before it starts a new one; pirc's history stays.
- Each turn ends with a note of its tokens. These requests do not pass through the
  Gateway, so they are not in pirc's usage and pirc's budgets do not apply.
- `AGENTS.md` at the root of the folder is sent with the first message of a session,
  marked as the repository's content.

### Project settings

Antigravity would load hooks, MCP servers and plugins from `.agents` (or `.agent`,
`_agents` or `_agent`) of the folder and of its parents without asking. pirc keeps it from doing so:

- on **macOS**, those folders are hidden inside the sandbox;
- on **Linux**, a folder that exists without such settings is hidden and read-only,
  and nothing is added to your project. A conversation does not start where such a
  folder has hooks, MCP configuration or plugins, and a run stops if they appear.
  Move them away, or use pirc's own agent in that folder;
- on both, a conversation does not start where one of those folders is a symbolic
  link.

### Not available

Model providers, fallbacks and thinking level, pots, schedules, delegated work, pirc's
subagents and teammates, `ptc`, the pirc browser and web tools, memory, handoff and
compaction, goals, todo, roles, pirc's hooks and skills, side questions, editing or
branching an earlier message, and the sandbox's extra domains and unsandboxed
commands.
