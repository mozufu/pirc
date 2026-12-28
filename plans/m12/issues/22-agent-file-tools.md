# 22 The agent's file tools change exactly what they say

Status: resolved

Blocked by: none

Decision: P89. A write goes to a temporary file first and then replaces the target,
keeping permissions and links. An edit of a file that is not UTF-8 replaces only the
bytes concerned. A tool call with incomplete arguments is not run; the model is asked
again.

## 1. Editing a file that is not UTF-8 damages the rest of it

**Now.** For Latin-1, Big5, GBK or mixed files `edit` writes the whole file back after a
lossy conversion: every invalid byte becomes U+FFFD. The tool reports success and the
diff does not show it. With checkpoints on, the same call is refused with a misleading
reason.

**Evidence.** **read**.

**Want.** The matching bytes are replaced and the others stay. If the old text cannot be
found as bytes, the call is refused with the reason.

**Done when.** Byte-for-byte tests for Latin-1, Big5 and binary content, with and
without checkpoints, also from a `ptc` script.

## 2. A failed write leaves a truncated file

**Now.** On a full disk or at a size limit `write` and `edit` report a failure, but the
old file is already emptied and partly rewritten.

**Evidence.** **read**.

**Want.** The old content stays until the new one is complete.

**Done when.** A test with a size limit finds the old file unchanged. Mode, owner,
symbolic link target and hard link count are kept, or the tool falls back and says so.

## 3. Half-received tool arguments are repaired and executed

**Now.** When a provider ends with "tool call" but the JSON is incomplete, the Pi routes
complete it: `write` replaced a file with the first 21 of 48 bytes and reported success.
The native routes refuse. Recorded cases (`pi_malformed_tool_args` and others) fix the
present behaviour.

**Evidence.** mixed: **read**; **reported, read only**.

**Want.** All routes answer the model with "incomplete arguments" and run nothing.
Streaming display may still show partial arguments, without parsing everything again for
each piece.

**Done when.** Tests for each route run nothing. The recorded cases are changed on
purpose, with a note.

## 4. Unknown parameters are dropped silently

**Now.** `write` with `append: true` replaces the file.

**Evidence.** **reported, read only**.

**Want.** A direct call with an unknown parameter is refused, as in `ptc`.

**Done when.** A test.

## 5. Some reads and searches cannot be stopped

**Now.** A pattern like `.*Controller` over a one-line bundle file runs for minutes to
hours on one core; Stop has no effect and the conversation is locked. The same holds for
`read` on a named pipe nobody writes to.

**Evidence.** **reported, read only**.

**Want.** Searches run in linear time with a limit on time and line length, and say what
they left out. Reads check for Stop. Special files are refused.

**Done when.** Tests with a 5 MB line and a named pipe: Stop works within a second.

## 6. A failed step does not stop the others in `tools.par`

**Now.** Another item that waited for something it did not start itself runs to its end,
commands and writes included.

**Evidence.** **reported, reproduced**.

**Want.** After the first failure no item starts a new operation.

**Done when.** A test with a shared read.

## 7. Results do not say what they left out

**Now.** `read` cuts lines at 4,000 characters, `find` stops at 500 files, `grep` skips
files over 2 MiB even when named, and bash gives a wrong number of cut bytes.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Each result says what is missing and how to get it. A named file is searched.

**Done when.** A test for each limit.

## 8. Command output is out of order, late or garbled

**Now.** Lines of stdout and stderr are separated in the result. The last text before a
pause is not shown until more comes. In host commands a Chinese character that arrives
in two parts becomes two wrong ones.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** One stream in order of arrival, flushed after each pause, decoded across
parts.

**Done when.** Tests with an alternating script, a prompt without newline and a split
character.

## 9. Reading ten lines of a large file loads all of it, twice

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** Only the needed part is read.

**Done when.** A test with a 256 MiB file measures bytes read.

## 10. Background processes of a bash call

**Now.** A server started with `&` is ended with the call and the answer says only
`[exit 0]`. When a script waited for a background command and then failed, the model
never learns the command's end.

**Evidence.** **reported, read only**.

**Want.** The answer names what was ended and points to the background tool. The end is
always reported once.

**Done when.** Tests for both.

## Comments

1. `edit` matches and replaces bytes. Text that cannot be matched as bytes in a file
   that is not UTF-8 is refused with that reason. `newText` is written as UTF-8. In
   Big5 and GBK the second byte of a character can be an ASCII letter, so a short
   ASCII `oldText` can match inside a character; the bytes around the match stay.
2. A write goes to a file beside the target and takes its place. A file with other
   hard links, or whose owner or attributes cannot be given to the new file, is
   rewritten in place and the result says so. Access lists that macOS keeps outside
   extended attributes are not carried over.
3. A finished call whose arguments are not complete JSON is marked and nothing runs,
   on every route. Three parity recordings were changed on purpose. Partial arguments
   for display are parsed again only at growing steps.
4. A direct call with an unknown argument is refused.
5. `grep` runs a linear engine: look-around and back-references are refused now.
   One call searches at most 60 s and the first 1 MiB of each line, and says so.
6. While a failed `tools.par` still has items settling, no operation starts from its
   scope or from a scope around it.
7. Cut lines, the 500-file and walk limits, skipped large or binary files and the
   number of cut bytes are reported. A named file is searched.
8. A command's two outputs share one pipe (also host commands). The latest output is
   reported after a pause, and host commands decode across parts.
9. Not done (optional): `read` reports the file's total number of lines, so it reads
   the whole file.
10. The result names processes that were ended with the call. An end that a script
    waited for is still announced when the script fails.

Owner check: none.
