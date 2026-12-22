{{flutter_js}}
{{flutter_build_config}}

// Bootstrap configuration lives in this external file, never inline in
// index.html: the page's Content-Security-Policy allows no inline scripts.
_flutter.loader.load({
  // No `serviceWorkerSettings`: Flutter's own worker is disabled at build time
  // (tool/build_web.sh). The app's worker is registered below.
  config: {
    // The engine draws text with Roboto and downloads Noto slices for glyphs it
    // lacks. They come from this origin (web/fonts, tool/mirror_web_fonts.py),
    // not from fonts.gstatic.com.
    fontFallbackBaseUrl: new URL('fonts/', document.baseURI).href,
  },
});

// The app shell's service worker (web/sw.js): it keeps this build's static files
// so the app opens with no network, and nothing else. It is registered once the
// first frame is drawn, so it never competes with the start, and a browser that
// cannot run it (plain HTTP, private mode) just goes without. A new build's
// worker waits until the pages of the old one are closed, or until Reload asks
// it to take over (lib/src/updates/web_reload.dart).
window.addEventListener(
  'flutter-first-frame',
  () => {
    if ('serviceWorker' in navigator) {
      navigator.serviceWorker
        .register('sw.js', { scope: './', updateViaCache: 'none' })
        .catch(() => {});
    }
  },
  { once: true },
);
