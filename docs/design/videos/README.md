# F reference recordings index

The 2026-12-17 design handoff includes five MP4 recordings that show the F
prototype running in Chromium. The recordings are intentionally not committed to
this repository: keep this index in git and use the handoff delivery copy for
side-by-side comparison with Flutter recordings. Do not add the MP4 files to the
repository.

The five expected filenames keep the original handoff names so they can be
matched with the delivery copy:

| Filename                    | English title                                     | Flow                                                                                                                             | Compare with                                                  |
| --------------------------- | ------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------- |
| `手機-私訊流程.mp4`         | Phone - DM flow                                   | Open a DM from the list (avatar flight), send, three-dot bubble, whole message, work card, ring closing into a check, tab switch | `screenshots/F-手機/01`-`09`, `prototype/PhoneF.dc.html`      |
| `手機-群組交接.mp4`         | Phone - group handoff                             | Two pots reply together, handoff label grows under the message, receiver reacts, work completes                                  | `screenshots/F-手機/10`-`12`, `prototype/PhoneF.dc.html`      |
| `外觀-表情切換.mp4`         | Appearance - expression switching                 | Four shapes switch states and expressions in sequence; eyes morph directly between 12-point paths                                | `screenshots/F-外觀實驗室/06`, `prototype/BotsF.dc.html`      |
| `外觀-特殊形狀狀態表情.mp4` | Appearance - special shape states and expressions | Special-shape actions, the nine states and the expression library                                                                | `screenshots/F-外觀實驗室/02`-`05`, `prototype/BotsF.dc.html` |
| `動態語言.mp4`              | Motion language                                   | Demonstrates the ten motions and their timing                                                                                    | `screenshots/F-動態語言/00`-`03`, `prototype/MotionF.dc.html` |

## How to compare

1. Record the Flutter build with the same flow, light/dark mode, width and font
   scale as the reference clip.
2. Compare the intermediate frames and the end state, not only the first and last
   screenshots.
3. Mark every deliberate difference required by P72 and `plans/app-ui-f.md`, for
   example the simplified appearance editor, proactive expressions off by default,
   reduced-motion rules, long-message collapsing and the reply/work stop contract.
4. The prototype's demo delays are not backend events. Use real state from the
   Gateway or controllable fake data for acceptance tests.

See [the handoff index](../README.md) for the full F document, prototype and image
index.
