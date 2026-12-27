# 14 Large files up and down

Status: ready-for-agent

Blocked by: none

Decision: P91. New additive routes with a capability; the plan approves the frames they
need between Gateway and Node as additive ones.

## 1. 10 MiB is the limit

**Now.** A file travels in one frame of the node link (11 MiB).

**Want.** Any type up to 100 MiB, in pieces, with progress, Cancel and going on after a
break. Pictures for the model stay within the provider's limits. Too large or no space
is said before the upload.

**Done when.** Tests with 100 MiB, a break in the middle, a wrong hash and a full disk;
the memory of Gateway and Node stays below 32 MiB more.

## 2. Files cannot be saved from the app

**Now.** The Files panel shows text and pictures; there is no download.

**Want.** "Save" on every attachment and in the Files panel, for whole folders as a zip
up to 1 GiB. Android: Downloads or the chooser, and Share; macOS: a save panel; Web: a
download. The Gateway never answers with a type a browser would open.

**Done when.** Tests on each platform's channel; a break continues; an absent host says
so.
