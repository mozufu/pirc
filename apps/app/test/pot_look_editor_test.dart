import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_image_editor.dart';
import 'package:pirc_app/src/chat/pot_look.dart';
import 'package:pirc_app/src/chat/pot_look_editor.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

final _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

PotImageAppearance _picture({
  String original = 'orig',
  String thumbnail = 'thumb',
}) => PotImageAppearance(
  original: original,
  thumbnail: thumbnail,
  centerX: 0.4,
  centerY: 0.6,
  scale: 1.5,
  brightness: 10,
);

PotImageEdit _imageEdit({
  PotImageAppearance? composition,
  Uint8List? original,
  Uint8List? thumbnail,
}) => PotImageEdit(
  original: original ?? _onePixelPng,
  thumbnail: thumbnail ?? _onePixelPng,
  contentType: 'image/png',
  composition: composition ?? _picture(),
);

const _creature = PotAppearance.creature(swatch: 2, shape: 'blob');

PotLook _look({
  PotAppearance creature = _creature,
  int color = 1,
  PotImageAppearance? image,
  String kind = PotAppearance.creatureKind,
  PotImageEdit? edit,
}) => PotLook(
  creature: creature,
  color: color,
  image: image,
  kind: kind,
  edit: edit,
);

Widget _app({
  required Widget home,
  Locale locale = const Locale('en'),
  PircMotionPreference motion = PircMotionPreference.reduced,
  bool systemReduced = false,
  double textScale = 1,
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  theme: PircTheme.of(brightness),
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  builder: (context, child) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: systemReduced,
      ),
      child: PircMotionScope(preference: motion, child: child!),
    );
  },
  home: home,
);

