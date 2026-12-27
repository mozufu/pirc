# 17 Commands that would erase everything

Status: ready-for-agent

Blocked by: none

Decision: P92.

## 1. Home, disk and system folders

**Now.** The sandbox blocks writes outside allowed folders. Commands outside it
(`unsandboxed_bash`, after approval) and the setting `allowedPaths: ["~"]` have no such
wall, only a question.

**Want.** Removing the home folder, a file system root, a whole disk or top system
folders is refused in every mode, also after an approval, with a sentence that says why.
This covers `rm`, `find -delete`, `mkfs`, `dd` to a disk and the like, with links and
`..` resolved.

**Done when.** Rule tests with at least 40 spellings, and as many harmless ones that
must pass.

## 2. Emptying a workspace

**Now.** `rm -rf *` or `./*` in the root is "unknown" and is not asked in full access.

**Want.** Emptying a whole workspace or project folder asks in every mode.

**Done when.** Rule tests with the common spellings; `rm -rf target` does not ask.

## Out of scope

- Scripts that delete from inside cannot be recognised for sure; the guide says so.
  Backups in 0.11.1 cover this.
