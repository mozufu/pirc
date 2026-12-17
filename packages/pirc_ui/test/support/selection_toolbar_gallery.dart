import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Gallery examples for the shared text selection/paste toolbar. The core
/// gallery merges this under the section name `PircTextSelectionToolbar`.
List<(String, Widget)> selectionToolbarGallerySections(BuildContext context) {
  final page = PircColorTokens.of(context)['surface.page'];
  return [
    (
      'PircTextSelectionToolbar',
      ColoredBox(
        color: page,
        child: SizedBox(
          width: 343,
          height: 180,
          child: Stack(
            children: [
              const Positioned(
                left: 16,
                right: 16,
                top: 150,
                child: Text('Check the nightly build and paste the result'),
              ),
              PircTextSelectionToolbar(
                anchors: const TextSelectionToolbarAnchors(
                  primaryAnchor: Offset(171, 140),
                ),
                buttonItems: [
                  for (final type in [
                    ContextMenuButtonType.cut,
                    ContextMenuButtonType.copy,
                    ContextMenuButtonType.paste,
                    ContextMenuButtonType.selectAll,
                  ])
                    ContextMenuButtonItem(type: type, onPressed: () {}),
                ],
                autofocusFirst: true,
                onDismiss: () {},
              ),
            ],
          ),
        ),
      ),
    ),
  ];
}
