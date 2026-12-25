# Antigravity in Work

Status: approved on 2026-12-25, in progress. Work conversations can be run by the
user's own Antigravity CLI (`agy`), as [Claude Code](claude-code.md) is. This page
says only what differs.

## Decisions

The owner decided on 2026-12-25:

- pirc starts the unmodified `agy` through `agy acp`, its Agent Client Protocol
  server, not through `agy -p`;
- it is off until the user turns it on, after accepting a notice that Google may
  suspend their Antigravity access;
- the sign-in is kept in a home folder of its own on the node (see
  [Sign-in](#sign-in)), and the system keyring stays closed to these conversations;
- Work only: not for pots, schedules or delegated work, as for Claude Code.

## Terms

Read on 2026-12-25. Neither page shows a date.

- [Additional Terms, section 6](https://antigravity.google/terms) permits "running the
  unmodified Antigravity harness through its supported interfaces". It names a
  third-party user interface over the Agent Client Protocol, use as a tool or subagent
  of another harness, and headless mode.
- It prohibits using Antigravity's credentials outside its own runtime, changing or
  bypassing the runtime, using it as a raw model proxy, and sharing or pooling an
  account.
- The [FAQ](https://antigravity.google/docs/faq) says the same. It does not mention
  servers.
- A violation may suspend Antigravity access, not the Google account.
- Users report suspensions with setups they describe as permitted. On 2026-12-15 a
  reply on [Google's forum](https://discuss.ai.google.dev/t/account-suspended-for-terms-of-service-violation-after-a-day-of-headless-agy-p-use-can-anyone-see-what-i-did-wrong/212134)
  called headless use permitted, and said that forum support cannot see the reason for
  a suspension or speed up an appeal.

What follows for pirc: it never reads, copies or sends the credential, never uses `agy`
as a model for its own agent, and one node's sign-in serves one person.

### The notice

Shown when the switch is turned on. The switch stays off until the user ticks "I
understand and accept this risk".

> Google's terms permit this use, but some users report that their Antigravity access
> was suspended, possibly by mistake. Google's forum support cannot see the reason or
> speed up an appeal. Under the terms, a suspension affects Antigravity only, not your
> Google account.

The Gateway keeps the notice's version with the switch. A changed notice asks again.

## What was measured

`agy` 1.6.4 on GitHub's Linux and macOS machines, without an account. Conversations
used an API key placeholder and a local stand-in for the model.

| Fact                                                                                                           | Evidence |
| -------------------------------------------------------------------------------------------------------------- | -------- |
| `agy acp` answers `initialize` inside bubblewrap; without a sign-in, `session/new` is refused with -32000      | Measured |
| A shell command sends `session/request_permission` with `allow` and `deny`, before it runs                     | Measured |
| "Deny" keeps the command from running; the turn ends                                                           | Measured |
| Models, thinking levels and modes come with `session/new`                                                      | Measured |
| Token use comes with each turn (`_meta.antigravity.turnUsage`)                                                 | Measured |
| A project's `.agents/hooks.json` runs without an approval                                                      | Measured |
| With another `HOME`, all its files go there                                                                    | Measured |
| On Linux without a keyring service, the sign-in is read from `.gemini/antigravity-cli/antigravity-oauth-token` | Measured |
| On macOS with the keychain closed by a sandbox, the sign-in is read from the same file                         | Measured |
| `agy login --status` contacts `oauth2.googleapis.com` to check a saved sign-in                                 | Measured |
| `loadSession` and resume are announced                                                                         | Measured |
| Sessions can be resumed after a restart                                                                        | Read     |

Not tested: anything with a real account, renewing a sign-in, which hosts a run needs,
its own subagents and background tasks, stopping during a shell command, resuming.

## Design

```text
runner  <-- pirc RPC (JSONL) -->  pirc-node antigravity  <-- ACP (stdio) -->  agy acp
```

The adapter takes the place of the one for Claude Code, in the same native sandbox, and
shares its session file, lease, approval cards and process handling. Approval cards come
from the protocol, so there is no permission server and no socket.

- Never `--dangerously-skip-permissions`. The mode is always `default`. "Full access"
  means that the adapter allows each request after the write lease and the deny list.
- `AGY_CLI_DISABLE_AUTO_UPDATE=true` and `--disable-telemetry`.
- The model and thinking level are chosen from what `session/new` offers.
- The repository's `AGENTS.md` is passed as appended instructions, fenced as repository
  content.
- Inside the sandbox an empty read-only folder covers the project's `.agents`, so its
  hooks, MCP servers and plugins do not load. Other places that load project settings
  must be found and covered before release.
- Tools that act outside what pirc shows (schedules, swarms, remote control) are denied.
  Whether each one asks first is not known and must be measured.
- An older node or Gateway behaves as for Claude Code.

### Sign-in

`agy` prefers the system keyring. Opening it to the sandbox would let the tools reach
other passwords. Instead:

- a home folder for `agy` in the node's state directory, mode 0700, which only
  Antigravity conversations can reach;
- the user signs in there once, in the node's terminal, with a command that the app
  shows. It starts Google's own `agy login --no-browser` with that home and with the
  keyring closed. pirc does not take part in the exchange;
- the user's own `~/.gemini` is neither read nor written.

The tools of a conversation run beside `agy` and can read this sign-in, as with Claude
Code. They can also write this home, so settings and hooks there are put back before
each start.

Both platforms use this. A Mac needs no opt-in of its own, because the keychain is never
opened.

### States

As for Claude Code: node too old, not installed, too old, not signed in, ready. One
more: "could not check", when Google cannot be reached.

## Steps

1. Protocol, adapter and tests with a stand-in program.
2. Sandbox: the home folder, the covered project settings and the hosts.
3. Gateway: the switch with the accepted notice, admission and a capability.
4. App: the switch, the notice, node states, the model picker and the conversation.
5. A trial by the owner with a real account.
