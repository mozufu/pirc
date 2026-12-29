# 40 The Chinese interface has no English sentences

Status: resolved

Blocked by: none

Decision: P101. The Gateway and the Node send a code with values; the app holds the
words in both languages. The English text stays in the answer for older apps.

## 1. States and card titles in English

**Now.** Teammates' `idle`, `waiting`, `starting`; the states of file operations in the
checkpoint panel; eight fixed titles of confirmation cards and some buttons.

**Evidence.** **reported, read only**.

**Want.** Translated.

**Done when.** A test lists every code and fails when one has no text.

## 2. "You stopped <pot>'s reply." is stored in English

**Now.** The Gateway writes the sentence as a message (`pots/threads.rs`), so there is
no Chinese, and a pot reading it takes "You" for itself. Three more system sentences are
stored like this.

**Evidence.** Reported by the owner; read on `327fdb9fb`.

**Want.** A typed notice with the pot's ID. The app writes it for its reader; the pot's
view says "The user". Old rows are recognised and shown in the same way.

**Done when.** Gateway tests for the four and a widget test in both languages.

## 3. Refusals and errors of the Gateway in English

**Now.** For example the text for an oversized message, and errors in settings forms.

**Want.** Codes with values.

**Done when.** The list test above covers them.

## 4. Texts that name something else than the screen

**Now.** Four hints mention "From <name>", restoring a pot says "Resume" (繼續) where the
button says "Restore" (恢復), the update page says pirc starts again by itself, and
Dismiss is later shown as "Denied".

**Evidence.** **reported, read only**.

**Want.** The words of the screen; after an update the user is told to open the app
again.

**Done when.** Widget tests.

## 5. The localization guide says the first language is always English

**Evidence.** **reported, read only**.

**Want.** It says that the app follows the system.

**Done when.** Read.

## Comments

1. Teammates' states and the fixed titles and buttons of confirmation cards are
   worded by the app. The states of file operations and of jobs in the checkpoint
   panel were already translated. The bodies of memory, calendar and schedule
   proposals are still the sentences the Gateway writes; wording them needs their
   values as data.
2. A thread notice is a card of kind `notice` with a code, the pot's ID and its
   values beside the English sentence. It is stored in the existing card column of
   new messages; sentences stored before are recognised when shown. A dismissed
   budget request carries `noLimit`.
3. The app words refusals by the Gateway's and the Node's existing code, and by
   the sentence where one code stands for several. `error_words_test.dart` reads
   the codes from the Rust sources and fails when one has no Chinese text. A
   refusal the app does not know shows as sent.
4. The Chinese hints name the pot as the screen does, restoring says Restore
   (恢復), the update page says to open the app again, and a dismissed budget
   request reads as dismissed.
5. The localization guide says that the app follows the system.

Also done:

- The archive, delete and handover screens word the Gateway's sentences.
- The OpenAI subscription account is called ChatGPT.
- The Tasks and Context tabs are named in Chinese, and a tab label that does not
  fit is drawn smaller. Images at 375, 768 and 1000 pixels in both languages.
- The first field's label is whole in a form dialog.
- A scheduled run's reason for having no answer is worded by the app.

Still in English: activity summaries, the bodies of proposals named under 1, the
text of push notifications, and errors that come from other programs.
