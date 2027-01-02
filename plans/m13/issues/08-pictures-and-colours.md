# 08 Pictures can be cropped and colours chosen freely

Status: resolved

Blocked by: none

Decision: P100 (changes the fixed counts of P76). One additive schema step for free
colours.

## 1. A user's or group's picture is cut to the middle

**Want.** The editor of pots (move, zoom, brightness) is used for users and groups too.
Only the result is sent, so nothing changes in the data.

**Done when.** Widget tests; a golden of the editor for each.

## 2. Eight and five colours are too few

**Want.** After the given colours comes a multicoloured field. It opens a picker with an
area, a hue bar and a field to type or paste a code (`#RRGGBB`). It works for pots
(creature and plain), users and groups. Eyes and letters get their light or dark colour
by contrast. Older apps get the nearest given colour.

**Done when.** Tests for codes, wrong input and contrast over the whole range (at least
3:1); a golden of the picker in both themes and as a sheet on phones.

## Comments

**1.** `editPotImage` has `resultOnly`: the picked file is not sent, so it may have up to
32 MiB and any size, and is scaled down to 4096 px a side while it is read. The 512 × 512
PNG goes through the same `POST /api/images` as before.

**2.** Schema 1152 adds `avatar_custom_color` beside the given colour on `pots`, `threads`
and `user_profiles`, and the same on what outlives a pot. The app sends the nearest given
colour with it (by OKLab distance); a write of the given colour alone removes the free one,
so an older app can still change it. `features.customColors` announces it, and without it
the app offers the given colours only. Random pairing and the look of a new pot stay with
the given colours.
