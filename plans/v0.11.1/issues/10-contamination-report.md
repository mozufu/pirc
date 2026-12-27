# 10 Looking into a pot that may have been misled

Status: ready-for-agent

Blocked by: 01

Decision: P103.

## 1. Nobody can say what a misled pot touched

**Now.** Activity, wakes, messages, works, memory and approvals hold the way from pot to
pot. Who read a file or a note is not recorded, and `file_read` is never written.

**Want.** From this version on, reading of files, notes and messages of others is
recorded, by ID only, without content.

**Done when.** Tests for each source; the size for a day of heavy use is written down.

## 2. "This pot may be compromised"

**Want.** One button pauses the pot, stops the Work it opened, ends its approvals, and
marks the pots it had to do with. It does not pause them by itself.

**Done when.** A test in the middle of a run, with an open card and a running Work.

## 3. The investigation

**Want.** Before starting, the cost is estimated and asked for. One read-only reviewer
for each involved pot or Work, at most five, without the power to act, reads
conversations, memory, written files and connections. The report says what was reached,
how sure that is, and what to do, with a button for each step (forget the note, bring
the file back, resume). It says that records before this version are incomplete.

**Done when.** A prepared case with a planted order: the report names every place. A
clean case accuses nobody.
