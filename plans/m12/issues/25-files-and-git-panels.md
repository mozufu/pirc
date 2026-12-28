# 25 Files, Git and Tasks panels show the present state

Status: resolved

Blocked by: none

## 1. Listed changes cannot be opened

**Now.** In a workspace that is a subfolder of a repository no difference opens (404),
nor for files deleted with their folder.

**Evidence.** **reported, seen once**.

**Want.** Every listed file opens.

**Done when.** Tests for both.

## 2. Old content without a word

**Now.** After a failed reload the panel keeps the old content silently. The output of a
running background task stops at the moment it was opened and cannot be refreshed.

**Evidence.** **reported, seen once**.

**Want.** "Could not refresh, showing 10:42" with Try again; the output follows while
the page is open.

**Done when.** Widget tests.

## 3. Wrong or missing explanations

**Now.** Without a Git sandbox on the host the panel says "Offline". Output over 1 MiB,
file names that are not UTF-8 and a repository Git refuses get wrong texts. Staged
changes under later edits and commits beyond 50 are left out silently. A file without
read permission answers 500.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** Each case has its own sentence, with what to install or do.

**Done when.** A widget test for each code.

## 4. A large difference freezes the app

**Now.** Every line is built at once, up to about 24,000.

**Evidence.** **reported, seen once**.

**Want.** Lines are built as they are scrolled to.

**Done when.** A widget test with 24,000 lines counts the built ones.

## 5. An SVG file shows neither picture nor source

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The picture, and the source on request.

**Done when.** A widget test.

## 6. A picture that failed once never loads again

**Now.** On Android and macOS.

**Evidence.** **reported, seen once**.

**Want.** A tap tries again.

**Done when.** A widget test.

## 7. Files uploaded after the first message stay after the conversation is deleted

**Evidence.** **reported, reproduced**.

**Want.** A file only this conversation used is removed with it (P86).

**Done when.** A test with one own and one shared file.

## 8. Removed projects

**Now.** A project outside the home folder (the Linux quick start uses `/srv/work/repo`)
cannot be added again, although the sheet promises it; its conversations are unreachable
and its schedules paused. If a project is removed while a conversation of it is being
cleaned up, the Gateway repeats the clean-up every 5 s for good.

**Evidence.** **reported, read only**.

**Want.** A folder that was a project before can be added again. The clean-up ends.

**Done when.** Tests for both.

## 9. Two machines with the same Node identity push each other out

**Now.** After a move to a new machine while the old one runs, each replaces the other
every 3 s and all work stops.

**Evidence.** **reported, read only**.

**Want.** The Gateway keeps the first, refuses the second with a clear reason, and the
app shows it. The guide says to stop the old one.

**Done when.** A test registers the same identity twice.

## Comments

1. Every listed change opens, also below the top of the repository and for files
   deleted with their folder.
2. A failed reload keeps the content, says from when it is and offers to try
   again. The output of a running task follows while its page is open.
3. Each case has its own sentence. A Node that predates this answers without the
   new codes and gets the old sentence.
4. Lines of a difference are built as they scroll into view.
5. An SVG shows its picture, and its source on request.
6. A picture that failed loads again on tap.
7. Deleting a conversation removes later uploads only it used. Copies placed in
   the project folder are kept.
8. A folder that was a project can be added again, also outside the home folder;
   the clean-up of a conversation ends when its project was removed.
9. The Gateway keeps the first machine and refuses a second one with the reason,
   which the app shows under Hosts. A first link that no longer answers within
   20 s makes way. Two processes on one machine, and Nodes that report no machine
   identity, replace each other as before.

Owner checks: start a second Node with a connected Node's identity on another
machine; break a picture link on Android and macOS and tap it.
