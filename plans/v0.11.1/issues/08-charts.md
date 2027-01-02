# 08 Interactive charts in Work

Status: ready-for-agent

Blocked by: [m13 01](../../m13/issues/01-chat-markdown.md)

Decision: P103 (extends the frozen tiers in `plans/client.md`). Programs that can be
operated moved to M13, [ticket 37](../../m13/issues/37-programs-in-work.md) (P106).

## 1. Charts cannot react

**Want.** The agent gives data, a kind of chart, sliders, choices and formulas in a
fixed format. The app draws it itself: line, bar, area, points, pie. Moving a slider
calculates again in the app. Formulas have a small fixed set of functions and a limit of
steps. "Show data" and "Save as picture". In Chat it is a still picture.

**Done when.** Tests for each kind, wrong input, too many points and endless formulas;
goldens in both themes; 60 frames a second with 2,000 points.

## 2. Pictures from small programs

**Want.** An agent runs Python in the host's sandbox, and pictures it saves can be shown
in the answer. If Python or a library is missing, the agent says what is needed.

**Done when.** A conformance test with an SVG and a PNG.
