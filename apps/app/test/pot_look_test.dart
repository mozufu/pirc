import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/chat/pot_image_editor.dart';
import 'package:pirc_app/src/chat/pot_look.dart';
import 'package:pirc_client/pirc_client.dart';

PotImageEdit _edit({
  String original = 'img-o',
  String thumbnail = 'img-t',
  String contentType = 'image/png',
  double scale = 1.4,
}) => PotImageEdit(
  original: Uint8List.fromList([1, 2, 3]),
  thumbnail: Uint8List.fromList([4, 5, 6]),
  contentType: contentType,
  composition: PotImageAppearance(
    original: original,
    thumbnail: thumbnail,
    centerX: 0.25,
    centerY: 0.75,
    scale: scale,
    brightness: 12,
  ),
);

void main() {
  group('PotLook', () {
    const creature = PotAppearance.creature(swatch: 3, shape: 'cat');

    test('defaults to the creature appearance and keeps its fields', () {
      const look = PotLook(creature: creature);
      expect(look.kind, PotAppearance.creatureKind);
      expect(look.color, 1);
      expect(look.image, isNull);
      expect(look.edit, isNull);
      expect(look.appearance, creature);
      expect(look.appearance.kind, PotAppearance.creatureKind);
    });

    test('appearance follows the kind without losing the other drafts', () {
      const look = PotLook(
        creature: creature,
        color: 4,
        kind: PotAppearance.colorKind,
      );
      expect(look.appearance, const PotAppearance.color(4));
      expect(look.creature, creature);

      final picture = PotImageAppearance(
        original: 'img-o',
        thumbnail: 'img-t',
        centerX: 0.4,
        centerY: 0.6,
        scale: 2,
        brightness: -5,
      );
      final imageLook = PotLook(
        creature: creature,
        color: 4,
        image: picture,
        kind: PotAppearance.imageKind,
      );
      expect(imageLook.appearance, PotAppearance.picture(picture));
      expect(imageLook.color, 4);
      expect(imageLook.creature, creature);
    });

    test('an image being edited uses its composition until it is saved', () {
      final edit = _edit();
      final look = PotLook(
        creature: creature,
        kind: PotAppearance.imageKind,
        edit: edit,
      );
      expect(look.appearance, PotAppearance.picture(edit.composition));

      final saved = _edit(original: 'saved-o', thumbnail: 'saved-t');
      final both = look.copyWith(image: saved.composition);
      expect(both.appearance, PotAppearance.picture(saved.composition));
      expect(both.edit, edit);
    });

    test('an image source without a picture falls back to the creature', () {
      const look = PotLook(creature: creature, kind: PotAppearance.imageKind);
      expect(look.appearance, creature);
    });

    test('an unknown kind keeps the creature fallback', () {
      const look = PotLook(creature: creature, kind: 'sticker');
      expect(look.appearance, creature);
    });

    test('copyWith replaces fields and clears nullable ones explicitly', () {
      final edit = _edit();
      final picture = edit.composition;
      final look = PotLook(
        creature: creature,
        color: 5,
        image: picture,
        kind: PotAppearance.imageKind,
        edit: edit,
      );
      final copy = look.copyWith(
        creature: const PotAppearance.creature(swatch: 8, shape: 'ghost'),
        color: 2,
        kind: PotAppearance.colorKind,
      );
      expect(copy.kind, PotAppearance.colorKind);
      expect(
        copy.creature,
        const PotAppearance.creature(swatch: 8, shape: 'ghost'),
      );
      expect(copy.color, 2);
      expect(copy.image, picture);
      expect(copy.edit, edit);

      final cleared = look.copyWith(image: null, edit: null);
      expect(cleared.image, isNull);
      expect(cleared.edit, isNull);
      expect(cleared.appearance, creature);
    });

    test('equality and hashCode compare every field', () {
      final edit = _edit();
      final a = PotLook(
        creature: creature,
        color: 2,
        image: edit.composition,
        kind: PotAppearance.imageKind,
        edit: edit,
      );
      final b = PotLook(
        creature: creature,
        color: 2,
        image: edit.composition,
        kind: PotAppearance.imageKind,
        edit: edit,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(a.copyWith(color: 3)));
      expect(
        a,
        isNot(
          a.copyWith(
            creature: const PotAppearance.creature(swatch: 1, shape: 'blob'),
          ),
        ),
      );
      expect(a, isNot(a.copyWith(kind: PotAppearance.colorKind)));
      expect(a, isNot(a.copyWith(edit: null)));
    });

    test('a random creature keeps its seed in the appearance', () {
      const random = PotAppearance.randomCreature(swatch: 7, seed: 4294967295);
      const look = PotLook(creature: random);
      expect(look.appearance, random);
      expect(look.appearance.seed, 4294967295);
      expect(look.appearance.shape, PotAppearance.randomShape);
    });
  });
}
