# 08 Pictures can be cropped and colours chosen freely

Status: ready-for-agent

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
