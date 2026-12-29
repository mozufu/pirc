# 47 Code without a user is removed

Status: resolved

Blocked by: 46

Decision: P104. Remove only what is named here, after `git grep` shows no use.

## 1. Seven product files (1,243 lines) that only their tests use

**Now.** Six in `pirc_render`, and `CanvasFontMetricsFont.kt`.

**Evidence.** **reported, read only**.

**Want.** Removed with their tests.

**Done when.** Build and tests pass.

## 2. Three Dart packages nobody imports

**Now.** `cupertino_icons` in the app, `async` in `pirc_client`, `csslib` in
`pirc_render_document`.

**Evidence.** **reported, read only**.

**Want.** Removed.

**Done when.** `flutter pub get` and the builds.

## 3. Four prompt files under `prompts/memory` are in no program

**Evidence.** **reported, read only**.

**Want.** Removed.

**Done when.** Build.

## 4. Test cases no test reads

**Now.** Of 151 mobile parity cases 39 are read, and of 79 renderer captures 6. Count
again before removing the rest.

**Want.** Removed, and the document says what is left.

**Done when.** Tests pass.

## 5. "Allow pots to express proactively" does nothing

**Now.** P76: expressions chosen by pots are not built yet.

**Evidence.** **reported, read only**.

**Want.** The switch is hidden until they are.

**Done when.** A widget test.

## Out of scope

- `document_frame` and its helpers: P75 item 1 keeps them for a later version.

## Comments

### Reference check

1. Checked filenames, imports, exports and public symbols with `git grep`.
   The six renderer files and the Android font helper total 1,243 lines.
   Removed the tests specific to the retired code. The scroll activity test
   used only a re-export: `document_element_scroll.dart` still uses
   `NativeDocumentScrollController`, so the test imports its defining file
   directly. All four cases passed.
2. No imports in the three named packages. Removed the direct declarations.
   Only `cupertino_icons` left the workspace lockfile; other dependencies
   still need `async` and the renderer imports `csslib`.
3. Checked all four prompt names, the directory and prompt loading. The
   agent embeds tool descriptions from `prompts/tools/`. The build and
   agent tests passed without the four memory files.
4. Counted tracked inputs before removal (excluding `.gitignore`). Checked
   basenames, directory readers, interpolated paths and provenance:
   - Mobile: 38 literal Dart inputs, two more selected by theme in
     `mermaid_pie_reference_test.dart`, and `calendar.json` included by the
     Gateway. Kept the architecture oracle's named source too. Of 151,
     41 have test readers, 42 remain and 109 were removed.
   - Renderer: four captures read by renderer tests and two by document
     tests. Kept three more named by the packaged Android runtime's
     `browserOracle` records (cookies, storage and stylesheets). Of 79,
     nine remain and 70 were removed.
5. General now ends with Haptic feedback. The regression test failed on the
   old switch, then passed with the group hidden and the stored value still
   on after another setting changed. The existing goldens showed the top
   of General. Added bottom views at 375 and 1300 in both themes. Reviewed
   all four against E22's grouped settings layout: the interaction rows
   wrap on the phone, the wide column stays centered and no empty group
   follows the last switch.

### Local checks on macOS

- `flutter pub get` and lockfile enforcement passed. Analysis passed in
  the app, client, renderer and document packages. Default package suites:
  407 client, 1,056 renderer and 72 document tests passed. The separate
  tier-3 run passed 252 tests. The app's interaction and avatar checks
  passed 44 tests; 24 settings golden tests passed, and the new bottom
  views matched on comparison.
- The production Web build, unsigned macOS release build and both Android
  debug flavors passed, as did the packaged script checks and 328 standard
  debug JVM tests.
- Rust formatting, workspace Clippy, debug and release builds, the four
  agent checks, type checking and 323 Bun tests passed. `bun run check`
  stopped at `the_first_screencast_frame_shows_the_viewport` (1280 by
  713 instead of 1280 by 800), also seen before this ticket. The isolated
  browser suite passed once and failed on the same case on a later run.
  Ran the subsequent stages separately. The full conformance runner
  skips macOS.
