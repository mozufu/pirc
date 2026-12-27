# 03 Projects with several folders, and moving a standalone Work

Status: ready-for-agent

Blocked by: [m13 12](../../m13/issues/12-folders-of-a-conversation.md)

Decision: P103.

## 1. A project has one folder

**Want.** One main folder and any number of others, each read-only or writable, on the
same host. The main folder can be changed; the change applies from the next message, and
the page says what a running answer still uses. Folders that contain each other show the
effective access. A checkpoint covers the writable ones.

**Done when.** Node and conformance tests; goldens.

## 2. A standalone Work cannot become a project's

**Want.** "Move to project" and "Make a project of it" move the conversation; its folder
moves too, or becomes the main folder. Changing the place of `~/pirc/work/` can bring
the existing folders along; nothing is lost when that stops half way.

**Done when.** A test stops the move at each step.
