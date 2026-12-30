# 30 A picture can be edited before it is sent

Status: ready-for-agent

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
