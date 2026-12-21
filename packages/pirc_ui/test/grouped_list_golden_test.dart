@Tags(['golden'])
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';

const _boundary = ValueKey('grouped-list-states');

void _noop() {}

void main() {
  setUpAll(loadGoldenFonts);

  for (final brightness in Brightness.values) {
    final mode = brightness.name;
    testWidgets('grouped list component states $mode', (tester) async {
      final focusNode = FocusNode(debugLabel: 'golden-focused-row');
      addTearDown(focusNode.dispose);
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 1300 * 2);
      addTearDown(tester.view.reset);
      final colors = PircTheme.colors(brightness);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(brightness),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(375, 1300),
              devicePixelRatio: 2,
            ),
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: _boundary,
                child: ColoredBox(
                  color: colors['surface.grouped']!,
                  child: SizedBox(
                    width: 375,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12, bottom: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const GroupLabel('Rows'),
                          GroupedList(
                            children: [
                              GroupedRow(
                                key: const Key('normal'),
                                title: 'Normal row',
                                subtitle: 'Supporting detail',
                                trailing: const Icon(LucideIcons.chevronRight),
                                onTap: _noop,
                              ),
                              GroupedRow(
                                key: const Key('selected'),
                                title: 'Selected row',
                                subtitle: 'With a check mark',
                                selected: true,
                                onTap: _noop,
                              ),
                              GroupedRow(
                                key: const Key('focused'),
                                focusNode: focusNode,
                                title: 'Focused row',
                                subtitle: 'Keyboard focus ring',
                                onTap: _noop,
                              ),
                              const GroupedRow(
                                key: Key('disabled'),
                                title: 'Disabled row',
                                subtitle: 'Drawn at 45%',
                                enabled: false,
                                onTap: _noop,
                              ),
                              const GroupedRow(
                                title: 'Wrapped subtitle row',
                                subtitle:
                                    'A long explanation that wraps across lines '
                                    'without being clipped or pushing the check '
                                    'mark out of the row',
                                wrapSubtitle: true,
                                onTap: _noop,
                              ),
                            ],
                          ),
                          const GroupLabel('Switches'),
                          GroupedList(
                            children: [
                              GroupedSwitchRow(
                                key: const Key('switch-on'),
                                title: 'Switch on',
                                subtitle: 'Shared row target and semantics',
                                wrapSubtitle: true,
                                value: true,
                                onChanged: (_) {},
                              ),
                              GroupedSwitchRow(
                                key: const Key('switch-off'),
                                title: 'Switch off',
                                value: false,
                                onChanged: (_) {},
                              ),
                              const GroupedSwitchRow(
                                key: Key('switch-disabled'),
                                title: 'Switch disabled',
                                value: true,
                                onChanged: null,
                              ),
                            ],
                          ),
                          const GroupLabel('Segments'),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 10,
                              children: [
                                Segmented<String>(
                                  items: const [
                                    SegmentedItem('a', 'All'),
                                    SegmentedItem('b', 'Off'),
                                    SegmentedItem('c', 'Later'),
                                  ],
                                  selected: 'b',
                                  onSelected: (_) {},
                                ),
                                Segmented<String>(
                                  items: const [
                                    SegmentedItem('a', 'Month'),
                                    SegmentedItem('b', 'Week'),
                                    SegmentedItem('c', 'Day'),
                                    SegmentedItem('d', 'List'),
                                  ],
                                  selected: 'a',
                                  strong: true,
                                  onSelected: (_) {},
                                ),
                                const Segmented<String>(
                                  items: [
                                    SegmentedItem('a', 'Disabled'),
                                    SegmentedItem('b', 'Selected'),
                                  ],
                                  selected: 'b',
                                  onSelected: null,
                                ),
                              ],
                            ),
                          ),
                          const GroupLabel('Chips and radios'),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                PillChip(
                                  label: 'Selected',
                                  selected: true,
                                  onTap: _noop,
                                ),
                                PillChip(
                                  label: 'Unselected',
                                  selected: false,
                                  onTap: _noop,
                                ),
                                const PillChip(
                                  label: 'Disabled',
                                  selected: false,
                                  onTap: null,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          GroupedList(
                            children: [
                              RadioRow(
                                key: const Key('radio-on'),
                                title: 'Only answer you',
                                subtitle: 'Chosen',
                                selected: true,
                                onTap: _noop,
                              ),
                              RadioRow(
                                key: const Key('radio-off'),
                                title: 'Follow the group',
                                subtitle: 'Not chosen',
                                selected: false,
                                onTap: _noop,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      focusNode.requestFocus();
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(_boundary),
        matchesGoldenFile('goldens/grouped_list_states_$mode.png'),
      );
    });

    testWidgets('grouped list hover and press states $mode', (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(375 * 2, 420 * 2);
      addTearDown(tester.view.reset);
      final colors = PircTheme.colors(brightness);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PircTheme.of(brightness),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(375, 420),
              devicePixelRatio: 2,
            ),
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: _boundary,
                child: ColoredBox(
                  color: colors['surface.grouped']!,
                  child: SizedBox(
                    width: 375,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          GroupedList(
                            children: [
                              GroupedRow(
                                key: const Key('hover-row'),
                                title: 'Hovered row',
                                subtitle: 'fill.hover',
                                onTap: _noop,
                              ),
                              GroupedRow(
                                key: const Key('press-row'),
                                title: 'Pressed row',
                                subtitle: 'fill.hoverStrong',
                                onTap: _noop,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(
                              children: [
                                PillChip(
                                  key: const Key('hover-chip'),
                                  label: 'Hovered chip',
                                  selected: false,
                                  onTap: _noop,
                                ),
                                const SizedBox(width: 8),
                                PillChip(
                                  key: const Key('press-chip'),
                                  label: 'Pressed chip',
                                  selected: true,
                                  onTap: _noop,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byKey(const Key('hover-row'))));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(find.byKey(const Key('hover-chip'))));
      // Keep the row hovered via a second pointer while the chip is hovered too.
      await tester.pump();
      final press = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('press-row'))),
      );
      final pressChip = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('press-chip'))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await expectLater(
        find.byKey(_boundary),
        matchesGoldenFile('goldens/grouped_list_hover_press_$mode.png'),
      );
      await press.cancel();
      await pressChip.cancel();
    });
  }
}
