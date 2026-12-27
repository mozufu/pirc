# Tickets

Tickets and specs are Markdown files in this repository, under `plans/<effort>/`. The
efforts are `plans/m12/`, then `plans/m13/`, then `plans/v0.11.1/`. GitHub Issues are not used.

## What may be written here

The repository is public. A ticket describes current and intended behaviour of ordinary
defects and features. It never describes an unfixed security weakness, and neither does a
commit, a branch name or a test that is pushed before the fix. If work on a ticket turns
up such a weakness, stop, write nothing about it in the repository and report it to the
owner.

## Layout

- The spec of an effort is `plans/<effort>/spec.md`.
- Each ticket is one file, `plans/<effort>/issues/<NN>-<slug>.md`, numbered from `01` with
  blockers first. There is no combined ticket file.
- Near the top of a ticket, a `Status:` line holds a role from
  [triage-labels.md](triage-labels.md), or `resolved` once its work is on `main`. A
  `Blocked by:` line lists ticket numbers, or `none`.
- Notes are added at the end, under `## Comments`.

## What a ticket holds

A reader has this repository and nothing else. A ticket names no local file, report or
code of an earlier list. It gives:

- the current behaviour, the evidence for it (reproduced, or read in the code) and the
  commit it was checked on;
- the steps that reproduce it, with the test code when there is one;
- the intended behaviour, and the owner's decision where there was a choice;
- acceptance criteria that can each be checked, and what is out of scope;
- what needs a real device, a real account or a second host. The owner checks that part,
  and it does not hold back the ticket.

## Working on a ticket

1. Take a ticket whose blockers are all `resolved`.
2. Reproduce the defect first, with a test that fails for the stated reason. If it cannot
   be reproduced, change no product code: add what was tried under `## Comments`, set
   `needs-info` and go on to another ticket.
3. If the ticket leaves a product, protocol or storage choice open, set `needs-info` and
   ask the owner ([AGENTS.md](../../AGENTS.md), "Owner decisions").
4. Set `Status: resolved` in the commit that finishes the work.

To "publish" a ticket is to add its file. To "fetch" one is to read it.

## Maps of decisions

A map collects the decisions an effort needs before its spec is written.

- The map is `plans/<effort>/map.md`: destination, notes, decisions so far, what is not
  specified yet, and what is out of scope.
- Each open decision is a file in `plans/<effort>/decisions/<NN>-<slug>.md` with the
  question, a `Type:` line (`research`, `prototype`, `grilling` or `task`), a `Status:`
  line (`open`, `claimed` or `resolved`) and a `Blocked by:` line.
- The next decision is the first by number that is `open` and whose blockers are all
  `resolved`. Set `claimed` before starting on it.
- To resolve one, add the answer under `## Answer`, set `resolved`, and add one line with
  a link to "Decisions so far" in the map.
