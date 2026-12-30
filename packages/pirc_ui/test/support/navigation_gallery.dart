import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

const _galleryDestinations = [
  PircDestination(
    icon: LucideIcons.messageCircle,
    selectedFill: PircTabGlyph.chat,
    label: 'Chat',
    badge: 3,
  ),
  PircDestination(
    icon: LucideIcons.briefcase,
    selectedFill: PircTabGlyph.work,
    outline: PircTabGlyph.briefcase,
    label: 'Work',
    badge: 12,
  ),
  PircDestination(
    icon: LucideIcons.clock,
    selectedFill: PircTabGlyph.activity,
    label: 'Activity',
    badge: 120,
  ),
  PircDestination(
    icon: LucideIcons.calendar,
    selectedFill: PircTabGlyph.calendar,
    label: 'Calendar',
  ),
];

const _galleryNames = [
  'Tester',
  'Research pot',
  'Design review',
  'Release notes',
];

/// A quiet four-width frame for reviewing the bottom tab bar or rail, selected
/// colors and badge counts in light and dark themes.
class NavigationGallery extends StatelessWidget {
  const NavigationGallery({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final wide = width >= PircBreakpoints.landscape;
    return AdaptiveScaffold(
      destinations: _galleryDestinations,
      selectedIndex: 0,
      onDestinationSelected: (_) {},
      list: ColoredBox(
        color: colors['surface.page'],
        child: ListView(
          padding: const EdgeInsets.only(top: 20),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                'Chat',
                style: TextStyle(
                  fontSize: 20,
                  height: 28 / 20,
                  fontWeight: FontWeight.w600,
                  color: colors['text.primary'],
                ),
              ),
            ),
            for (final name in _galleryNames)
              Container(
                height: 60,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: colors['line.hairline']),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      LucideIcons.messageSquare,
                      size: 20,
                      color: colors['text.secondary'],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          height: 22 / 15,
                          color: colors['text.primary'],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      content: wide
          ? ColoredBox(
              color: colors['surface.page'],
              child: Center(
                child: Text(
                  'Nothing open',
                  style: TextStyle(
                    fontSize: 14,
                    height: 20 / 14,
                    color: colors['text.muted'],
                  ),
                ),
              ),
            )
          : null,
      placeholder: wide
          ? ColoredBox(
              color: colors['surface.page'],
              child: Center(
                child: Text(
                  'Nothing open',
                  style: TextStyle(
                    fontSize: 14,
                    height: 20 / 14,
                    color: colors['text.muted'],
                  ),
                ),
              ),
            )
          : null,
    );
  }
}
