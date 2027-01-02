# 30 A picture can be edited before it is sent

Status: resolved

Blocked by: none

Decision: the owner, 2026-12-30. No protocol or schema change: the edited picture is an
ordinary upload.

## 1. Crop, rotate and draw

**Now.** A waiting picture can be opened full screen and removed, not changed.

**Want.** The full-screen viewer of a waiting picture has "Edit":

- crop with free corners and a few fixed shapes, and rotate by quarter turns;
- draw lines by finger, pen or mouse in a few colours and three widths;
- undo and redo, "Reset", "Cancel" (asks when something was changed) and "Done".

Two fingers zoom and move while drawing. The gestures of the crop follow the editor of
pots (`pot_image_crop.dart`); drawing is new. Lines keep their place on the picture when
it is cropped or rotated afterwards.

**Done when.** Widget tests for each tool, undo across tools, and leaving with changes; a
large picture stays within a set amount of memory; goldens at phone and wide size in both
themes and both languages.

## 2. Only the edited picture is sent

**Want.** "Done" replaces the picture in the message box. The original stays on this
device until the message is sent, and "Restore original" brings it back. Only the edited
picture is uploaded, in a type the hosts accept and within the size limit, with its
orientation applied and without the metadata of the original, such as the place. A
picture that was not edited is sent unchanged. When a send fails, both stay.

**Done when.** Tests of the uploaded bytes, their size, orientation and missing metadata;
of restoring; and of a failed and repeated send. An animated GIF offers no "Edit".

## Out of scope

- Arrows, text and blurring.
- Editing pictures that were already sent.

## Comments

**1.** The steps (crop, quarter turns, lines) are kept apart from the picture, in pixels of
the picture as it was read, so each can be undone and a line keeps its place. A picture is
edited with at most 4096 x 3072 pixels and 4096 a side (about 50 MB); a larger one is
scaled down while it is read. The viewer reads at most 4096 a side too. A second finger
takes back the line the first one began.

**2.** `PendingAttachment.original` holds the picture as it was picked and the steps. An
edit gives the file a new ID, so a copy that was stored before is not sent in its place.
Done without any step left is the original again. A JPEG stays a JPEG and a PNG a PNG; a
PNG over the upload limit (11 MiB) becomes a JPEG, and what is still too large is scaled
down. A WebP becomes a JPEG, or a PNG when it is transparent. Flutter writes only PNG, so
`composer/jpeg.dart` is a small baseline JPEG writer (12 megapixels in about 0.3 s, 0.5 s
on the Web); it writes the picture and no metadata. A GIF, PNG or WebP that moves has no
"Edit".
