@Tags(['golden'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_avatar_adapter.dart';
import 'package:pirc_app/src/chat/pot_conversation_screen.dart';
import 'package:pirc_app/src/chat/pot_form.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/platform/files.dart';
import 'package:pirc_app/src/web_cjk_fonts.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/chat_fixtures.dart';
import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

/// G2 appearance acceptance on the real screens, with controlled F facts
/// from [potAvatarFakesProvider] only. The English matrix covers every
/// screen at 375 / 700 / 1000 / 1300, light and dark. zh-TW uses a
/// representative phone subset (375, light and dark) for every screen.
///
/// These are review fixtures, not committed baseline images. Every case
/// runs its assertions without any capture. Setting PIRC_REVIEW_DIR to an
/// absolute directory outside the repository opts in to writing the PNG
/// there for visual review; leaving it unset writes nothing and needs no
/// image file.
///
/// `loadGoldenFonts` keeps one text font per test file. This file loads the
/// default SF faces and registers the CJK font as a fallback family, so
/// English keeps its normal metrics and zh-TW renders real glyphs.
const _dm = '/chat?open=pot:p-butler';
const _group = '/chat?open=t-mobile';
const _profile = '/chat?open=pot:p-butler&side=profile';
const _settings = '/chat?open=settings:p-butler';
const _receivedAt = Duration(milliseconds: 270);

final _butlerColor = PircPot.paletteDefault[3];
final _testerColor = PircPot.paletteDefault[1];
final _researcherColor = PircPot.paletteDefault[0];
final _orbitColor = PircPot.paletteDefault[4];
final _travelColor = PircPot.paletteMono[2];

PotAvatarFake _creature(
  String shapeId,
  int seed,
  Color color,
  PotMood mood, {
  int? phaseSeed,
}) => PotAvatarFake(
  mode: PotMode.creature,
  shapeId: shapeId,
  seed: seed,
  color: color,
  mood: mood,
  phaseSeed: phaseSeed,
);

PotAvatarFake _butler(PotMood mood) =>
    _creature('cat', 11, _butlerColor, mood, phaseSeed: 3);

/// The edit preview takes its colour from the draft's selected swatch, so
/// the controlled fake supplies only the shape and mood.
PotAvatarFake _butlerFromDraft(PotMood mood) => PotAvatarFake(
  mode: PotMode.creature,
  shapeId: 'cat',
  seed: 11,
  mood: mood,
  phaseSeed: 3,
);

PotAvatarFake _tester(PotMood mood) =>
    _creature('pudding', 1, _testerColor, mood, phaseSeed: 5);

PotAvatarFake _researcher(PotMood mood) =>
    _creature('sprout', 48, _researcherColor, mood, phaseSeed: 7);

PotAvatarFake _orbit(PotMood mood) =>
    _creature('flower', 7, _orbitColor, mood, phaseSeed: 11);

PotAvatarFake _travel(PotMood mood, {PotBadge? badge}) => PotAvatarFake(
  mode: PotMode.solid,
  shapeId: 'hexagon',
  seed: 9,
  color: _travelColor,
  mood: mood,
  badge: badge,
  phaseSeed: 13,
  showInitial: true,
);

/// Same controlled appearance as the live slot, but with every live fact
/// poisoned: history must resolve to static identity only.
PotAvatarFake _history(PotAvatarFake appearance, PotMood poison) =>
    PotAvatarFake(
      mode: appearance.mode,
      shapeId: appearance.shapeId,
      seed: appearance.seed,
      color: appearance.color,
      showInitial: appearance.showInitial,
      phaseSeed: appearance.phaseSeed,
      mood: poison,
      badge: PotBadge.typing,
      expression: 'question',
      animate: true,
      statusLabel: 'Thinking',
    );

Map<PotAvatarSlot, PotAvatarFake> _fakes({
  PotMood dmMood = PotMood.received,
  PotMood profileMood = PotMood.idle,
}) => {
  // List: varied F shapes, palette colours, states and one solid source.
  PotAvatarSlot('p-butler', PotSurface.list): _butler(PotMood.idle),
  PotAvatarSlot('p-tester', PotSurface.list): _tester(PotMood.working),
  PotAvatarSlot('p-research', PotSurface.list): _researcher(PotMood.idle),
  PotAvatarSlot('p-orbit', PotSurface.list): _orbit(PotMood.waiting),
  PotAvatarSlot('p-travel', PotSurface.list): _travel(
    PotMood.off,
    badge: PotBadge.off,
  ),
  // Group stacks in the list and group header.
  PotAvatarSlot('p-butler', PotSurface.group): _butler(PotMood.replying),
  PotAvatarSlot('p-research', PotSurface.group): _researcher(PotMood.idle),
  PotAvatarSlot('p-tester', PotSurface.group): _tester(PotMood.idle),
  PotAvatarSlot('p-travel', PotSurface.group): _travel(PotMood.idle),
  // DM header, profile and pot form previews.
  PotAvatarSlot('p-butler', PotSurface.dm): _butler(dmMood),
  PotAvatarSlot('p-butler', PotSurface.profile): _butler(profileMood),
  // History: same shapes and colours, live facts ignored.
  PotAvatarSlot('p-butler', PotSurface.history): _history(
    _butler(PotMood.idle),
    PotMood.thinking,
  ),
  PotAvatarSlot('p-tester', PotSurface.history): _history(
    _tester(PotMood.idle),
    PotMood.replying,
  ),
  PotAvatarSlot('p-research', PotSurface.history): _history(
    _researcher(PotMood.idle),
    PotMood.thinking,
  ),
  PotAvatarSlot('p-orbit', PotSurface.history): _history(
    _orbit(PotMood.idle),
    PotMood.received,
  ),
  PotAvatarSlot('p-travel', PotSurface.history): _history(
    _travel(PotMood.idle),
    PotMood.working,
  ),
};

/// Representative zh-TW label checks for the screens; the goldens also
/// carry the localized UI around each controlled avatar.
const _screens = <_ScreenCase>[
  _ScreenCase('list', '/chat', _listGateway, _defaultFakes),
  _ScreenCase('dm', _dm, _dmGateway, _defaultFakes),
  _ScreenCase('group', _group, _groupGateway, _defaultFakes),
  _ScreenCase('profile', _profile, _profileGateway, _profileFakes),
  _ScreenCase('edit', _settings, _profileGateway, _editFakes),
];

class _ScreenCase {
  const _ScreenCase(this.name, this.location, this.gateway, this.fakes);

  final String name;
  final String location;
  final FakeGateway Function() gateway;
  final Map<PotAvatarSlot, PotAvatarFake> Function() fakes;
}

Map<PotAvatarSlot, PotAvatarFake> _defaultFakes() => _fakes();

FakeGateway _listGateway() {
  final fixture = ChatFixture();
  fixture.pots.add(potJson('p-orbit', 'Orbit', color: 5, intro: 'Planning'));
  fixture.threads.add(
    threadJson(
      't-orbit',
      pots: const ['p-orbit'],
      last: lastJson('Draft for review', at(10, 15), authorId: 'p-orbit'),
    ),
  );
  return fixture.install();
}

FakeGateway _dmGateway() => ConversationFixture().install();

FakeGateway _groupGateway() => GroupFixture().install();

FakeGateway _profileGateway() => PotProfileFixture().install();

Map<PotAvatarSlot, PotAvatarFake> _profileFakes() =>
    _fakes(profileMood: PotMood.waiting);

Map<PotAvatarSlot, PotAvatarFake> _editFakes() => {
  ..._fakes(profileMood: PotMood.idle),
  PotAvatarSlot('p-butler', PotSurface.profile): _butlerFromDraft(PotMood.idle),
};

Saved _saved(String language, ThemeMode mode) => Saved(
  prefs: {
    PrefKeys.gatewayUrl: 'https://gateway.test/',
    PrefKeys.language: language,
    PrefKeys.appearance: mode.name,
  },
);

bool _fontsLoaded = false;

Future<void> _loadFonts(WidgetTester tester) async {
  if (_fontsLoaded) return;
  await tester.runAsync(() async {
    await loadGoldenFonts();
    final bytes = await File(cjkGoldenFont).readAsBytes();
    await (FontLoader(
      'PircGoldenCjk',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });
  _fontsLoaded = true;
}

/// Supplies the loaded CJK face as the theme's font fallback.
class _GoldenCjkFonts extends WebCjkFontsController {
  @override
  WebCjkFontsState build() => const WebCjkFontsState(
    families: ['PircGoldenCjk'],
    labelReady: true,
    uiReady: true,
    fullReady: true,
  );
}

List _overrides(Map<PotAvatarSlot, PotAvatarFake> fakes) => [
  potAvatarFakesProvider.overrideWithValue(fakes),
  webCjkFontsProvider.overrideWith(() => _GoldenCjkFonts()),
  clockProvider.overrideWithValue(() => fixedNow),
];

const _reviewDirEnv = 'PIRC_REVIEW_DIR';

Directory? _reviewDirectory() {
  final raw = Platform.environment[_reviewDirEnv]?.trim();
  if (raw == null || raw.isEmpty) return null;
  final directory = Directory(raw);
  if (!directory.isAbsolute) {
    throw StateError(
      '$_reviewDirEnv must be an absolute path outside the repository: $raw',
    );
  }
  final root = _repositoryRoot();
  if (root != null) {
    final target = _trimSlash(
      directory.absolute.uri.normalizePath().toFilePath(),
    );
    final repository = _trimSlash(
      root.absolute.uri.normalizePath().toFilePath(),
    );
    if (target == repository || target.startsWith('$repository/')) {
      throw StateError('$_reviewDirEnv must be outside the repository: $raw');
    }
  }
  return directory;
}

String _trimSlash(String path) {
  var value = path;
  while (value.length > 1 && value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}

Directory? _repositoryRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    if (File('${dir.path}/.git').existsSync() ||
        Directory('${dir.path}/.git').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) return null;
    dir = parent;
  }
}

/// Writes an opt-in review PNG to [PIRC_REVIEW_DIR]. With the variable unset
/// this is a no-op, so the test still checks all controlled facts and timing
/// without referring to a missing baseline file.
Future<void> _captureReview(WidgetTester tester, String name) async {
  final directory = _reviewDirectory();
  if (directory == null) return;
  final element = tester.element(find.byType(MaterialApp));
  await tester.runAsync(() async {
    await directory.create(recursive: true);
    final resolved = await captureImage(element);
    try {
      final bytes = await resolved.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        throw StateError('Could not encode review image $name.png');
      }
      final file = File('${directory.path}/$name.png');
      await file.writeAsBytes(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        flush: true,
      );
    } finally {
      resolved.dispose();
    }
  });
}

PircPotAvatar _rowAvatar(WidgetTester tester, String title) =>
    tester.widget<PircPotAvatar>(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is ChatRow && w.title == title),
        matching: find.byType(PircPotAvatar),
      ),
    );

