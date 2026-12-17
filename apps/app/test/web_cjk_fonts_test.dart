import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/connection_screens.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/router.dart';
import 'package:pirc_app/src/settings/basic_pages.dart';
import 'package:pirc_app/src/web_cjk_fonts.dart';
import 'package:pirc_ui/pirc_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

const _uiSuffixes = [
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

String _manifest({List<String> extra = const []}) => [
  for (final suffix in [..._uiSuffixes, ...extra])
    'digest  notosanstc/v36/slice$suffix',
].join('\n');

class _FakeFontSource implements WebFontSource {
  _FakeFontSource(
    this.manifestText, {
    this.manifestGate,
    this.sliceGates = const {},
    Set<String> failOnce = const {},
    this.manifestFailures = 0,
  }) : failOnce = {...failOnce};

  final String manifestText;
  final Completer<void>? manifestGate;
  final Map<String, Completer<void>> sliceGates;
  final Set<String> failOnce;
  int manifestFailures;
  int manifestCalls = 0;
  final List<String> slices = [];
  final List<String> registered = [];

  String _suffix(String path) =>
      RegExp(r'\.\d+\.woff2$').firstMatch(path)!.group(0)!;

  @override
  Future<String> manifest() async {
    manifestCalls++;
    if (manifestFailures > 0) {
      manifestFailures--;
      throw StateError('transient manifest failure');
    }
    if (manifestGate case final gate?) await gate.future;
    return manifestText;
  }

  @override
  Future<ByteData> slice(String path) async {
    final suffix = _suffix(path);
    slices.add(suffix);
    if (failOnce.remove(suffix)) throw StateError('transient $suffix');
    if (sliceGates[suffix] case final gate?) await gate.future;
    return ByteData.sublistView(Uint8List.fromList(const [1, 2, 3]));
  }

  @override
  Future<void> registerFamily(String family, ByteData bytes) async {
    registered.add(family);
  }
}

List<Override> _webOverrides(
  _FakeFontSource source, {
  Duration timeout = const Duration(seconds: 5),
}) => [
  webFontFallbackEnabledProvider.overrideWithValue(true),
  webFontSourceProvider.overrideWithValue(source),
  webFontLoadTimeoutProvider.overrideWithValue(timeout),
];

void main() {
  test('font URLs drop an inherited query and fragment', () {
    final deepLink = Uri.parse(
      'https://gateway.test/?sample=g1#/settings/general',
    );
    final manifest = webFontUri('SHA256SUMS', base: deepLink);
    expect(manifest.toString(), 'https://gateway.test/fonts/SHA256SUMS');
    expect(manifest.query, isEmpty);
    expect(manifest.fragment, isEmpty);
    final slice = webFontUri('notosanstc/v36/face.114.woff2', base: deepLink);
    expect(
      slice.toString(),
      'https://gateway.test/fonts/notosanstc/v36/face.114.woff2',
    );
    expect(slice.query, isEmpty);
    expect(slice.fragment, isEmpty);
  });

  test('only notosanstc woff2 paths come from the manifest', () {
    expect(
      parseWebFontManifest(
        'a  roboto/v32/x.woff2\n'
        'b  notosanstc/v36/a.114.woff2\n'
        'c  notosanstc/v36/readme.txt\n'
        'no separator\n',
      ),
      ['notosanstc/v36/a.114.woff2'],
    );
  });

  test(
    'failed manifest and slices stay retryable without reloaded hits',
    () async {
      final source = _FakeFontSource(
        _manifest(),
        manifestFailures: 1,
        failOnce: {'.102.woff2'},
      );
      final container = ProviderContainer(overrides: _webOverrides(source));
      addTearDown(container.dispose);
      final fonts = container.read(webCjkFontsProvider.notifier);

      await fonts.ensureUi();
      expect(container.read(webCjkFontsProvider).uiFailed, isTrue);
      expect(source.manifestCalls, 1);

      await fonts.ensureUi();
      expect(container.read(webCjkFontsProvider).uiFailed, isTrue);
      expect(source.manifestCalls, 2);
      expect(source.slices.where((s) => s == '.102.woff2'), hasLength(1));

      await fonts.ensureUi();
      final state = container.read(webCjkFontsProvider);
      expect(state.uiReady, isTrue);
      expect(state.uiFailed, isFalse);
      expect(state.families, hasLength(_uiSuffixes.length));
      expect(source.manifestCalls, 2);
      expect(source.slices.where((s) => s == '.102.woff2'), hasLength(2));
      expect(source.slices.where((s) => s == '.28.woff2'), hasLength(1));
      expect(source.registered, hasLength(_uiSuffixes.length));
    },
  );

  test('a hung slice times out and retries later', () async {
    final gate = Completer<void>();
    final source = _FakeFontSource(
      _manifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = ProviderContainer(
      overrides: _webOverrides(
        source,
        timeout: const Duration(milliseconds: 40),
      ),
    );
    addTearDown(container.dispose);
    final fonts = container.read(webCjkFontsProvider.notifier);

    await fonts.ensureUi();
    expect(container.read(webCjkFontsProvider).uiFailed, isTrue);
    expect(container.read(webCjkFontsProvider).uiReady, isFalse);

    source.sliceGates.remove('.102.woff2');
    await fonts.ensureUi();
    expect(container.read(webCjkFontsProvider).uiReady, isTrue);
    expect(source.slices.where((s) => s == '.102.woff2'), hasLength(2));
    gate.complete();
  });

  test('background loading stops after the provider is disposed', () async {
    final source = _FakeFontSource(_manifest(extra: ['.0.woff2']));
    final container = ProviderContainer(overrides: _webOverrides(source));
    await container.read(webCjkFontsProvider.notifier).ensureUi();
    expect(container.read(webCjkFontsProvider).uiReady, isTrue);
    expect(source.slices, hasLength(_uiSuffixes.length));

    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(source.slices, hasLength(_uiSuffixes.length));
  });

  appTest('startup Chinese keeps the route mounted under the loading cover', (
    tester,
  ) async {
    final gate = Completer<void>();
    final source = _FakeFontSource(_manifest(), manifestGate: gate);
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(source),
    );
    expect(find.byType(GeneralPage), findsOneWidget);
    expect(find.byType(ConnectionFrame), findsOneWidget);
    final routeState = tester.state(find.byType(GeneralPage));
    expect(
      find.ancestor(
        of: find.byType(ConnectionFrame),
        matching: find.byWidgetPredicate(
          (widget) => widget is IgnorePointer && widget.ignoring,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byType(ConnectionFrame),
        matching: find.byWidgetPredicate(
          (widget) => widget is ExcludeSemantics && widget.excluding,
        ),
      ),
      findsOneWidget,
    );
    final progress = tester.widget<PircProgress>(find.byType(PircProgress));
    expect(progress.size, PircProgressSize.block);
    expect(progress.semanticLabel, '正在載入中文文字…');
    expect(find.text('一般'), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(PircProgress), findsNothing);
    expect(tester.state(find.byType(GeneralPage)), same(routeState));
    expect(container.read(webCjkFontsProvider).uiReady, isTrue);
    expect(find.text('一般'), findsOneWidget);
  });

  appTest('English to Chinese system locale keeps the General route', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = [const Locale('en', 'US')];
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    final gate = Completer<void>();
    final source = _FakeFontSource(
      _manifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(source),
    );
    await tester.pumpAndSettle();
    final routeState = tester.state(find.byType(GeneralPage));
    expect(container.read(webCjkFontsProvider).labelReady, isTrue);
    expect(container.read(webCjkFontsProvider).uiReady, isFalse);

    tester.platformDispatcher.localesTestValue = [const Locale('zh', 'TW')];
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'TW');
    await tester.pump();
    await tester.pump();

    expect(find.byType(GeneralPage), findsOneWidget);
    expect(tester.state(find.byType(GeneralPage)), same(routeState));
    expect(
      find.ancestor(
        of: find.byType(ConnectionFrame),
        matching: find.byWidgetPredicate(
          (widget) => widget is IgnorePointer && widget.ignoring,
        ),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<PircProgress>(find.byType(PircProgress)).size,
      PircProgressSize.block,
    );

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(PircProgress), findsNothing);
    expect(tester.state(find.byType(GeneralPage)), same(routeState));
    expect(find.text('一般'), findsOneWidget);
    expect(container.read(webCjkFontsProvider).uiReady, isTrue);
  });

  appTest('a later English tap wins over pending Chinese font loading', (
    tester,
  ) async {
    final gate = Completer<void>();
    final source = _FakeFontSource(
      _manifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(source),
    );
    await tester.pumpAndSettle();
    expect(find.text('繁體中文'), findsOneWidget);
    expect(find.byType(PircProgress), findsNothing);
    final routeState = tester.state(find.byType(GeneralPage));

    await tester.tap(find.text('繁體中文'));
    await tester.pump();
    final rowProgress = tester.widget<PircProgress>(find.byType(PircProgress));
    expect(rowProgress.size, PircProgressSize.inline);
    expect(container.read(languageProvider), isNull);

    await tester.tap(find.text('English'));
    await tester.pump();
    expect(container.read(languageProvider), 'en');
    expect(find.byType(PircProgress), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.language), 'en');

    gate.complete();
    await tester.pumpAndSettle();
    expect(container.read(languageProvider), 'en');
    expect(find.text('General'), findsOneWidget);
    expect(tester.state(find.byType(GeneralPage)), same(routeState));
    expect(prefs.getString(PrefKeys.language), 'en');
  });

  appTest('leaving General while Chinese loads does not apply it', (
    tester,
  ) async {
    final gate = Completer<void>();
    final source = _FakeFontSource(
      _manifest(),
      sliceGates: {'.102.woff2': gate},
    );
    final container = await pumpApp(
      tester,
      gateway: FakeGateway(),
      location: '/settings/general',
      reduceMotion: true,
      overrides: _webOverrides(source),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('繁體中文'));
    await tester.pump();
    expect(find.byType(PircProgress), findsOneWidget);

    container.read(routerProvider).go('/work');
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();

    expect(container.read(languageProvider), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.language), isNull);
    expect(find.byType(GeneralPage), findsNothing);
    expect(find.text('Work'), findsWidgets);
  });
}
