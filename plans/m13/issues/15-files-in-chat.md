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
