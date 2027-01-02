# 37 Small programs in Work can be operated

Status: ready-for-agent

Blocked by: 34

Decision: P106. Moved here from 0.11.1 by the owner on 2027-01-02.

## 1. A program an agent writes is only a still page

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