void _expectListFacts(WidgetTester tester) {
  final testerAvatar = _rowAvatar(tester, 'Tester');
  expect(testerAvatar.surface, PotSurface.list);
  expect(testerAvatar.mode, PotMode.creature);
  expect(testerAvatar.shapeId, 'pudding');
  expect(testerAvatar.seed, 1);
  expect(testerAvatar.color, _testerColor);
  expect(testerAvatar.presentation.mood, PotMood.working);

  final researcher = _rowAvatar(tester, 'Researcher');
  expect(researcher.mode, PotMode.creature);
  expect(researcher.shapeId, 'sprout');
  expect(researcher.seed, 48);
  expect(researcher.color, _researcherColor);

  final orbit = _rowAvatar(tester, 'Orbit');
  expect(orbit.shapeId, 'flower');
  expect(orbit.color, _orbitColor);
  expect(orbit.presentation.mood, PotMood.waiting);

  final butler = _rowAvatar(tester, 'Butler');
  expect(butler.shapeId, 'cat');
  expect(butler.color, _butlerColor);

  final travel = _rowAvatar(tester, 'Travel buddy');
  expect(travel.mode, PotMode.solid);
  expect(travel.shapeId, 'hexagon');
  expect(travel.color, _travelColor);
  expect(travel.presentation.mood, PotMood.off);
  expect(travel.presentation.badge, PotBadge.off);

  final groupFaces = tester
      .widgetList<PircPotAvatar>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is ChatRow && w.title == 'Mobile team',
          ),
          matching: find.byType(PircPotAvatar),
        ),
      )
      .toList();
  expect(groupFaces, hasLength(2));
  expect({for (final face in groupFaces) face.shapeId}, {'cat', 'sprout'});
  expect([
    for (final face in groupFaces) face.surface,
  ], everyElement(PotSurface.group));
}

