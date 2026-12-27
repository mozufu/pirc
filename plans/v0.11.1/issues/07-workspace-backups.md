# 07 Backups of working folders

Status: ready-for-agent

Blocked by: [m13 13](../../m13/issues/13-trash.md)

Decision: P103.

## 1. Work folders are not backed up

**Want.** For each host: on or off, place (default `~/pirc/backups/`), once a day, 30
days, 20 GB; all can be changed. What can be made again is left out (`node_modules`,
build folders, ignored files on request) and listed. Unchanged files are not stored
twice. Agents cannot write there. When the place is on the same disk the page warns.
When it is full the oldest go first, and the last good one always stays.

**Done when.** Tests: changing files during a backup, links, 100,000 files, a full disk,
a break half way.

## 2. Getting something back

**Want.** Choose a day, look through folders and files, save one or restore all into a
new folder. The original is never overwritten.

**Done when.** A test compares every file, mode and link.
