import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';

/// The colour of a user's or group's avatar: [given] is one of the given ones
/// (1 to 5). With [own], a code `#RRGGBB`, any other colour is shown and
/// [given] is the nearest, for an app that does not know free colours (P100).
typedef AvatarColor = ({int given, String? own});

/// The colour read from the Gateway; null for a group of faces.
AvatarColor? avatarColorOf(int? given, String? own) =>
    given == null ? null : (given: given, own: own);

/// The colour of a group.
AvatarColor? avatarColorOfThread(PotThread thread) =>
    avatarColorOf(thread.avatarColor, thread.avatarCustomColor);

/// Whether the connected Gateway stores free colours
/// (`features.customColors`). Without it only the given ones are offered.
final customColorsEnabledProvider = Provider<bool>((ref) {
  final capabilities = ref.watch(
    connectionProvider.select((status) => status.connection?.capabilities),
  );
  return capabilities?.supportsCustomColors ?? false;
});

/// The free colour of a pot's [appearance], if it has one.
Color? potOwnColor(PotAppearance? appearance) =>
    parsePircColor(appearance?.customColor);

/// Opens the colour picker at [initial], with [preview] drawn in the colour.
/// Returns the colour's code and the place (from 1) of the nearest of
/// [given], or null when it is left.
Future<AvatarColor?> pickAnyColor(
  BuildContext context, {
  required Color initial,
  required List<Color> given,
  required Widget Function(BuildContext context, Color color) preview,
}) async {
  final l10n = AppLocalizations.of(context);
  final color = await showPircColorPicker(
    context,
    initial: initial,
    preview: preview,
    labels: PircColorPickerLabels(
      title: l10n.customColor,
      area: l10n.customColorArea,
      areaValue: l10n.customColorAreaValue,
      hue: l10n.customColorHue,
      code: l10n.customColorCode,
      codeError: l10n.customColorCodeError,
      cancel: l10n.cancel,
      done: l10n.done,
    ),
  );
  if (color == null) return null;
  return (given: nearestPircColor(color, given) + 1, own: pircColorCode(color));
}

/// The multicoloured circle after the given colours; with [color], the free
/// colour chosen, in its middle.
class AnyColorFace extends StatelessWidget {
  const AnyColorFace({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: pircAnyColorGradient,
      shape: BoxShape.circle,
    ),
    child: SizedBox.square(
      dimension: 32,
      child: color == null
          ? null
          : Center(
              child: Container(
                key: const ValueKey('any-color-chosen'),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: PircColorTokens.of(context)['surface.page'],
                    width: 2,
                  ),
                ),
              ),
            ),
    ),
  );
}
