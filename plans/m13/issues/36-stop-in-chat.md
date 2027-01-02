# 36 After Stop in a chat nothing runs by itself

Status: resolved

Blocked by: 03

Decided by the owner on 2027-01-02: a direct chat follows P82, as Work does.

## 1. A message that waits runs after Stop

**Now.** Stop ends the running reply. A message that waits behind it, or that was sent along
and not taken yet, then starts a reply of its own.

**Want.** Nothing starts by itself after Stop. Each message of that chat which the pot did not
have yet stays where it is and says "Not sent", with **Put back** (into the message box,
behind what is there) and **Remove**. It stays so until the user decides, on every device. A
message written after the stop is sent as usual.

**Done when.** Gateway tests: a message that waited, one that was sent along, one the run had
taken already, a stop the node has not taken yet, and a stop of a waiting message. Widget
tests for both buttons, goldens.

## Comments

- There is no change of the database schema. Such a reply is `stopped` with `notSent`, stays
  listed after the ten minutes of other settled replies, and can be taken back. The
  capability is `messageNotSent`. An older app shows the message without a note.
- A message the pot has already taken into the stopped run is stopped with it.
- Messages in groups, and messages that wait for a pot whose host is away, wait as before: no
  stop met them.
