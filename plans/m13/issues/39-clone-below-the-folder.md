# 39 `git clone` into a folder below the workspace, on macOS

Status: ready-for-agent

Blocked by: none

Decision: the owner, 2027-01-02: look into it first. A change of what the sandbox protects
needs the owner's word.

## 1. A clone is refused

**Now.** On macOS the sandbox protects `.git/hooks` and `.git/config` of nested
repositories, also of one that does not exist yet, so `git clone` into a folder below the
workspace fails. `git init` in the workspace itself works.

**Evidence.** **read only** for projects, **reproduced** for standalone Work (ticket 11).

**Want.** First a note under `## Comments`: what exactly is refused, what the protection is
for, what Linux does in the same case, and the possible ways with what each gives up. Then a
proposal to the owner. Until then the agent says why the clone failed and what works instead.

**Done when.** The note and the proposal exist, and the agent's message has a test.