Future<void> _pumpEditor(
  WidgetTester tester, {
  PotLook? initial,
  String name = 'Butler',
  Future<PotLook?> Function(BuildContext, PotLook)? editImage,
  ImageProvider? Function(PotLook)? picture,
  Locale locale = const Locale('en'),
  PircMotionPreference motion = PircMotionPreference.reduced,
  bool systemReduced = false,
  double textScale = 1,
  double width = 375,
  double height = 812,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _app(
      locale: locale,
      motion: motion,
      systemReduced: systemReduced,
      textScale: textScale,
      home: PotLookEditor(
        initial: initial ?? _look(),
        name: name,
        editImage: editImage ?? (_, _) async => null,
        picture: picture ?? (_) => null,
      ),
    ),
  );
  await tester.pump();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

PircPotAvatar _preview(WidgetTester tester) => tester.widget<PircPotAvatar>(
  find.byKey(const ValueKey('pot-look-preview')),
);

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openShapes(WidgetTester tester) async {
  await _tapKey(tester, 'pot-look-more-shapes');
  await tester.pumpAndSettle();
}

void main() {
  group('PotLookEditor appearance controls', () {
    testWidgets('offers eight creature colors and updates the preview', (
      tester,
    ) async {
      await _pumpEditor(tester, initial: _look());
      expect(_preview(tester).mode, PotMode.creature);
      expect(_preview(tester).color, PircPot.paletteDefault[1]);
      expect(_preview(tester).shapeId, 'blob');
      expect(_preview(tester).diameter, 88);

      for (var color = 1; color <= 8; color++) {
        expect(_key('pot-look-color-$color'), findsOneWidget);
      }
      expect(_key('pot-look-color-9'), findsNothing);

      await _tapKey(tester, 'pot-look-color-5');
      expect(_preview(tester).color, PircPot.paletteDefault[4]);
      expect(_preview(tester).shapeId, 'blob');
      await _unmount(tester);
    });

    testWidgets('shows every basic shape directly and all 20 plus random in '
        'the grid sheet', (tester) async {
      await _pumpEditor(tester, initial: _look());
      for (final shape in PircPotGeometry.shapes) {
        if (shape.kind == PircPotShapeKind.basic) {
          expect(_key('pot-look-shape-${shape.id}'), findsOneWidget);
        }
      }
      expect(_key('pot-look-shape-random'), findsOneWidget);
      // Special shapes live behind More shapes until one is selected.
      expect(_key('pot-look-shape-cat'), findsNothing);

      await _openShapes(tester);
      for (final shape in PircPotGeometry.shapes) {
        expect(_key('pot-look-sheet-shape-${shape.id}'), findsOneWidget);
      }
      expect(_key('pot-look-sheet-shape-random'), findsOneWidget);

      await _tapKey(tester, 'pot-look-sheet-shape-cat');
      await tester.pumpAndSettle();
      expect(_key('pot-look-shape-sheet'), findsNothing);
      expect(_preview(tester).shapeId, 'cat');
      expect(_key('pot-look-shape-cat'), findsOneWidget);
      expect(find.text('Cat ears'), findsWidgets);
      await _unmount(tester);
    });

    testWidgets('random shape has a stored seed and Shuffle changes only it', (
      tester,
    ) async {
      await _pumpEditor(tester, initial: _look());
      await _openShapes(tester);
      await _tapKey(tester, 'pot-look-sheet-shape-random');
      await tester.pumpAndSettle();
      expect(_preview(tester).shapeId, 'random');
      final firstSeed = _preview(tester).seed;
      expect(firstSeed, greaterThanOrEqualTo(0));
      expect(firstSeed, lessThanOrEqualTo(0xFFFFFFFF));
      expect(_key('pot-look-shuffle'), findsOneWidget);

      await _tapKey(tester, 'pot-look-shuffle');
      final secondSeed = _preview(tester).seed;
      expect(secondSeed, isNot(firstSeed));
      expect(_preview(tester).shapeId, 'random');
      expect(_preview(tester).color, PircPot.paletteDefault[1]);
      await _unmount(tester);
    });

    testWidgets('switching sources keeps the creature and solid color drafts', (
      tester,
    ) async {
      await _pumpEditor(
        tester,
        initial: _look(
          creature: const PotAppearance.creature(swatch: 3, shape: 'cat'),
          color: 2,
        ),
      );
      expect(_preview(tester).mode, PotMode.creature);
      expect(_preview(tester).color, PircPot.paletteDefault[2]);
      expect(_preview(tester).shapeId, 'cat');

      await _tapKey(tester, 'pot-look-mode-color');
      expect(_preview(tester).mode, PotMode.solid);
      expect(_preview(tester).shapeId, 'circle');
      expect(_preview(tester).color, PircPot.paletteMono[1]);
      expect(_preview(tester).showInitial, isTrue);
      for (var color = 1; color <= 5; color++) {
        expect(_key('pot-look-solid-color-$color'), findsOneWidget);
      }
      await _tapKey(tester, 'pot-look-solid-color-4');
      expect(_preview(tester).color, PircPot.paletteMono[3]);

      await _tapKey(tester, 'pot-look-mode-creature');
      expect(_preview(tester).mode, PotMode.creature);
      expect(_preview(tester).color, PircPot.paletteDefault[2]);
      expect(_preview(tester).shapeId, 'cat');

      await _tapKey(tester, 'pot-look-mode-color');
      expect(_preview(tester).color, PircPot.paletteMono[3]);
      await _unmount(tester);
    });

    testWidgets('image source asks the parent to edit and shows its look', (
      tester,
    ) async {
      final calls = <PotLook>[];
      final provider = MemoryImage(_onePixelPng);
      var pictureCalls = 0;
      await _pumpEditor(
        tester,
        initial: _look(color: 4),
        picture: (look) {
          pictureCalls++;
          return look.kind == PotAppearance.imageKind &&
                  (look.image != null || look.edit != null)
              ? provider
              : null;
        },
        editImage: (context, look) async {
          calls.add(look);
          return look.copyWith(
            kind: PotAppearance.imageKind,
            image: _picture(),
            edit: _imageEdit(),
          );
        },
      );
      await _tapKey(tester, 'pot-look-mode-image');
      expect(_preview(tester).mode, PotMode.image);
      expect(_key('pot-look-image-choose'), findsOneWidget);

      await _tapKey(tester, 'pot-look-image-choose');
      expect(calls, hasLength(1));
      expect(calls.single.kind, PotAppearance.imageKind);
      expect(calls.single.color, 4);
      expect(_preview(tester).mode, PotMode.image);
      expect(_preview(tester).image, same(provider));
      expect(_key('pot-look-image-change'), findsOneWidget);
      expect(pictureCalls, greaterThan(0));

      await _tapKey(tester, 'pot-look-image-remove');
      expect(_preview(tester).mode, PotMode.creature);
      expect(_preview(tester).image, isNull);
      await _tapKey(tester, 'pot-look-mode-image');
      expect(_key('pot-look-image-choose'), findsOneWidget);
      expect(
        tester.widget<TextButton>(_key('pot-look-done')).onPressed,
        isNull,
      );
      await _unmount(tester);
    });

    testWidgets('a cancelled or failed image edit keeps the preview and '
        'editing', (tester) async {
      await _pumpEditor(
        tester,
        initial: _look(),
        editImage: (_, _) async => null,
      );
      await _tapKey(tester, 'pot-look-mode-image');
      await _tapKey(tester, 'pot-look-image-choose');
      expect(_preview(tester).mode, PotMode.image);
      expect(_key('pot-look-image-choose'), findsOneWidget);
      expect(_key('pot-look-image-error'), findsNothing);

      await _unmount(tester);
      await _pumpEditor(
        tester,
        initial: _look(),
        editImage: (_, _) async => throw StateError('picker failed'),
      );
      await _tapKey(tester, 'pot-look-mode-image');
      await _tapKey(tester, 'pot-look-image-choose');
      expect(_key('pot-look-image-error'), findsOneWidget);
      expect(find.text('Could not open the image editor.'), findsOneWidget);
      expect(_preview(tester).mode, PotMode.image);
      // Editing continues after the failure.
      await _tapKey(tester, 'pot-look-mode-creature');
      expect(_preview(tester).mode, PotMode.creature);
      await _unmount(tester);
    });
  });

  group('PotLookEditor random pairing', () {
    testWidgets('randomize changes only creature color, shape and seed and '
        'undo restores the last one', (tester) async {
      final initial = _look(
        creature: const PotAppearance.creature(swatch: 1, shape: 'blob'),
        color: 4,
        image: _picture(),
        edit: _imageEdit(),
      );
      await _pumpEditor(tester, initial: initial);
      expect(_key('pot-look-undo'), findsNothing);

      await _tapKey(tester, 'pot-look-randomize');
      expect(_key('pot-look-undo'), findsOneWidget);
      final randomColor = _preview(tester).color;
      final randomShape = _preview(tester).shapeId;
      expect(randomColor, isNot(PircPot.paletteDefault[0]));
      expect(randomShape == 'random' || randomShape != 'blob', isTrue);
      expect(_preview(tester).mode, PotMode.creature);
      if (randomShape == 'random') {
        expect(_preview(tester).seed, isNotNull);
      }

      await _tapKey(tester, 'pot-look-undo');
      expect(_key('pot-look-undo'), findsNothing);
      expect(_preview(tester).color, PircPot.paletteDefault[0]);
      expect(_preview(tester).shapeId, 'blob');
      await _unmount(tester);
    });

    testWidgets('randomize and undo work through editPotLook and return the '
        'updated look', (tester) async {
      PotLook? returned;
      var completed = false;
      final initial = _look(
        creature: const PotAppearance.creature(swatch: 1, shape: 'blob'),
        color: 4,
        image: _picture(),
        edit: _imageEdit(),
      );
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _app(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const ValueKey('open'),
                  onPressed: () async {
                    returned = await editPotLook(
                      context,
                      initial: initial,
                      name: 'Butler',
                      editImage: (_, _) async => null,
                      picture: (_) => null,
                    );
                    completed = true;
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(_key('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pot-look-editor')), findsOneWidget);

      await _tapKey(tester, 'pot-look-randomize');
      await _tapKey(tester, 'pot-look-undo');
      expect(_preview(tester).color, PircPot.paletteDefault[0]);
      expect(_preview(tester).shapeId, 'blob');

      await _tapKey(tester, 'pot-look-randomize');
      final beforeDoneColor = _preview(tester).color;
      final beforeDoneShape = _preview(tester).shapeId;
      final beforeDoneSeed = _preview(tester).seed;
      await tester.tap(_key('pot-look-done'));
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(returned, isNotNull);
      final look = returned!;
      expect(look.kind, PotAppearance.creatureKind);
      expect(look.color, 4);
      expect(look.image, initial.image);
      expect(look.edit, same(initial.edit));
      expect(look.creature.kind, PotAppearance.creatureKind);
      expect(look.creature.swatch, inInclusiveRange(1, 8));
      expect(look.creature.swatch, isNot(1));
      expect(
        look.creature.shape == PotAppearance.randomShape ||
            look.creature.shape != 'blob',
        isTrue,
      );
      if (look.creature.shape == PotAppearance.randomShape) {
        expect(look.creature.seed, isNotNull);
        expect(look.creature.seed, beforeDoneSeed);
      } else {
        expect(look.creature.seed, isNull);
      }
      expect(
        PircPot.paletteDefault[look.creature.swatch! - 1],
        beforeDoneColor,
      );
      expect(look.creature.shape, beforeDoneShape);
      expect(look.appearance, look.creature);
      await _unmount(tester);
    });

    testWidgets('solid color randomize offers undo too', (tester) async {
      await _pumpEditor(
        tester,
        initial: _look(color: 2, kind: PotAppearance.colorKind),
      );
      await _tapKey(tester, 'pot-look-randomize');
      expect(_key('pot-look-undo'), findsOneWidget);
      expect(_preview(tester).color, isNot(PircPot.paletteMono[1]));
      await _tapKey(tester, 'pot-look-undo');
      expect(_preview(tester).color, PircPot.paletteMono[1]);
      expect(_key('pot-look-undo'), findsNothing);
      await _unmount(tester);
    });
  });

  group('PotLookEditor layout and motion', () {
    testWidgets('the preview stays pinned and shrinks as the page scrolls', (
      tester,
    ) async {
      await _pumpEditor(tester, height: 560);
      expect(_preview(tester).diameter, 88);
      final scrollFinder = find.descendant(
        of: _key('pot-look-scroll'),
        matching: find.byType(Scrollable),
      );
      final scrollable = tester.state<ScrollableState>(scrollFinder.first);
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      final beforeTop = tester.getTopLeft(_key('pot-look-preview')).dy;
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
      expect(_preview(tester).diameter, lessThan(88));
      expect(_preview(tester).diameter, greaterThanOrEqualTo(40));
      expect(_key('pot-look-preview'), findsOneWidget);
      final afterTop = tester.getTopLeft(_key('pot-look-preview')).dy;
      // Pinned below the top bar, not pushed off the top of the page.
      expect(afterTop, lessThan(beforeTop));
      expect(afterTop, greaterThanOrEqualTo(56));
      expect(afterTop, lessThan(120));
      await _unmount(tester);
    });

    testWidgets('done commits once and cancel returns null', (tester) async {
      PotLook? returned;
      var calls = 0;
      Future<void> open() async {
        returned = null;
        await tester.pumpWidget(
          _app(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  key: const ValueKey('open'),
                  onPressed: () async {
                    calls++;
                    returned = await editPotLook(
                      context,
                      initial: _look(),
                      name: 'Butler',
                      editImage: (_, _) async => null,
                      picture: (_) => null,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(_key('open'));
        await tester.pumpAndSettle();
      }

      await open();
      await _tapKey(tester, 'pot-look-color-6');
      await tester.tap(_key('pot-look-cancel'));
      await tester.pumpAndSettle();
      expect(returned, isNull);
      expect(calls, 1);

      await open();
      await _tapKey(tester, 'pot-look-mode-color');
      await _tapKey(tester, 'pot-look-solid-color-2');
      await tester.tap(_key('pot-look-done'));
      await tester.pumpAndSettle();
      expect(returned, isNotNull);
      expect(returned!.kind, PotAppearance.colorKind);
      expect(returned!.color, 2);
      expect(returned!.appearance, const PotAppearance.color(2));
      await _unmount(tester);
    });

    testWidgets('system and app reduced motion remove the route animation', (
      tester,
    ) async {
      var returned = false;
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _app(
          motion: PircMotionPreference.off,
          systemReduced: false,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                key: const ValueKey('open'),
                onPressed: () async {
                  await editPotLook(
                    context,
                    initial: _look(),
                    name: 'Butler',
                    editImage: (_, _) async => null,
                    picture: (_) => null,
                  );
                  returned = true;
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(_key('open'));
      await tester.pump();
      expect(find.byKey(const ValueKey('pot-look-editor')), findsOneWidget);
      await tester.tap(_key('pot-look-cancel'));
      await tester.pump();
      expect(returned, isTrue);
      expect(find.byKey(const ValueKey('pot-look-editor')), findsNothing);
      await _unmount(tester);

      // System reduced motion wins over the app's full preference.
      await tester.pumpWidget(
        _app(
          motion: PircMotionPreference.full,
          systemReduced: true,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                key: const ValueKey('open'),
                onPressed: () async {
                  await editPotLook(
                    context,
                    initial: _look(),
                    name: 'Butler',
                    editImage: (_, _) async => null,
                    picture: (_) => null,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(_key('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('pot-look-editor')), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      await _unmount(tester);
    });

    testWidgets('accessible names, selected state and 44 px targets', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpEditor(tester, initial: _look());
      for (var color = 1; color <= 8; color++) {
        final finder = _key('pot-look-color-$color');
        expect(tester.getSize(finder).width, greaterThanOrEqualTo(44));
        expect(tester.getSize(finder).height, greaterThanOrEqualTo(44));
      }
      expect(
        tester.getSize(_key('pot-look-mode-creature')).height,
        greaterThanOrEqualTo(44),
      );
      expect(
        tester.getSize(_key('pot-look-shape-blob')).height,
        greaterThanOrEqualTo(44),
      );
      expect(
        tester.getSemantics(_key('pot-look-mode-creature')),
        isSemantics(
          label: 'Creature',
          isButton: true,
          isEnabled: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
          isFocusable: true,
          hasFocusAction: true,
        ),
      );
      expect(
        tester.getSemantics(_key('pot-look-color-2')),
        isSemantics(
          label: 'Sage',
          isButton: true,
          isEnabled: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
          isFocusable: true,
          hasFocusAction: true,
        ),
      );
      expect(find.bySemanticsLabel('Preview of Butler'), findsOneWidget);

      // Screen-reader activation picks a source.
      tester.semantics.tap(find.semantics.byLabel('Solid color'));
      await tester.pumpAndSettle();
      expect(_preview(tester).mode, PotMode.solid);
      semantics.dispose();
      await _unmount(tester);
    });

    testWidgets('keyboard focus activates a mode chip with Enter', (
      tester,
    ) async {
      await _pumpEditor(tester);
      // Walk the focus order until the first mode chip (Creature) has
      // focus, move to the next (Solid color) and activate it with Enter.
      var found = false;
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (FocusManager.instance.primaryFocus?.debugLabel == 'pot-look-mode') {
          found = true;
          break;
        }
      }
      expect(found, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_preview(tester).mode, PotMode.solid);
      await _unmount(tester);
    });

    testWidgets('large text and zh-TW layouts do not overflow at four widths', (
      tester,
    ) async {
      for (final width in [375.0, 700.0, 1000.0, 1300.0]) {
        await _pumpEditor(
          tester,
          width: width,
          height: 812,
          locale: const Locale('zh', 'TW'),
          textScale: 1.8,
          initial: _look(
            creature: const PotAppearance.creature(swatch: 8, shape: 'pudding'),
          ),
        );
        expect(find.text('外觀'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _openShapes(tester);
        expect(find.text('形狀'), findsWidgets);
        expect(find.text('貓耳'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(PircSheetCloseButton));
        await tester.pumpAndSettle();
        await _unmount(tester);
      }
    });
  });
}
