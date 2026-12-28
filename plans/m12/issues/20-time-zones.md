# 20 Times stay right across clock changes

Status: resolved

Blocked by: 19

Decision: P88. The app uses real time zone names such as `America/New_York`. Existing
events and tasks with a fixed offset are not changed by themselves; editing one offers
the change.

## 1. Events and tasks made in the app shift by an hour after a clock change

**Now.** The app sends a fixed offset. Everything it made is wrong after the next
change, and a single event behind the change is wrong at once. Changing only a task's
title replaces its zone by the phone's present offset.

**Evidence.** **reported, reproduced**.

**Want.** The app gets the IANA name on Android, Web and macOS and sends it. Editing
keeps the stored zone.

**Done when.** Tests with New York before and after November 2027; a check on each
platform that the name is found.

## 2. The repeated hour records thousands of missed runs

**Now.** If the Gateway starts, or a task is made, in the repeated hour, `next_fire`
returns the first pass, which is over. The timer loops without delay: 2,606 missed runs
and as many pushes in 39 s.

**Evidence.** **reported, reproduced twice**.

**Want.** The next time is always later than now. One missed run is recorded.

**Done when.** A test with a shifted clock counts one.

## 3. Other effects of a repeated hour

**Now.** A daily task inside it makes `GET /api/calendar` answer 500 for everything.
Zones that move by half an hour or two hours pick the second pass. A one-time task with
an explicit offset in that hour runs an hour early.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The first pass is used, an explicit offset is kept, and one bad entry never
fails the whole answer.

**Done when.** Tests for New York, Lord Howe and Troll.

## 4. The month view repeats the day of the change

**Now.** In the month the clock goes back, that day is drawn twice and all later days
move one column. The week lacks its last day and "Next" in the day view stays.

**Evidence.** **read**.

**Want.** Days are counted as calendar days, not as 24 hours.

**Done when.** Widget tests for November 2027 in New York and October 2027 in London.

## 5. "Today" and "Yesterday" are wrong after the clock goes forward

**Now.** In the chat list, the chat's day lines, Activity and list times.

**Evidence.** **reported, reproduced**.

**Want.** As above, with one shared function.

**Done when.** A test for the four places.

## 6. The agent's scheduling tool tells the wrong date

**Now.** Before 08:00 in Taiwan, or in a chat left open overnight, "today" is another
day.

**Evidence.** **reported, reproduced**.

**Want.** The date is made at each call in the user's zone.

**Done when.** A test at 07:00 in Taipei and after midnight.

## 7. The "today" line in a Gantt chart is hours off

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** Line and bars use the same zone.

**Done when.** A renderer test at 07:00 in Taipei.

## Comments

- 1: the app sends the device's IANA zone name (a small channel on Android and
  macOS, `Intl` on the Web; no new package). Editing keeps the stored zone. For a
  fixed offset that is one of the device zone's own, the form offers the name;
  it is off until chosen.
- 2, 3: the next time is always later than now; a repeated wall time means its
  first pass in every zone; a time with an explicit offset keeps it; an entry
  that cannot be read is left out of the calendar answer.
- 4, 5: days are counted by date. CI runs `calendar_days_test.dart` in New York
  and London, since the runner's zone has no clock change.
- 6: the date is made at each model call, in the zone of the gateway once a
  schedule list has named it. Before that it is the node's (`PIRC_TIMEZONE`,
  else the system's).
- 7: done. CI runs its test in Taipei.
- Owner checks: on a real Android device, in a browser and in the macOS app, a
  new event shows the right zone name. Tests cover the Dart side of the channel
  and the Kotlin handler; the Swift handler was only type-checked, and the Web
  call was only compiled.
