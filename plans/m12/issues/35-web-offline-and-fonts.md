# 35 The Web app starts offline, updates, and draws text without jumps

Status: ready-for-agent

Blocked by: 32

Includes the Web performance items 7 to 12 of `plans/polish.md`. Numbers there are from
an M4 Mac; the pass line stays P75 item 11.

## 1. The first offline start after one visit or an update has no text

**Now.** The page opens but no glyph is drawn.

**Evidence.** **reported, reproduced**.

**Want.** The files needed for the first text are saved before the worker counts as
ready.

**Done when.** The browser check opens the page once, goes offline, reloads and sees the
text.

## 2. Chinese text is boxes offline, and stays so after the network returns

**Now.** This is with the interface in Chinese and the browser in another language. A
connection that accepts but does not answer hides the saved lists for up to 12 s. With
no storage left, fonts that did arrive are dropped too.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The interface's own slices are saved for the chosen language. Missing ones
load when the network returns. Saved lists show after 1 s.

**Done when.** Browser checks for the three.

## 3. One failed font slice holds back the 79 that loaded

**Evidence.** **reported, read only**.

**Want.** What loaded is used; failed ones are tried again.

**Done when.** A test fails one slice.

## 4. The filter chips cut Chinese labels on a phone's browser

**Now.** "All" (全部), "Unread" (未讀) and "Groups" (群組) are clipped while "pots" is right:
the width is measured before the Chinese font is there and is never measured again
(`filter_chips.dart`).

**Evidence.** Screenshot by the owner on `0.11.0-alpha.1`, Chrome on Android.

**Want.** Widths are measured again after fonts load, on every component that keeps
measured text (search field cancel button, `search_scaffold.dart`, included).

**Done when.** A widget test loads a font after the first frame; the strip can be
dragged with a mouse when it is wider than its place.

## 5. The gesture bar area is white in the dark theme

**Evidence.** The same screenshot. `apps/app/web/index.html` has no `theme-color` or
background.

**Want.** Both follow the theme, also when it changes.

**Done when.** A browser check reads them in both themes.

## 6. Loading fonts lays all text out again

**Now.** Changing an English browser to Chinese gives about 95 tasks over 50 ms. In the
English interface Chinese messages fetch Simplified Chinese, Korean and Japanese slices
while scrolling (40 to 60 ms, once 275 ms). A Chinese browser stops 116 to 126 ms for
the first character of another slice while typing.

**Want.** Slices are registered together, at most once a second, and only from the
family of the interface's choice.

**Done when.** `node scripts/e2e/web-perf.mjs --target desktop --locales en` and the
same for Chinese: no task over 50 ms caused by fonts while typing or scrolling. If a
remaining one cannot be avoided, the ticket says why.

## 7. The worker copies both CanvasKit builds

**Want.** Only the one the browser uses (12.8 MB together today).

**Done when.** The browser check lists the saved files.

## 8. The keyboard lays out all visible messages again

**Now.** Up to 111 ms with a CPU slowed 4 times; the first frames of a scroll reach 89
ms.

**Want.** Messages whose width did not change are not laid out again.

**Done when.** The performance script before and after.

## 9. A new version while pages are open

**Now.** If `sw.js` is published before the other files, a browser can save the home
page as a program file until the next version. A reload during the change mixes new page
and old program. An old tab writes into the new version's store, and one old tab can
block a store upgrade for good.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The worker checks each file's hash and type. Page and program come from one
version. Stores carry their version, and an old tab gives way.

**Done when.** Browser checks for each; the deployment guide says to publish `sw.js`
last.

## 10. An open page never offers the new version

**Now.** Reloading keeps the old one until all tabs are closed.

**Evidence.** **reported, reproduced**.

**Want.** "A new version is ready" with Reload, which changes all tabs.

**Done when.** A browser check.

## 11. The Web package from Nix lacks the app icon

**Now.** The build and CI report success although `assets/app_icon` is missing.

**Evidence.** **reported, read only**. Reported with the worker's file count: 52 files
instead of 54.

**Priority.** Optional: see the spec.

**Want.** The file list is compared with the declared one in the build.

**Done when.** The Nix check fails when a file is missing.
