# Claude Code in Work conversations

[User guides](README.md) · [All documentation](../README.md)

A Work conversation can run your own, installed Claude Code on the node of its
folder, in place of pirc's agent. pirc does not ship Claude Code, install it, update
it or sign in for you, and it never reads or stores the sign-in. Your use of it is
under your own terms with Anthropic, and its limits apply.

This works on Linux nodes. A macOS node reads as "not supported yet".

## What the node needs

- The [native sandbox](../deploy/sandbox-and-browser.md#claude-code-conversations)
  with bubblewrap.
- Claude Code 2.1.354 or newer, as `claude` on the node's `PATH` or at
  `PIRC_CLAUDE_CODE_PATH` ([node configuration](../deploy/node.md#agent-process)).
- A sign-in that the node's account has: run `claude` in a terminal on the node as
  that account and sign in there. A key or token in the node's environment
  (`ANTHROPIC_API_KEY`, `CLAUDE_CODE_OAUTH_TOKEN`) works too, and the conversation
  says when it uses one.

`GET /api/claude-code/nodes/{nodeId}` answers the node's state: `node_too_old`,
`unsupported`, `not_installed`, `too_old`, `not_signed_in` or `ready`.

## Switching it on

"Run Claude Code" is off until the owner switches it on for the Gateway
(`PUT /api/claude-code` with `{"enabled": true}`; a paired device needs the grant
that manages model providers). A new conversation can then use the model
`claude-code/default` in a folder whose node is ready. The choice stays for the
whole conversation.

## In a conversation

- **Approvals** are pirc's cards. "Ask", the default, shows a card for every call
  Claude Code asks about; it runs some read-only commands without asking, inside the
  sandbox. "Full access" allows them without a card, except those your node's
  `autoMode.deny` list matches. "Auto" is not offered.
- Its questions appear as pirc's question cards.
- A message sent during a run is queued and sent after it. Steering is not offered.
- Stop asks Claude Code to stop, then ends the process if it does not.
- A later message resumes Claude Code's own session. If Claude Code no longer has
  it, pirc asks before it starts a new one; pirc's history stays.
- Each turn ends with a note of its tokens and Claude Code's own cost estimate. These
  requests do not pass through the Gateway, so they are not in pirc's usage and pirc's
  budgets do not apply.
- `AGENTS.md` and `CLAUDE.md` at the root of the folder are given to it as the
  repository's content. Its user, project and local settings, hooks and MCP servers
  are not loaded.

Not available in these conversations: model providers, fallbacks and thinking level,
pots, schedules, delegated work, pirc's subagents and teammates, `ptc`, the pirc
browser and web tools, memory, handoff and compaction (Claude Code does its own),
goals, todo, roles, pirc's hooks and skills, side questions, editing or branching an
earlier message, and the sandbox's extra domains and unsandboxed commands.
