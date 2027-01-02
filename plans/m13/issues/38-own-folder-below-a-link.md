# 38 A pot writes in its own folder without a question

Status: ready-for-agent

Blocked by: none

Decision: the owner, 2027-01-02.

## 1. A link above the home folder makes every write a question

**Now.** `pirc_policy::session::mode_write_paths` counts the links it passes above a
protected path as protected too. Where the home folder lies below such a link, as macOS
has it with `/var`, a pot's own `bash` write in its folder asks for approval.

**Evidence.** **reproduced** on macOS with conformance tests, whose home folder is in
`/var/folders`. Nothing is allowed that should not be; it only asks too often.

**Want.** A write in the session's own folder needs no question, whatever links lie above
the home folder. What is protected today stays protected, by every spelling of its path.

**Done when.** Policy tests with a link above the home folder, a link inside it, and a link
that leads from the writable folder to a protected one; the conformance tests that fail on
a Mac for this reason pass there.
