import 'package:flutter/material.dart';

import '../theme.dart';
import '../tokens.g.dart';

/// Several pictures sent together, laid out as one block as in a chat app: two
/// beside each other, three with the first one wide, four in a square. Of more,
/// the fourth says how many are left. Every tile opens its picture.
class PircPictureAlbum extends StatelessWidget {
  const PircPictureAlbum({
    super.key,
    required this.count,
    required this.tileBuilder,
    required this.labelOf,
    required this.onOpen,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(PircRadius.bubble),
    ),
  }) : assert(count > 1);

  final int count;

  /// Draws a picture over the whole of its tile.
  final IndexedWidgetBuilder tileBuilder;
  final String Function(int index) labelOf;
  final ValueChanged<int> onOpen;
  final BorderRadius borderRadius;

  static const _gap = 2.0;
  static const _shown = 4;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final more = count - _shown;
    Widget tile(int index) {
      final last = index == _shown - 1 && more > 0;
      return Semantics(
        image: true,
        button: true,
        label: last ? '${labelOf(index)}, +$more' : labelOf(index),
        excludeSemantics: true,
        onTap: () => onOpen(index),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: colors['surface.layer'],
              child: tileBuilder(context, index),
            ),
            if (last)
              ColoredBox(
                color: const Color(0x8a000000),
                child: Center(
                  child: Text(
                    '+$more',
                    style: TextStyle(
                      fontSize: PircType.titleHero.size,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xffffffff),
                    ),
                  ),
                ),
              ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: () => onOpen(index)),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final half = (width - _gap) / 2;
        Widget pair(int first) => SizedBox(
          height: half,
          child: Row(
            spacing: _gap,
            children: [
              Expanded(child: tile(first)),
              Expanded(child: tile(first + 1)),
            ],
          ),
        );
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: colors['line.default'],
            borderRadius: borderRadius,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: borderRadius,
            border: Border.all(color: colors['line.default']),
          ),
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: _gap,
              children: [
                if (count == 3)
                  SizedBox(width: width, height: width * .56, child: tile(0))
                else
                  pair(0),
                if (count > 2) pair(count == 3 ? 1 : 2),
              ],
            ),
          ),
        );
      },
    );
  }
}
