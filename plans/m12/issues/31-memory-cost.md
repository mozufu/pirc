# 31 Memory work does not grow with the size of the ledger

Status: ready-for-agent

Blocked by: 29

## 1. One write reads the whole ledger back about eleven times

**Evidence.** **reported, read only**. Test:
[ledger-read-back.patch](../repro/ledger-read-back.patch), see the
[list](../repro/README.md).

**Want.** Once.

**Done when.** The linked test passes.

## 2. Every request and a timer every 30 s read and hash every ledger

**Evidence.** **reported, read only**. The refusal of a shortened ledger must stay.

**Want.** Size, time and identity of the file are compared first. The work is not done
on the async threads.

**Done when.** A test counts reads for an unchanged ledger: none.

## 3. Transcripts are parsed twice and again before each request

**Now.** `workspace.next` reads the logs of all conversations of the repository after
each message, and every model call parses all quoted conversations again: about 10 ms or
more of CPU for each MiB.

**Evidence.** **reported, read only**.

**Want.** Parsed parts are kept by file position.

**Done when.** A test counts parsed bytes over three requests.
