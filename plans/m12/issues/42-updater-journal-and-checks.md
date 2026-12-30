# 42 The updater reads its journal, checks space and says what it did

Status: resolved

Blocked by: 41

## 1. A cut journal line blocks every later command

**Now.** The next record is appended to the cut end, and every command then fails with
"is not JSON" or "is empty"; through the Gateway all sends can stay blocked with
`update_draining`.

**Evidence.** mixed: **read**; **reported, reproduced**.

**Want.** A cut end is moved aside before anything is appended. An empty or broken plan
file is set aside and named. The Gateway's block ends when no plan is active.

**Done when.** Tests cut the file at every byte of the last record; all commands work.

## 2. No check of disk space

**Now.** With room for one backup only, the update fails and the service stays stopped.

**Evidence.** **reported, read only**.

**Want.** Room for the download, the backup and a restore is checked first; the page
says how much is missing. A failed restore is tried again when there is space.

**Done when.** Tests with a small file system or a fake answer.

## 3. A return after two updates goes back two versions

**Now.** When the updater is cut right after the commit, the previous version is not
recorded.

**Evidence.** **reported, reproduced**.

**Want.** It is recorded before the commit.

**Done when.** A test.

## 4. A cut manual update blocks the app's updates

**Now.** It leaves a plan at `preparing`.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** A plan without its process ends by itself.

**Done when.** A test.

## 5. The order of plans depends on file times

**Now.** `Journal::last()` and `last_done_update()` sort by mtime; a test failed at
random because of it.

**Evidence.** **reported, read only**.

**Want.** They use the time and number inside the journal.

**Done when.** A test with equal and with reversed mtimes.

## 6. Versions without an upgrade path are offered

**Now.** The release file lists the schemas a version can upgrade from; nobody reads it.

**Evidence.** **reported, read only**.

**Want.** Such a version is shown as not installable, with the reason.

**Done when.** A test.

## 7. A finished or rolled back update leaves no trace in Activity

**Evidence.** **reported, read only**.

**Want.** One entry each and one notification for a rollback.

**Done when.** A test.

## 8. The Node misreads its state folder

**Now.** Pointed at a Gateway's folder by mistake, it calls it "an earlier pirc" and
tells the user to delete it. With `PIRC_DATABASE_PATH` elsewhere it ignores an old Node
database there.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** It says what the folder is and never advises deleting it; the old database is
refused as elsewhere.

**Done when.** A test for both.

## 9. Starting a second Gateway by accident disturbs the first

**Now.** It fails on the port, but by then control of open conversations is lost and
pots that are answering lose their trust level.

**Evidence.** **reported, read only**.

**Want.** The port and a lock on the state folder are taken before the database is
touched.

**Done when.** A test starts a second one.

## 10. A Gateway that cannot start has already upgraded its database

**Evidence.** **reported, read only**.

**Want.** Configuration and port are checked first.

**Done when.** A test with a used port finds the old schema.

## 11. `agent-preferences.json` is not in the snapshot

**Evidence.** **reported, read only**.

**Want.** It is, in the documents too.

**Done when.** A test.

## 12. Smaller faults around offers

**Now.** The page asks for a manual update of a Node without a link. The app's wait
after a security fix goes from 24 back to 48 hours once the Gateway is updated. More
than ten newer versions of another API hide a fitting one. The limit of three redirects
allows two.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Each corrected.

**Done when.** A test for each.

## 13. The app update stays at "Installing"

**Now.** This happens after leaving Android's confirmation with Home, after a download
that ended in the background, or after a second window was closed.

**Evidence.** **reported, read only**.

**Want.** On return the app reads the installer's state and offers "Install" again.

**Done when.** Kotlin and widget tests.

**Owner checks.** One update from the phone with Home pressed at the confirmation.

## 14. Advisories

**Now.** One advisory without a kind makes the whole index unreadable. One that concerns
only Android does not shorten the app's wait.

**Want.** The unknown one is shown with a general label; the wait is 24 hours.

**Done when.** Tests for both.

## Comments

1. A cut end is moved to `<plan file>.cut` before anything is appended; an unreadable
   plan file is set aside as `.broken` and logged. A file damaged after the records that
   reached the swap or a recorded backup stays the plan of what still reads: the rest is
   copied to `.broken` and cut off at the next write, and recovery or a rollback goes on
   with the backup.
2. Room is checked before the download, the backup and a restore; a restore short of
   space is tried again every five minutes.
3. A run that finishes a committed plan records the previous version.
4. A plan left preparing ends by itself, a run by hand's too.
5. Plans are ordered by a number and the time in the journal.
6. A release whose file lacks the Gateway's database schema is listed as not
   installable. The schemas of nodes on other hosts are not compared.
7. Each user gets one notification for a rollback. A finished update and a
   rolled back one also leave one entry each in Activity (schema 1151): kind
   `update`, listed with `includeUpdates=1` by a Gateway that announces
   `features.updateActivity`. The row opens About and updates; with no pot
   chosen, the kind filter offers it. A plan that ended more than a day before
   the Gateway first sees it leaves no entry.
8. Done.
9. Done.
10. Done.
11. Done.
12. Done, with the Android-only advisory's wait.
13. Install is offered again three seconds after a return when the installer has no
    active session.
14. An advisory without a kind is a general notice.

Owner checks: one update from the phone with Home pressed at Android's confirmation,
and one with the download ending while the app is in the background.
