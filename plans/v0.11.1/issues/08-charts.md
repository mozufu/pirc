# 08 Interactive charts and small programs in Work

Status: ready-for-agent

Blocked by: [m13 01](../../m13/issues/01-chat-markdown.md)

Decision: P103 (extends the frozen tiers in `plans/client.md`), and the owner's of
2027-01-02 for section 3. Scripts in messages stay off in Chat (P75 item 1).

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

## 3. Small programs that can be operated

**Now.** HTML with a script is shown as a still page with a note, on every platform. A
program an agent writes, as a rhythm game or a calculator, cannot be used.

**Want.** In Work, and only there, such a program runs inside the answer after a tap. It
is closed off: no network, nothing of the app, the Gateway, its sign-in or other
messages, no navigation, no new window and no files. It can be stopped, and it stops by
itself when the page is left. In Chat the same program is a still picture that cannot be
started. Every platform keeps the same rules: a frame with an opaque origin on the Web, a
`WKWebView` without a store on macOS (P34), and the same on Android. Where a browser
cannot keep them, the still page stays.

**Done when.** A test for each platform that a program reaches neither the network nor the
app; a test that Chat starts none; an endless loop does not freeze the app; goldens of
the three states (still, running, stopped).

**Owner checks.** A small game with sound and touch on the phone, in the browser and on the
Mac.
