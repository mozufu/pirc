# 19 Editing an event changes only what the user changed

Status: resolved

Blocked by: none

Decision: P88. A form that cannot be saved stays open with its content and the reason.
All-day events are shown with their last day included. The time zone is shown when it is
not the calendar's own.

## 1. Editing a later occurrence uses the dates of the first one

**Now.** From the fourth day of a daily event, Edit fills in the first day
(`calendar_detail.dart` takes `item.event`, which holds the series). Saving only a new
title with "Only this one" moves that day to the first; with "This and following" every
earlier day appears twice, and in a series with a count the last ones are lost.

**Evidence.** **read**.

**Want.** The form starts from the chosen occurrence's own start and end.

**Done when.** Tests edit the title from the fourth day for all three scopes and compare
every day of the series.

## 2. "All" from a moved occurrence moves the whole series

**Now.** After one occurrence was moved by itself, changing its title with "All" moves
the series to that time and the earlier ones disappear.

**Evidence.** **read**.

**Want.** Only the changed fields go to the series.

**Done when.** A test moves one, changes the title for all, and the other days stay.

## 3. Any edit removes the event's reminders

**Now.** The form sends eight fields; the Gateway replaces the event, so
`reminderMinutes` becomes empty. The form neither shows nor sets reminders.

**Evidence.** **read**.

**Want.** The form has reminders (none, at the time, 10 minutes, 1 hour, 1 day, own
value) and keeps everything it does not show.

**Done when.** A test changes the title and reads the same reminders. A form test sets
one.

## 4. A shortened series cannot be moved later

**Now.** After "This and following" was deleted or split off, `end_before` stays on the
series. A later change of its start or rule is accepted, but the events are missing or
stop at the old end.

**Evidence.** **reported, reproduced twice**.

**Want.** A new rule or start for the series replaces the old cut.

**Done when.** Tests move the start past the cut and make the series daily without an
end.

## 5. "This and following" skips the occurrence that was changed before

**Now.** The changed occurrence keeps its old title or time.

**Evidence.** **reported, reproduced**.

**Want.** It takes the new content too.

**Done when.** A test.

## 6. Forms close and buttons do nothing when saving is not possible

**Now.** A refused, conflicting or lost save has already closed the form and lost the
text. A new all-day event is always refused ("End must follow start"). Offline, or
before the calendar has loaded, Edit, Delete, Run now, Skip, New event and "Remove
project" do nothing, or act on old data.

**Evidence.** mixed: **read**; **reported, reproduced**; **reported, seen once**;
**reported, read only**.

**Want.** The form stays open until the save is confirmed. All-day defaults to one full
day. Buttons that need the Gateway are off with the reason in words.

**Done when.** Widget tests: refusal, conflict, lost answer, offline, not yet loaded.

## 7. Events of several days

**Now.** The day view leaves out an event that began the day before. Details show only
the end's time. An event ending at 00:00 is also listed on the next day.

**Evidence.** **reported, read only**.

**Want.** The event stands in a row at the top of each of its days. Details show both
dates. Midnight belongs to the day before.

**Done when.** Widget tests and one golden of the day view.

## 8. The form's time zone is not the calendar's, and nothing says so

**Now.** The calendar shows 17:00 and the form 09:00 for an event of another zone.

**Evidence.** **reported, read only**.

**Want.** The form shows the zone and the time in the calendar's zone.

**Done when.** A widget test with two zones.

## Out of scope

- Choosing a time zone in the form.

## Comments

- 1, 2: the form starts from the chosen occurrence's own dates and sends only
  what was changed; the Gateway sends each item's own start and end.
- 3: the form has reminders and keeps the ones it does not show.
- 4: a new start day or rule replaces the cut of a shortened series. A change of
  time of day alone keeps the cut. Rows cut before this change still hold the
  count that was written then.
- 5: the split carries the new content to an occurrence changed before.
- 6: forms stay open until the save is confirmed; what needs the Gateway is off
  with the reason.
- 7: an event of several days is a top row on each of its days; one that ends at
  midnight belongs to the day before.
- 8: the zone is named where its clock times are not the calendar's. There is no zone
  picker (out of scope).
- Not changed: changing the time of a whole series still drops its earlier
  single changes and cancellations. An older app still drops reminders when it
  edits an event.
