import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';

const _fontManifestPath = 'SHA256SUMS';
const _traditionalChineseRoot = 'notosanstc/';

/// The self-hosted Noto Sans TC slices carrying 繁, 體, 中 and 文 in the
/// native language name. The SHA256SUMS paths are read at runtime so the
/// engine's content hashes stay in one place.
const _labelSliceSuffixes = ['.114.woff2', '.118.woff2', '.119.woff2'];

/// Slice suffixes covering the CJK characters in the `zh-TW` UI copy: the
/// app catalog, Chinese literals in app/package UI code and Flutter's
/// Traditional Chinese Material localizations. They load first when the UI
/// switches to Chinese so it is usable before the remaining font slices
/// finish arriving for dynamic content.
const _uiSliceSuffixes = [
  '.28.woff2',
  '.50.woff2',
  '.54.woff2',
  '.61.woff2',
  '.65.woff2',
  '.100.woff2',
  '.101.woff2',
  '.102.woff2',
  '.103.woff2',
  '.104.woff2',
  '.105.woff2',
  '.106.woff2',
  '.107.woff2',
  '.108.woff2',
  '.109.woff2',
  '.110.woff2',
  '.111.woff2',
  '.112.woff2',
  '.113.woff2',
  '.114.woff2',
  '.115.woff2',
  '.116.woff2',
  '.117.woff2',
  '.118.woff2',
  '.119.woff2',
];

/// The same-origin URL of a self-hosted font asset, without inheriting a
/// page query or fragment (for example `?sample=g1#/settings/general`).
@visibleForTesting
Uri webFontUri(String path, {Uri? base}) =>
    (base ?? Uri.base).resolve('/fonts/$path');

@visibleForTesting
List<String> parseWebFontManifest(String manifest) {
  final paths = <String>[];
  for (final line in const LineSplitter().convert(manifest)) {
    final split = line.indexOf('  ');
    if (split < 0) continue;
    final path = line.substring(split + 2).trim();
    if (path.startsWith(_traditionalChineseRoot) && path.endsWith('.woff2')) {
      paths.add(path);
    }
  }
  return paths;
}

/// Where the Web font fallback gets its manifest and slices. Tests replace
/// this with a delayed or failing source.
abstract interface class WebFontSource {
  Future<String> manifest();
  Future<ByteData> slice(String path);
  Future<void> registerFamily(String family, ByteData bytes);
}

class HttpWebFontSource implements WebFontSource {
  const HttpWebFontSource();

  @override
  Future<String> manifest() async {
    final response = await http.get(webFontUri(_fontManifestPath));
    if (response.statusCode != 200) {
      throw StateError('Font manifest returned ${response.statusCode}');
    }
    return utf8.decode(response.bodyBytes);
  }

  @override
  Future<ByteData> slice(String path) async {
    final response = await http.get(webFontUri(path));
    if (response.statusCode != 200) {
      throw StateError('Font slice $path returned ${response.statusCode}');
    }
    return ByteData.sublistView(response.bodyBytes);
  }

  @override
  Future<void> registerFamily(String family, ByteData bytes) async {
    final loader = FontLoader(family)..addFont(Future.value(bytes));
    await loader.load();
  }
}

final webFontFallbackEnabledProvider = Provider<bool>((ref) => kIsWeb);

final webFontSourceProvider = Provider<WebFontSource>(
  (ref) => const HttpWebFontSource(),
);

final webFontLoadTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 12),
);

@immutable
class WebCjkFontsState {
  const WebCjkFontsState({
    this.families = const [],
    this.labelReady = false,
    this.uiReady = false,
    this.fullReady = false,
    this.labelFailed = false,
    this.uiFailed = false,
  });

  /// Loaded private font families, passed to app text as `fontFamilyFallback`.
  final List<String> families;
  final bool labelReady;
  final bool uiReady;
  final bool fullReady;
  final bool labelFailed;
  final bool uiFailed;
}

final webCjkFontsProvider =
    NotifierProvider<WebCjkFontsController, WebCjkFontsState>(
      WebCjkFontsController.new,
    );

