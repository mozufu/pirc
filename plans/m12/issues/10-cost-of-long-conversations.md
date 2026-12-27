# 10 Long conversations stay cheap to read and extend

Status: needs-info

Blocked by: 07

Counts of bytes read and requests are the measure, not wall time.

## 1. Each appended record reads the whole transcript back twice

**Now.** One append reads the file back on the agent's and on the Node's side.

**Evidence.** **reported, read only**. Test:
[append-read-back.patch](../repro/append-read-back.patch), see the
[list](../repro/README.md).

**Want.** An append reads only what it needs to verify its own end.

**Done when.** The linked test passes (Linux).

## 2. Opening a conversation reads and parses the whole record, twice after a change

**Evidence.** **reported, reproduced**.

**Want.** One read for each change; the unused second pass is gone.

**Done when.** A test counts reads for an open with a live agent and one without.

## 3. The agent copies the whole conversation seven times for each model call

**Now.** Messages that a compaction already removed from the request are copied too.

**Evidence.** **reported, reproduced**.

**Want.** One copy of what is sent.

**Done when.** A test or bench counts clones for a conversation of 2,000 messages.

## 4. Running command output is sent in full every 100 ms

**Now.** Each progress update carries the whole output window (up to 204,800
characters), about 1.8 MB/s to every open device, while the final result is 51 KB.

**Evidence.** **reported, reproduced**.

**Want.** Updates carry only the new part, or a bounded tail for a client that does not
announce the capability.

**Done when.** A test with 10 s of output measures bytes on the wire below twice the
output. Older clients keep working (P71).

## 5. Many conversations or a slow uplink keep a Node offline

**Now.** On reconnect the Gateway writes once to disk for each conversation before it
reads the Node's next answer. With a 1 Mbit/s uplink, opening a 5 MB conversation cuts
the Node although data is moving.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Registration writes in one transaction, and the link's limit counts from the
last bytes.

**Done when.** Tests count the writes for 500 conversations and pass 5 MB at 1 Mbit/s.

## 6. Each refresh of the memory prompt costs a round trip

**Evidence.** **reported, read only**. The refresh itself is intended ([observational
memory](../../../docs/architecture/observational-memory.md)).

**Want.** Fewer or cheaper requests with the same freshness.

**Done when.** A test shows the same content after a change and fewer requests without
one.

## 7. Idle conversations each keep an agent running

**Now.** Each idle conversation keeps four processes and about 6 MiB, with no limit.

**Evidence.** **reported, read only**.

**Want.** An agent idle for 30 minutes ends and starts again with the next message. A
running terminal, background command or browser keeps it.

**Done when.** A fake-clock test for both cases.

## Comments

All problems but 6 are done. The ticket waits for an answer on 6.

1. The agent and the Node keep the digest of what they last saw and read back the
   end of the record. A file changed underneath is read again, and a line that is
   missing after a write is reported.
2. The branch, the history and the next agent's settings come from one read, kept
   until the record changes.
3. A model call copies what it sends once; messages behind a compaction are not
   copied.
4. A command's update carries the end of the output (8,192 characters) and, apart
   from it, what is new. A device that connects with `outputAppends=1` (the
   `outputAppends` capability) gets the new part; others get the end. With an older
   Node the update is as it was.
5. A registration moves every conversation on in one write. A large snapshot goes
   in parts of 128 KiB, and the Gateway's limits count from the last frame or part.
6. **Not done.** A refresh at each model turn is what lets a changed or withdrawn
   memory take effect at once, and the agent cannot know that nothing changed
   without asking. Fewer requests need the Gateway to tell Nodes when memory
   changes: a new message on the Node link, and a cache of memory on the Node that
   must be dropped on every change that can withdraw it. Question for the owner:
   is that wanted, or are the requests accepted as they are?
7. An agent that has done nothing for 30 minutes ends, and the next message starts
   it again. Besides the cases named above it is kept for a subagent, an active
   goal, a waiting question or approval, a network host allowed for the session,
   and a teammate that has not stopped, idle ones included, because a team does not
   come back with a new process. Claude Code and Antigravity conversations are not
   ended. While no agent runs, the live panels of the conversation are empty.

Owner checks:

- a long running command on a phone, with the app and with an older app;
- open a large conversation on a slow uplink;
- send a message to a conversation left alone for more than 30 minutes.