void _expectStaticHistory(WidgetTester tester, Set<String> shapes) {
  final avatars = tester
      .widgetList<PircPotAvatar>(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is Bubble && !w.mine),
          matching: find.byType(PircPotAvatar),
        ),
      )
      .toList();
  expect(avatars, isNotEmpty);
  expect({for (final avatar in avatars) avatar.shapeId}, shapes);
  for (final avatar in avatars) {
    expect(avatar.surface, PotSurface.history);
    expect(avatar.presentation.mood, PotMood.idle);
    expect(avatar.presentation.badge, isNull);
    expect(avatar.presentation.expression, isNull);
    expect(avatar.presentation.animate, isFalse);
    expect(avatar.statusLabel, isEmpty);
  }
}

void _expectDmFacts(WidgetTester tester) {
  final header = tester.widget<PircPotAvatar>(
    find.descendant(
      of: find.byType(ThreadHeader),
      matching: find.byType(PircPotAvatar),
    ),
  );
  expect(header.surface, PotSurface.dm);
  expect(header.mode, PotMode.creature);
  expect(header.name, 'Butler');
  expect(header.shapeId, 'cat');
  expect(header.seed, 11);
  expect(header.color, _butlerColor);
  expect(header.presentation.mood, PotMood.received);
  _expectStaticHistory(tester, {'cat'});
}

