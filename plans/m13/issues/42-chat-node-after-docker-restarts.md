# 42 The chat node comes back after Docker restarts

Status: ready-for-agent

Blocked by: none

Decision: the owner, 2027-01-02: look into it first.

## 1. Once it did not come back

**Now.** The Compose test restarts the Docker daemon. In one run (53275985007, first
attempt) the daemon stopped about 0.2 s after the chat container had started. Afterwards
nothing answered for the time the test waits: "cannot join network namespace of a non
running container", with the `net` container exited. The next attempt passed.

**Evidence.** **not reproduced** yet.

**Want.** Find out whether `net`, `gateway` and `chat` can stay stopped after a restart of
the daemon or the host, by repeating the restart at different moments in CI. If they can,
the install comes back by itself. If only the test can meet it, the test waits for a settled
state first.

**Done when.** The comments say which of the two it is, and many restarts in a row pass.
