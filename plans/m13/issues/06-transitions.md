# 06 One way of moving between pages

Status: ready-for-agent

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