/// Loads the existing self-hosted Noto Sans TC slices on the Web without
/// asking CanvasKit to choose a CJK fallback from `navigator.language`.
///
/// The [SHA256SUMS] manifest supplies the paths. The English UI loads only
/// the three slices the native language name needs; switching the app to
/// Traditional Chinese loads the UI slices first, then the remaining slices
/// in small background batches for dynamic content.
class WebCjkFontsController extends Notifier<WebCjkFontsState> {
  Future<List<String>>? _pathsFuture;
  final Map<int, Future<void>> _loads = {};
  final Map<int, String> _families = {};
  bool _labelInFlight = false;
  bool _labelReady = false;
  bool _labelFailed = false;
  bool _uiReady = false;
  bool _uiFailed = false;
  bool _fullReady = false;
  bool _backgroundInFlight = false;
  Future<void>? _uiAttempt;

  @override
  WebCjkFontsState build() => const WebCjkFontsState();

  void _publish() {
    if (!ref.mounted) return;
    final ordered = _families.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final labelReady = _labelReady || _uiReady || _fullReady;
    state = WebCjkFontsState(
      families: [for (final entry in ordered) entry.value],
      labelReady: labelReady,
      uiReady: _uiReady,
      fullReady: _fullReady,
      labelFailed: _labelFailed && !labelReady,
      uiFailed: _uiFailed && !_uiReady,
    );
  }

  Future<List<String>> _paths() {
    final cached = _pathsFuture;
    if (cached != null) return cached;
    final source = ref.read(webFontSourceProvider);
    final timeout = ref.read(webFontLoadTimeoutProvider);
    final future = () async {
      try {
        final manifest = await source.manifest().timeout(timeout);
        final paths = parseWebFontManifest(manifest);
        if (paths.isEmpty) throw StateError('Font manifest has no TC slices');
        return paths;
      } catch (_) {
        _pathsFuture = null;
        rethrow;
      }
    }();
    _pathsFuture = future;
    return future;
  }

  Future<void> _load(int index) {
    if (!ref.mounted) return Future.value();
    final existing = _loads[index];
    if (existing != null) return existing;
    final source = ref.read(webFontSourceProvider);
    final timeout = ref.read(webFontLoadTimeoutProvider);
    final future = () async {
      try {
        await _fetchAndRegister(index, source, timeout);
      } catch (_) {
        // A failed slice must stay retryable on a later attempt.
        _loads.remove(index);
        rethrow;
      }
    }();
    _loads[index] = future;
    return future;
  }

  Future<void> _fetchAndRegister(
    int index,
    WebFontSource source,
    Duration timeout,
  ) async {
    final paths = await _paths().timeout(timeout);
    final family = 'PircWebCjk_$index';
    final bytes = await source.slice(paths[index]).timeout(timeout);
    await source.registerFamily(family, bytes).timeout(timeout);
    if (!ref.mounted) return;
    _families[index] = family;
  }

  Set<int> _suffixIndices(List<String> paths, List<String> suffixes) {
    final indices = <int>{};
    for (final suffix in suffixes) {
      final index = paths.indexWhere((path) => path.endsWith(suffix));
      if (index >= 0) indices.add(index);
    }
    return indices;
  }

  /// Loads only the three slices needed by the `繁體中文` language row.
  Future<void> ensureLabel() async {
    if (!ref.mounted || !ref.read(webFontFallbackEnabledProvider)) return;
    if (_labelInFlight || _labelReady || _uiReady || _fullReady) return;
    _labelInFlight = true;
    _labelFailed = false;
    _publish();
    try {
      final timeout = ref.read(webFontLoadTimeoutProvider);
      final paths = await _paths().timeout(timeout);
      final indices = _suffixIndices(paths, _labelSliceSuffixes);
      if (indices.length != _labelSliceSuffixes.length) {
        _labelInFlight = false;
        await ensureUi();
        return;
      }
      await Future.wait(indices.map(_load));
      if (!ref.mounted) return;
      _labelInFlight = false;
      _labelReady = indices.every(_families.containsKey);
      _labelFailed = !_labelReady;
      _publish();
    } catch (_) {
      if (!ref.mounted) return;
      _labelInFlight = false;
      _labelFailed = true;
      _publish();
    }
  }

  void _completeUi(Completer<void> completer) {
    if (!completer.isCompleted) completer.complete();
  }

