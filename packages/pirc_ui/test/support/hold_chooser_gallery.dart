import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Gallery fixture for [PircHoldChooser]: a send button at the bottom end with
/// two stops above it.
Widget holdChooserGallerySample({
  ValueChanged<String>? onSelected,
  ValueChanged<bool>? onOpenChanged,
  bool enabled = true,
  GlobalKey<PircHoldChooserState<String>>? chooser,
}) => Align(
  alignment: Alignment.bottomRight,
  child: Padding(
    padding: const EdgeInsets.all(PircSpacing.stackMd),
    child: PircHoldChooser<String>(
      key: chooser,
      enabled: enabled,
      cancelLabel: 'Cancel',
      onSelected: onSelected ?? (_) {},
      onOpenChanged: onOpenChanged,
      stops: const [
        PircHoldStop(value: 'steer', label: 'Steer'),
        PircHoldStop(value: 'queue', label: 'Queue'),
      ],
      child: IconButton(
        key: const ValueKey('hold-chooser-button'),
        icon: const Icon(LucideIcons.arrowUp),
        onPressed: () => onSelected?.call('tap'),
      ),
    ),
  ),
);
