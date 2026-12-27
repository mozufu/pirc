# 10 Folders are chosen, not typed

Status: ready-for-agent

Blocked by: none

Decision: P90. A read-only route of the Node lists folders; additive, with a capability.

## 1. Every host path must be typed from memory

**Now.** There is no way to look at a host's folders.

**Want.** Each field for a host path has "Browse" (瀏覽): the folders below the home
folder of the node's user, one level at a time, with search in the level, "New folder"
and the path in text. Typing a path still works. Files are not listed. Folders of
credentials, pirc's own state and hidden folders are not shown (hidden ones on request,
credentials never).

**Done when.** Node tests: outside the home folder, links that lead out, forbidden
folders, 10,000 entries (in pages). Widget tests; goldens on phone and wide.

## 2. A project needs an existing folder

**Want.** "Let pirc create it" makes `~/pirc/projects/<name>`; an existing name gets a
number. It is the first choice in the sheet; "Choose a folder" the second.

**Done when.** Tests for names with spaces, slashes, dots and Chinese.

## 3. "chat" is offered as a host for projects

**Now.** The menu does not leave out nodes whose role is `chat` (`project_screen.dart`);
creating there is refused.

**Want.** Only hosts that take projects are listed. With one host there is no choice to
make.

**Done when.** A widget test with a chat node and one work node, and with a chat node
only (then it says how to add a host).
