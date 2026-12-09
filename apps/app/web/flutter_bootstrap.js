{{flutter_js}}
{{flutter_build_config}}

// Bootstrap configuration lives in this external file, never inline in
// index.html: the page's Content-Security-Policy allows no inline scripts.
_flutter.loader.load({
  // No `serviceWorkerSettings`: the app registers no service worker (Flutter's
  // generated one is disabled at build time, see tool/build_web.sh).
  config: {
    // The engine draws text with Roboto and downloads Noto slices for glyphs it
    // lacks. They come from this origin (web/fonts, tool/mirror_web_fonts.py),
    // not from fonts.gstatic.com.
    fontFallbackBaseUrl: new URL('fonts/', document.baseURI).href,
  },
});