void _expectGroupFacts(WidgetTester tester) {
  final headerFaces = tester
      .widgetList<PircPotAvatar>(
        find.descendant(
          of: find.byType(ThreadHeader),
          matching: find.byType(PircPotAvatar),
        ),
      )
      .toList();
  expect(headerFaces, hasLength(2));
  expect({for (final face in headerFaces) face.shapeId}, {'cat', 'sprout'});
  expect([
    for (final face in headerFaces) face.surface,
  ], everyElement(PotSurface.group));
  expect({
    for (final face in headerFaces) face.presentation.mood,
  }, contains(PotMood.replying));
  _expectStaticHistory(tester, {'cat', 'sprout', 'pudding'});
}

void _expectProfileFacts(WidgetTester tester) {
  final avatar = tester.widget<PircPotAvatar>(
    find.descendant(
      of: find.byType(ProfileHeader),
      matching: find.byType(PircPotAvatar),
    ),
  );
  expect(avatar.surface, PotSurface.profile);
  expect(avatar.mode, PotMode.creature);
  expect(avatar.shapeId, 'cat');
  expect(avatar.seed, 11);
  expect(avatar.color, _butlerColor);
  expect(avatar.diameter, AvatarSize.lg.diameter);
  expect(avatar.presentation.mood, PotMood.waiting);
}

void _expectEditFacts(WidgetTester tester) {
  expect(find.byType(AvatarPicker), findsOneWidget);
  final previews = tester
      .widgetList<PircPotAvatar>(
        find.descendant(
          of: find.byType(PotLookForm),
          matching: find.byType(PircPotAvatar),
        ),
      )
      .toList();
  expect(previews, hasLength(2));
  expect([for (final preview in previews) preview.diameter], [88.0, 28.0]);
  final selectedSwatch = tester.widget<AvatarSwatch>(
    find.byKey(const ValueKey('swatch-1')),
  );
  expect(selectedSwatch.selected, isTrue);
  expect(selectedSwatch.color, potPaletteColor(1));
  for (final preview in previews) {
    expect(preview.surface, PotSurface.profile);
    expect(preview.mode, PotMode.creature);
    expect(preview.shapeId, 'cat');
    expect(preview.seed, 11);
    expect(preview.color, selectedSwatch.color);
    expect(preview.presentation.mood, PotMood.idle);
  }
}

