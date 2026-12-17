import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

const _fontBase = '/fonts/';
const _fontManifest = 'SHA256SUMS';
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

@immutable
class WebCjkFontsState {
  const WebCjkFontsState({
    this.families = const [],
    this.labelReady = false,
    this.uiReady = false,
    this.fullReady = false,
    this.failed = false,
  });

  /// Loaded private font families, passed to app text as `fontFamilyFallback`.
  final List<String> families;
  final bool labelReady;
  final bool uiReady;
  final bool fullReady;
  final bool failed;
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
/// Traditional Chinese loads the remaining slices in the background.
class WebCjkFontsController extends Notifier<WebCjkFontsState> {
  Future<List<String>>? _pathsFuture;
  final Map<int, Future<void>> _loads = {};
  final Map<int, String> _families = {};
  Set<int>? _labelIndices;
  bool _labelRequested = false;
  bool _fullRequested = false;
  bool _uiReady = false;
  bool _fullReady = false;
  bool _failed = false;
  final Completer<void> _uiCompleter = Completer<void>();

  @override
  WebCjkFontsState build() => const WebCjkFontsState();

  Future<List<String>> _paths() {
    return _pathsFuture ??= () async {
      final response = await http.get(
        Uri.base.replace(
          path: '$_fontBase$_fontManifest',
          query: null,
          fragment: null,
        ),
      );
      if (response.statusCode != 200) {
        throw StateError('Font manifest returned ${response.statusCode}');
      }
      final paths = <String>[];
      for (final line in const LineSplitter().convert(
        utf8.decode(response.bodyBytes),
      )) {
        final split = line.indexOf('  ');
        if (split < 0) continue;
        final path = line.substring(split + 2).trim();
        if (path.startsWith(_traditionalChineseRoot) &&
            path.endsWith('.woff2')) {
          paths.add(path);
        }
      }
      if (paths.isEmpty) throw StateError('Font manifest has no TC slices');
      return paths;
    }();
  }

  Future<ByteData> _fetchFont(String path) async {
    final response = await http.get(
      Uri.base.replace(path: '$_fontBase$path', query: null, fragment: null),
    );
    if (response.statusCode != 200) {
      throw StateError('Font slice $path returned ${response.statusCode}');
    }
    return ByteData.sublistView(response.bodyBytes);
  }

  Future<void> _load(int index) {
    return _loads.putIfAbsent(index, () async {
      final paths = await _paths();
      final family = 'PircWebCjk_$index';
      final loader = FontLoader(family)..addFont(_fetchFont(paths[index]));
      await loader.load();
      _families[index] = family;
    });
  }

  void _publish() {
    final ordered = _families.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    state = WebCjkFontsState(
      families: [for (final entry in ordered) entry.value],
      labelReady:
          _uiReady ||
          _fullReady ||
          (_labelIndices != null &&
              _labelIndices!.every(_families.containsKey)),
      uiReady: _uiReady,
      fullReady: _fullReady,
      failed: _failed,
    );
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
    if (!kIsWeb || _labelRequested) return;
    _labelRequested = true;
    try {
      final paths = await _paths();
      final indices = _suffixIndices(paths, _labelSliceSuffixes);
      if (indices.length != _labelSliceSuffixes.length) {
        await ensureFull();
        return;
      }
      _labelIndices = indices;
      await Future.wait(indices.map(_load));
      _publish();
    } catch (_) {
      _failed = true;
      _publish();
    }
  }

  void _completeUi() {
    if (!_uiCompleter.isCompleted) _uiCompleter.complete();
  }

  /// Loads the UI slices first and completes once the Chinese UI can paint,
  /// then loads the remaining slices in small background batches for
  /// dynamic content. Only used when the UI actually switches to Chinese.
  Future<void> ensureUi() {
    if (!kIsWeb) return Future.value();
    if (!_fullRequested) {
      _fullRequested = true;
      unawaited(_loadAll());
    }
    return _uiCompleter.future;
  }

  Future<void> ensureFull() => ensureUi();

  Future<void> _loadAll() async {
    try {
      final paths = await _paths();
      final uiIndices = _suffixIndices(paths, _uiSliceSuffixes);
      if (uiIndices.length == _uiSliceSuffixes.length) {
        await Future.wait(uiIndices.map(_load));
        _uiReady = true;
        _publish();
        _completeUi();
        final remaining = [
          for (var index = 0; index < paths.length; index++)
            if (!uiIndices.contains(index)) index,
        ];
        // Let the first Chinese frame paint before loading the remaining
        // slices for dynamic content in small batches.
        await Future<void>.delayed(const Duration(milliseconds: 250));
        for (var start = 0; start < remaining.length; start += 4) {
          final end = start + 4 < remaining.length
              ? start + 4
              : remaining.length;
          await Future.wait(remaining.sublist(start, end).map(_load));
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      } else {
        await Future.wait([
          for (var index = 0; index < paths.length; index++) _load(index),
        ]);
        _uiReady = true;
        _publish();
        _completeUi();
      }
      _fullReady = true;
      _publish();
    } catch (_) {
      _failed = true;
      _publish();
      _completeUi();
    }
  }
}

/// Applies the loaded Web CJK families as the global text fallback and starts
/// loading them when the resolved app locale is Chinese.
class WebCjkFontsScope extends ConsumerStatefulWidget {
  const WebCjkFontsScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<WebCjkFontsScope> createState() => _WebCjkFontsScopeState();
}

class _WebCjkFontsScopeState extends ConsumerState<WebCjkFontsScope> {
  bool _requestedFull = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!kIsWeb || _requestedFull) return;
    if (Localizations.localeOf(context).languageCode != 'zh') return;
    _requestedFull = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(webCjkFontsProvider.notifier).ensureFull();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return widget.child;
    final fonts = ref.watch(webCjkFontsProvider);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    if (chinese && !fonts.uiReady && !fonts.failed) {
      return ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    return widget.child;
  }
}
