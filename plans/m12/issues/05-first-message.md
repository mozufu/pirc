# 05 The first message of a conversation arrives once, or says why not

Status: ready-for-agent

Blocked by: none

Decision: P83. Leaving the page does not cancel a send: it finishes in the background,
and a failure is shown on the conversation's row in the list.

## 1. Leaving during Send leaves the draft ready to be sent again

**Now.** On a narrow layout, pressing Back between Send and the Gateway's answer leaves
the text in New conversation with Send active, also after an app restart (`draft.new` is
not cleared). Sending again makes a second conversation with the same first message and
a second run.

**Evidence.** **reported, reproduced twice**.

**Want.** An accepted first message clears that draft whatever page is open. While the
send is undecided, New conversation shows it as being sent.

**Done when.** A widget test leaves during the send, answers it, and finds an empty New
conversation; another restarts the app in between.

## 2. A message of an existing conversation is dropped when the page is left during an upload

**Now.** If the user leaves while an attachment is uploading or control is being taken,
the command is never sent. Only the draft tells it.

**Evidence.** **reported, reproduced twice**. Uploads now outlive the page, so confirm
which part remains, above all the wait for control.

**Want.** The send finishes in the background. If it fails, the row in the Work list
says "Not sent" and the draft is there.

**Done when.** A widget test leaves in each phase and sees the command sent once, or the
row marked.

## 3. A slow first attachment can never be sent

**Now.** An upload longer than 30 s (5 MB at 1 Mbit/s takes 42 s) times out. Every Send
starts again from zero, although the Gateway has already stored the file.

**Evidence.** **reported, seen once**.

**Want.** The time limit counts from the last progress, and a stored upload is used
again.

**Done when.** A test with a slow transport sends 5 MB at 1 Mbit/s in one attempt and
shows progress.

## 4. New conversation stays locked after a stopped first message without a command ID

**Now.** When the first message was refused or stopped and the submission has no command
ID, New conversation stays disabled with no button, also after a restart.

**Evidence.** **reported, seen once**.

**Want.** Every state has an action: try again, edit, or discard.

**Done when.** Widget tests go through each final state and reach an empty, usable
composer.

## 5. New conversation stays at "Not sure it arrived" or "Sending"

**Now.** After an unclear result (a large photo, a reload with saved content, a sign-in
that expired during the send) the page stays locked until the user presses the status
check, or for good.

**Evidence.** mixed: **reported, seen once**; **reported, read only**. The size check
for photos changed since; confirm that case.

**Want.** On opening, the app asks for the submission's state by itself and moves on.
Without an answer the user can still start another conversation.

**Done when.** Widget tests for the three starts; each reaches a usable composer without
a press.

## 6. Text edited after "Not sent" is replaced by the old text on restart

**Now.** After "Not sent" the user edits the draft. A restart brings back the text of
the failed attempt.

**Evidence.** **reported, seen once**.

**Want.** The last text the user typed wins.

**Done when.** A test edits, restarts and compares.

## 7. Two quick taps on "Send again" send two retry IDs

**Now.** Each tap makes a new retry ID, so the Gateway cannot see that both are one
retry.

**Evidence.** **read**.

**Want.** One retry keeps one ID until it is answered.

**Done when.** A test taps twice and sees one ID.

## 8. A refused message shows only a general sentence

**Now.** The composer says "The work refused this message." and not the Node's reason.

**Evidence.** **reported, read only**.

**Want.** The reason is shown in words, in the app's language where it is a known code.

**Done when.** A widget test for a known code and for an unknown one.

## 9. A conversation whose first message was not sent is empty and refuses everything

**Now.** When the first message was accepted and then not sent, for example because an
update began, the conversation is in every device's list. It opens blank, refuses each
message with `first_message_pending`, and offers nothing.

**Evidence.** **reported, read only**.

**Want.** It shows the first message with its state, "Send again" and "Discard".

**Done when.** A widget test from a second device.

## 10. Text attachments are refused in a workspace without `.pirc`

**Now.** When the workspace has no `.pirc` folder, an attached text file of a later
message is always refused.

**Evidence.** **reported, read only**. Test:
[attachment-without-pirc-folder.patch](../repro/attachment-without-pirc-folder.patch),
see the [list](../repro/README.md). Linux only; the test needs `unshare`.

**Want.** The folder is made when it is first needed.

**Done when.** The linked test passes on Linux CI.
