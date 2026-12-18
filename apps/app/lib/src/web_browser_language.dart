import 'web_browser_language_stub.dart'
    if (dart.library.js_interop) 'web_browser_language_web.dart'
    as platform;

/// The browser's primary `navigator.language`, or null outside the Web build.
String? readWebBrowserLanguage() => platform.readWebBrowserLanguage();

/// Flutter Web's pinned fallback font table prioritizes Noto Sans TC for
/// exactly these browser languages, so CanvasKit's own same-origin fallback
/// requests already stay on Traditional Chinese.
bool browserLanguagePrefersTraditionalChineseFallback(String? language) =>
    language == 'zh-TW' || language == 'zh-Hant';
