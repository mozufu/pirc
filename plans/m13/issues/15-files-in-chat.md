# 15 Files in Work and Chat

Status: ready-for-agent

Blocked by: 14

Decision: P91. One additive schema step. Files of Chat are kept by the Gateway, files of
Work on their host.

## 1. Nothing can be sent to a pot

**Now.** `POST .../messages` takes text only.

**Want.** Paper clip, drag and paste as in Work, up to 16 files for each message. A pot
gets pictures as pictures and other files in its own folder with their path. In a group
only its members can read them. Sending a file one was given does not make it trusted
(P29).

**Done when.** Gateway tests for members and others; a conformance test where a pot
reads a PDF's text and a picture.

## 2. Agents can hand over files

**Want.** A tool sends a file from the agent's folder as a card with name, size, preview
for pictures, "Save" and "Share". For pots it is how long material is delivered. The
file is copied, so later changes do not reach it.

**Done when.** Tests for Work and pots, for a missing file and one over the limit.

## 3. Sent files are not visible later

**Want.** Cards of sent files stay in the conversation and open on every device.

**Done when.** A widget test from a second device.

## Comments

- The Gateway keeps the files of Chat in its state directory, with a row for each in the
  new table `chat_files` (schema 1154). A file that was not sent is removed after a day.
  A message that is taken back gives its files back to the message box.
- All files of a message together are at most 16. Pictures over 4 MiB in total go to the
  pot's folder as files, as pictures travel in the message itself.
- What was ever known as external content stays that when the user sends it on, also under
  another name: the content decides (P29).
- A chat node before this version gets the message with a note that names the files.
- The new tool is `send_file`. An approval of it is bound to the content of the file. Pots
  deliver through it into the conversation they answer in.
- The Gateway and the host say how large a picture is shown, so that the conversation does
  not jump while it loads. Pictures over 10 MiB or of another type show as cards.
- Files and pictures stand below the words, outside the bubble, in Chat and Work (the
  owner's request of 2027-01-02).
- `read` used to answer a PDF with unreadable bytes. It now names `pdftotext`, which the
  image of the chat node has; `smoke.sh` reads a page with it. The conformance test uses a
  page that is not compressed, as its host may not have the program.
- An older app shows the names of the files as the message.