void _expectScreen(String name, WidgetTester tester) {
  switch (name) {
    case 'list':
      _expectListFacts(tester);
    case 'dm':
      _expectDmFacts(tester);
    case 'group':
      _expectGroupFacts(tester);
    case 'profile':
      _expectProfileFacts(tester);
    case 'edit':
      _expectEditFacts(tester);
  }
}

Future<void> _captureScreen(
  WidgetTester tester,
  _ScreenCase screen, {
  required double width,
  required ThemeMode mode,
  required String language,
}) async {
  await _loadFonts(tester);
  await pumpApp(
    tester,
    gateway: screen.gateway(),
    width: width,
    height: goldenHeight(width),
    location: screen.location,
    saved: _saved(language, mode),
    overrides: _overrides(screen.fakes()),
    reduceMotion: true,
  );
  _expectScreen(screen.name, tester);
  final suffix = language == 'zh-TW' ? '_zh' : '';
  await _captureReview(
    tester,
    'pot_avatar_${screen.name}${suffix}_${width.toInt()}_${mode.name}',
  );
}

Future<Uint8List> _landscape() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xffcddfec), BlendMode.src);
  canvas.drawCircle(
    const Offset(305, 84),
    32,
    Paint()..color = const Color(0xfff3ce75),
  );
  canvas.drawCircle(
    const Offset(100, 550),
    380,
    Paint()..color = const Color(0xff97bfa9),
  );
  canvas.drawCircle(
    const Offset(390, 530),
    340,
    Paint()..color = const Color(0xff497769),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(480, 320);
  picture.dispose();
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

Future<void> _waitForRoute(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  for (var i = 0; i < 100 && target.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
  expect(target, findsOneWidget);
}

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    appTest('appearance editor crop and save ${mode.name}', (tester) async {
      await _loadFonts(tester);
      final bytes = (await tester.runAsync(_landscape))!;
      final fixture = PotProfileFixture();
      final gateway = fixture.install();
      ((gateway.capabilities['features'] as Map)['pots'] as Map)['version'] = 2;
      gateway.json['POST /api/images'] = (request) => {
        'imageId': request.query['role'],
      };
      await pumpApp(
        tester,
        gateway: gateway,
        files: FakeFilesPlatform(
          picks: [
            FilePick(
              files: [
                PickedFile(
                  name: 'hill.png',
                  mimeType: 'image/png',
                  bytes: bytes,
                ),
              ],
            ),
          ],
        ),
        width: 375,
        height: 812,
        location: _settings,
        saved: _saved('zh-TW', mode),
        overrides: _overrides({}),
        reduceMotion: true,
      );
      Future<void> tap(String key) async {
        final button = find.byKey(ValueKey(key));
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await tap('pot-edit-look');
      await tap('pot-look-mode-image');
      await tester.tap(find.byKey(const ValueKey('pot-look-image-choose')));
      await _waitForRoute(tester, 'pot-crop-screen');
      tester
          .widget<Slider>(find.byKey(const ValueKey('pot-crop-brightness')))
          .onChanged!(22);
      tester
          .widget<Slider>(find.byKey(const ValueKey('pot-crop-zoom')))
          .onChanged!(2.1);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      await _captureReview(tester, 'crop_${mode.name}');
      await tester.tap(find.byKey(const ValueKey('pot-crop-done')));
      await _waitForRoute(tester, 'pot-look-image-change');
      await tap('pot-look-done');
      expect(gateway.sent('POST', '/api/images'), isEmpty);
      await tap('save-look');
      final uploads = gateway.sent('POST', '/api/images');
      expect(uploads.map((r) => r.query['role']), ['original', 'thumbnail']);
      expect(uploads.first.bytes, bytes);
      final profile = fixture.patches.single['profile'] as Map;
      final image = (profile['appearance'] as Map)['image'] as Map;
      expect(image['scale'], 2.1);
      expect(image['brightness'], 22);
      expect(image['original'], 'original');
      expect(image['thumbnail'], 'thumbnail');
    }, tags: const ['golden']);
  }
  for (final width in goldenWidths) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      appTest('appearance editor ${width.toInt()} ${mode.name}', (
        tester,
      ) async {
        await _loadFonts(tester);
        final fixture = PotProfileFixture();
        (fixture.pot['profile'] as Map)['appearance'] = {
          'kind': 'creature',
          'shape': 'cat',
          'swatch': 8,
        };
        final gateway = fixture.install();
        ((gateway.capabilities['features'] as Map)['pots'] as Map)['version'] =
            2;
        await pumpApp(
          tester,
          gateway: gateway,
          width: width,
          height: goldenHeight(width),
          location: _settings,
          saved: _saved(width <= 375 ? 'zh-TW' : 'en', mode),
          overrides: _overrides({}),
          reduceMotion: true,
        );
        final entry = find.byKey(const ValueKey('pot-edit-look'));
        final sample = find.descendant(
          of: find.byType(PotLookForm),
          matching: find.byType(PircPotAvatar),
        );
        final avatar = tester.widget<PircPotAvatar>(sample.first);
        expect(avatar.shapeId, 'cat');
        expect(avatar.color, PircPot.paletteDefault.last);
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(entry, findsNothing);
        await _captureReview(tester, 'editor_${width.toInt()}_${mode.name}');
        final more = find.byKey(const ValueKey('pot-look-more-shapes'));
        await tester.ensureVisible(more);
        await tester.pumpAndSettle();
        await tester.tap(more);
        await tester.pumpAndSettle();
        if (width >= 1000) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
        }
        expect(
          find.byKey(const ValueKey('pot-look-shape-sheet')),
          findsOneWidget,
        );
        await _captureReview(tester, 'grid_${width.toInt()}_${mode.name}');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(entry, findsOneWidget);
        expect(gateway.sent('PATCH', '/api/pots/p-butler'), isEmpty);
        expect(gateway.sent('POST', '/api/images'), isEmpty);
      }, tags: const ['golden']);
    }
  }
  group('pot avatar acceptance', () {
    for (final screen in _screens) {
      for (final width in goldenWidths) {
        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          appTest(
            'pot avatar ${screen.name} en ${width.toInt()} ${mode.name}',
            (tester) => _captureScreen(
              tester,
              screen,
              width: width,
              mode: mode,
              language: 'en',
            ),
            tags: const ['golden'],
          );
        }
      }
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        appTest(
          'pot avatar ${screen.name} zh-TW 375 ${mode.name}',
          (tester) => _captureScreen(
            tester,
            screen,
            width: 375,
            mode: mode,
            language: 'zh-TW',
          ),
          tags: const ['golden'],
        );
      }
    }

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      appTest('pot avatar dm received 270ms en 375 ${mode.name}', (
        tester,
      ) async {
        await _loadFonts(tester);
        await pumpApp(
          tester,
          gateway: _dmGateway(),
          width: 375,
          height: goldenHeight(375),
          location: _dm,
          saved: _saved('en', mode),
          overrides: _overrides(_fakes()),
          settle: false,
        );
        final headerAvatar = find.descendant(
          of: find.byType(ThreadHeader),
          matching: find.byType(PircPotAvatar),
        );
        for (
          var frame = 0;
          frame < 20 && headerAvatar.evaluate().isEmpty;
          frame++
        ) {
          await tester.pump();
        }
        expect(headerAvatar, findsOneWidget);
        final avatar = tester.widget<PircPotAvatar>(headerAvatar);
        expect(avatar.surface, PotSurface.dm);
        expect(avatar.shapeId, 'cat');
        expect(avatar.presentation.mood, PotMood.received);
        expect(avatar.presentation.animate, isTrue);
        _expectStaticHistory(tester, {'cat'});

        // Fixed time: first build at 0 ms, then exactly 270 ms into the
        // received state. No settle is used because the state is moving.
        await tester.pump(_receivedAt);
        await _captureReview(
          tester,
          'pot_avatar_dm_received_270_375_${mode.name}',
        );
      }, tags: const ['golden']);
    }
  });
}
