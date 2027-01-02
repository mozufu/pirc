import 'package:flutter/foundation.dart';
import 'package:pirc_client/pirc_client.dart';

import 'pot_image_editor.dart';

const _keep = Object();

/// The complete appearance of a pot while it is being edited.
///
/// It keeps every source so switching between the creature, a solid colour
/// and a picture does not lose the other drafts. [appearance] is the value
/// sent to the Gateway (`profile.appearance`).
@immutable
class PotLook {
  const PotLook({
    required this.creature,
    this.color = 1,
    this.customColor,
    this.image,
    this.kind = PotAppearance.creatureKind,
    this.edit,
  });

  /// The creature or random-shape draft. Required for every source so the
  /// shape and colour survive a source switch.
  final PotAppearance creature;

  /// The solid colour swatch (1 to 5).
  final int color;

  /// A free solid colour, `#RRGGBB`; [color] is then the nearest given one.
  /// A creature's is in [creature].
  final String? customColor;

  /// The picture appearance with its composition, once there is one.
  final PotImageAppearance? image;

  /// `creature`, `color` or `image`.
  final String kind;

  /// A newly picked or adjusted picture whose bytes have not necessarily
  /// been saved with the pot yet.
  final PotImageEdit? edit;

  /// What the Gateway stores for the current source.
  PotAppearance get appearance {
    switch (kind) {
      case PotAppearance.colorKind:
        return PotAppearance.color(color, customColor: customColor);
      case PotAppearance.imageKind:
        final picture = image ?? edit?.composition;
        return picture == null ? creature : PotAppearance.picture(picture);
      case PotAppearance.creatureKind:
        return creature;
      default:
        return creature;
    }
  }

  /// This look with some fields replaced. Passing `null` for [image] or
  /// [edit] clears it; omitting it keeps the current value. A new [color]
  /// takes [customColor] with it.
  PotLook copyWith({
    PotAppearance? creature,
    int? color,
    String? customColor,
    Object? image = _keep,
    String? kind,
    Object? edit = _keep,
  }) => PotLook(
    creature: creature ?? this.creature,
    color: color ?? this.color,
    customColor: color == null ? this.customColor : customColor,
    image: identical(image, _keep) ? this.image : image as PotImageAppearance?,
    kind: kind ?? this.kind,
    edit: identical(edit, _keep) ? this.edit : edit as PotImageEdit?,
  );

  @override
  bool operator ==(Object other) =>
      other is PotLook &&
      other.creature == creature &&
      other.color == color &&
      other.customColor == customColor &&
      other.image == image &&
      other.kind == kind &&
      other.edit == edit;

  @override
  int get hashCode =>
      Object.hash(creature, color, customColor, image, kind, edit);

  @override
  String toString() =>
      'PotLook(kind: $kind, creature: $creature, color: $color, '
      'customColor: $customColor, image: $image)';
}
