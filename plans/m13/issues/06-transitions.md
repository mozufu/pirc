# 06 One way of moving between pages

Status: resolved

Blocked by: 05

## 1. Some pages slide, some jump, some fade

**Now.** Side pages (Work panels, pot profile, group info) have no animation below 600
px; `/pair`, `/upgrade`, `/signed-out` and the terminal use Material's default; about a
dozen dialogs use Flutter's fade. The `enter` curve starts very fast with a long tail
and `exit` snaps.

**Want.** One table: full pages slide in from the right and back on phones; sheets rise;
dialogs and menus fade with a slight scale; tabs follow the finger or fade. In and out
use the same path and about 250 and 200 ms with an even curve. Reduced motion fades
only. The values are tokens.

**Done when.** A test walks through every route and overlay and fails for one without an
entry in the table. A recording of each kind for the owner before the goldens change.

**Owner checks.** The feel on the phone; this decides the final curve.

## Comments

- 2027-01-02, the owner's choice after the recordings: 250 ms in and 200 ms out, and a sheet
  slides up from the bottom by its whole height without a fade.
- The table is `PircTransition`, described in
  [controls.md](../../../docs/design/controls.md#movement-of-pages-and-overlays).
  `transitions_gate_test.dart` fails for a route or an overlay that is not in it.
- Also in the table: a picture on the whole screen only fades, and a form that fills a phone
  comes in as a page.
- Without a movement of ours: the short check of a tapped notification, the pages inside
  Flutter's own list of licences, and the list of a `<select>` in a message.