  /// Loads the UI slices first and completes once the Chinese UI can paint.
  /// The remaining slices load in small background batches. A failed or
  /// timed-out attempt clears its future so a later call can retry.
  Future<void> ensureUi() {
    if (!ref.mounted || !ref.read(webFontFallbackEnabledProvider)) {
      return Future.value();
    }
    if (_uiReady) {
      if (!_fullReady && !_backgroundInFlight) {
        unawaited(_startBackground());
      }
      return Future.value();
    }
    final existing = _uiAttempt;
    if (existing != null) return existing;
    _uiFailed = false;
    _publish();
    final completer = Completer<void>();
    _uiAttempt = completer.future;
    unawaited(_loadUi(completer));
    return completer.future;
  }

  Future<void> ensureFull() => ensureUi();

  Future<void> _loadUi(Completer<void> completer) async {
    try {
      final timeout = ref.read(webFontLoadTimeoutProvider);
      final paths = await _paths().timeout(timeout);
      final uiIndices = _suffixIndices(paths, _uiSliceSuffixes);
      final complete = uiIndices.length == _uiSliceSuffixes.length;
      final indices = complete
          ? uiIndices
          : {for (var index = 0; index < paths.length; index++) index};
      await Future.wait(indices.map(_load));
      if (!ref.mounted) {
        _completeUi(completer);
        return;
      }
      _uiReady = true;
      _uiFailed = false;
      _uiAttempt = null;
      if (!complete) _fullReady = true;
      _publish();
      _completeUi(completer);
      if (complete && !_fullReady) unawaited(_startBackground());
    } catch (_) {
      if (!ref.mounted) {
        _completeUi(completer);
        return;
      }
      _uiFailed = true;
      _uiReady = false;
      _uiAttempt = null;
      _publish();
      _completeUi(completer);
    }
  }

  Future<void> _startBackground() async {
    if (!ref.mounted || _backgroundInFlight || _fullReady) return;
    _backgroundInFlight = true;
    try {
      final timeout = ref.read(webFontLoadTimeoutProvider);
      final paths = await _paths().timeout(timeout);
      final uiIndices = _suffixIndices(paths, _uiSliceSuffixes);
      final remaining = [
        for (var index = 0; index < paths.length; index++)
          if (!uiIndices.contains(index)) index,
      ];
      if (remaining.isEmpty) {
        _fullReady = true;
        _publish();
        return;
      }
      // Let the first Chinese frame paint before loading dynamic-content
      // slices in small batches.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      for (var start = 0; start < remaining.length; start += 4) {
        if (!ref.mounted) return;
        final end = start + 4 < remaining.length ? start + 4 : remaining.length;
        await Future.wait(remaining.sublist(start, end).map(_load));
        if (!ref.mounted) return;
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      if (!ref.mounted) return;
      _fullReady = true;
      _publish();
    } catch (_) {
      // Successful slices stay cached; a later ensureUi retries misses.
    } finally {
      _backgroundInFlight = false;
    }
  }
}

/// Applies the loaded Web CJK families and shows a non-destructive loading
/// cover while a runtime Chinese locale waits for its first UI slices. The
/// router and connection frame always stay mounted under the cover.
class WebCjkFontsScope extends ConsumerStatefulWidget {
  const WebCjkFontsScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<WebCjkFontsScope> createState() => _WebCjkFontsScopeState();
}

class _WebCjkFontsScopeState extends ConsumerState<WebCjkFontsScope> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!ref.read(webFontFallbackEnabledProvider)) return;
    if (Localizations.localeOf(context).languageCode != 'zh') return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(webCjkFontsProvider.notifier).ensureFull());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(webFontFallbackEnabledProvider)) return widget.child;
    final fonts = ref.watch(webCjkFontsProvider);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final blocked = chinese && !fonts.uiReady && !fonts.uiFailed;
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          ignoring: blocked,
          child: ExcludeSemantics(
            excluding: blocked,
            child: TickerMode(enabled: !blocked, child: widget.child),
          ),
        ),
        if (blocked)
          Positioned.fill(
            child: AbsorbPointer(
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Center(
                  child: PircProgress(
                    size: PircProgressSize.block,
                    semanticLabel: AppLocalizations.of(context).languageLoading,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
