# 16 The chat shows every message in order, in full and at once

Status: ready-for-agent

Blocked by: none

## 1. An answer over 8,192 characters is cut without a word

**Now.** The message keeps the first 8,192 characters. The full text is only in
`pot_wakes.reply`, which no route reads. Neither the user nor the pot is told.

**Evidence.** **read**.

**Want.** The limit is 32 KiB, as the specification says (P85). A longer answer is
stored as a file card (see M13 "Files in Work and Chat"); until that exists it is marked
as cut and the full text can be opened.

**Done when.** Tests at 8,193 and 40,000 characters in ASCII and Chinese.

## 2. Older pages lose rows when something new arrives

**Now.** In "See as <pot>" each new message drops one row from the middle after "Show
earlier" was used. In a chat, an older page that arrives after the list was replaced is
attached with a gap. The activity list mixes its order the same way.

**Evidence.** mixed: **reported, reproduced twice**; **reported, seen once**.

**Want.** Pages are joined by cursor. A page that does not connect is read again.

**Done when.** Widget tests for the three lists count every row.

## 3. A failed older page is requested without pause

**Now.** When loading more activity fails near the end of the list, the app sends the
same request with each frame: 625 times in 10 s.

**Evidence.** **reported, reproduced twice**.

**Want.** It stops, shows the reason and "Try again".

**Done when.** A test with a failing page counts one request.

## 4. Cards and read marks appear only after another change

**Now.** Model approval cards, refusals and work cards written into an open chat, and
messages read on another device, show up only with the next hint.

**Evidence.** **reported, seen once**.

**Want.** Writing them sends the thread's hint.

**Done when.** A Gateway test for each write, and a widget test.

## 5. A quick double tap on Send stops the reply just asked for

**Now.** In a direct chat the button becomes Stop under the finger.

**Evidence.** **reported, reproduced twice**.

**Want.** After the change to Stop the button takes no tap for half a second (P82).

**Done when.** A widget test taps twice within 300 ms: one message, no stop.

## 6. Unsent chat text is lost on restart

**Evidence.** **reported, read only**.

**Want.** Chat drafts are kept on the device like Work drafts, except on a shared
computer.

**Done when.** A test restarts and finds the draft; the shared-computer mode keeps none.

## 7. Notes of other pots are missing from a shared notification

**Now.** A note written before the lead pot notifies is not attached, although the tool
says it is. The app shows "N pots" and only the first note.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** Every note is attached and can be read in Activity.

**Done when.** A test with notes before and after; a widget test lists all.

## 8. Pots read half of a long answer as all of it

**Now.** `observe_read` and `work_status` return the first 4,000 characters without a
mark.

**Evidence.** **reported, read only**.

**Want.** The result says it was cut and how to read on.

**Done when.** A test at 4,001 characters.

## 9. Wrong words

**Now.** In Chinese a refused action reads "approved" (已核准) in Activity. The header
shows a daily limit of 150,000 tokens as "0.1M". The settings of an answer-only pot
mention a "previous step" that is not there.

**Evidence.** **reported, read only**.

**Want.** Correct words in both languages.

**Done when.** Widget tests.

## 10. The composer's accessibility area covers the whole screen

**Evidence.** Seen once on an emulated phone.

**Want.** The area is the composer's own.

**Done when.** A semantics test on a phone size.
