# 31 Memory work does not grow with the size of the ledger

Status: resolved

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

## Comments

1. A ledger is kept with its identity, size and times. A write reads it only if
   it changed, checks the frame by folding what the ledger is about to hold, and
   reads back only the end of the file. The linked measurement is ported to
   `workspace_memory/tests/cost.rs`, with 128 entries instead of 256. On Linux it
   counts every read of the thread; elsewhere it counts ledger reads only, so
   the full measurement is for CI.
2. Requests and the mirror timer compare identity, size and times before
   reading. A shortened ledger is still refused. The timer scan and the checks
   around a request run off the async threads.
3. Parsed conversation logs are kept by how far each was parsed, up to 64 MiB of
   logs; a later read parses what was appended.

Not measured: processor time on a Node with large repositories.
