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

## Comments

- Pieces are 1 MiB: with 2 MiB the memory of the Gateway grew by 54 MiB. The limit of
  100 MiB is a setting of the Gateway, `PIRC_FILE_MAX_BYTES`.
- A picture over the limit of one request (10 MiB) goes to the agent as a file and shows
  as a file card, so pictures for the model stay within the provider's limits.
- A host needs about twice the size of a file as free space while it arrives. The first
  message of a conversation also needs room on the Gateway.
- A zip leaves out `.git` and links, counts the files it could not read, holds at most
  1 GiB and 60,000 entries, and is kept for an hour.
- A save that never began, as with a host that is away, fails at once. One under way goes
  on for about a minute after a break.
- The app finds the files of a message in the note the host adds for the agent, and shows
  cards in its place.
- macOS writes to a temporary file first and moves it to the chosen place when it is
  complete. On the Web the browser asks for the file itself, with the version of the app
  in the address, and shows the progress.
