import 'package:flutter/material.dart';

import '../theme.dart';
import 'pirc_action_menu.dart';
import 'select_option_row.dart';

class PanelTab<T> {
  const PanelTab(this.value, this.icon, this.label);
  final T value;
  final IconData icon;
  final String label;
}

/// `c-ptab`: the work panel tabs (icon over label), with a "More" menu for
/// the rest.
class PanelTabs<T> extends StatelessWidget {
  const PanelTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
    this.more = const [],
    this.moreLabel = 'More',
    this.moreIcon = Icons.more_horiz,
  });

  final List<PanelTab<T>> tabs;

  /// In the "More" menu.
  final List<PanelTab<T>> more;
  final T selected;
  final ValueChanged<T> onSelected;
  final String moreLabel;
  final IconData moreIcon;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final label = Theme.of(context).textTheme.labelSmall;
    Widget tab(IconData icon, String text, bool on, VoidCallback? onTap) =>
        Expanded(
          child: Semantics(
            selected: on,
            button: true,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                height: 56,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 20,
                      color: on
                          ? colors['accent.default']
                          : colors['text.secondary'],
                    ),
                    const SizedBox(height: 2),
                    // A label wider than its share of the row is drawn
                    // smaller rather than cut.
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          text,
                          maxLines: 1,
                          style: label?.copyWith(
                            color: on
                                ? colors['text.primary']
                                : colors['text.secondary'],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    final inMore = more.where((t) => t.value == selected).firstOrNull;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors['line.hairline'])),
      ),
      child: Row(
        children: [
          for (final t in tabs)
            tab(
              t.icon,
              t.label,
              t.value == selected,
              () => onSelected(t.value),
            ),
          if (more.isNotEmpty)
            Expanded(
              child: PircActionMenu<T>(
                tooltip: moreLabel,
                value: selected,
                selectionGroup: true,
                onSelected: onSelected,
                items: [
                  for (final t in more)
                    PircSelectOption<T>(
                      value: t.value,
                      label: t.label,
                      icon: t.icon,
                    ),
                ],
                child: Row(
                  children: [
                    tab(
                      inMore?.icon ?? moreIcon,
                      inMore?.label ?? moreLabel,
                      inMore != null,
                      null,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
