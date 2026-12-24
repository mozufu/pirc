import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/theme_test_support.dart';

void main() {
  group('controls', () {
    for (final brightness in Brightness.values) {
      test('$brightness shared control tokens', () {
        final theme = PircTheme.of(brightness);
        final colors = PircTheme.colors(brightness);
        final switchTheme = theme.switchTheme;
        expect(switchTheme.trackColor!.resolve({}), colors['line.strong']);
        expect(
          switchTheme.trackColor!.resolve({WidgetState.selected}),
          colors['accent.default'],
        );
        expect(
          switchTheme.overlayColor!.resolve({WidgetState.hovered}),
          colors['fill.hover'],
        );
        expect(
          switchTheme.overlayColor!.resolve({WidgetState.disabled}),
          Colors.transparent,
        );
        final segmented = theme.segmentedButtonTheme.style!;
        expect(
          segmented.backgroundColor!.resolve({WidgetState.selected}),
          colors['surface.layer'],
        );
        expect(segmented.backgroundColor!.resolve({}), colors['fill.hover']);
        expect(
          segmented.foregroundColor!.resolve({WidgetState.selected}),
          colors['text.primary'],
        );
        expect(
          segmented.textStyle!.resolve({})!.fontSize,
          PircType.segment.size,
        );
        expect(
          segmented.textStyle!.resolve({})!.height,
          PircType.segment.lineHeight! / PircType.segment.size,
        );
        expect(
          segmented.minimumSize!.resolve({}),
          const Size(0, PircSize.segmentHeight),
        );
        expect(segmented.side!.resolve({})!.width, PircSize.strokeBorder);
        expect(segmented.iconSize!.resolve({}), PircSize.iconRow);
        expect(
          segmented.overlayColor!.resolve({WidgetState.disabled}),
          Colors.transparent,
        );
        final slider = theme.sliderTheme;
        expect(slider.trackHeight, PircSize.sliderTrackHeight);
        expect(slider.activeTrackColor, colors['action.primary']);
        expect(slider.inactiveTrackColor, colors['line.strong']);
        expect(slider.overlayColor, colors['fill.hoverStrong']);
        expect(
          slider.thumbColor,
          brightness == Brightness.dark
              ? colors['text.primary']
              : colors['surface.page'],
        );
        final thumbShape = slider.thumbShape! as RoundSliderThumbShape;
        expect(thumbShape.enabledThumbRadius, PircSize.sliderThumbRadius);
        final overlayShape = slider.overlayShape! as RoundSliderOverlayShape;
        expect(overlayShape.overlayRadius, PircSize.sliderOverlayRadius);
        final tickShape = slider.tickMarkShape! as RoundSliderTickMarkShape;
        expect(tickShape.tickMarkRadius, PircSize.sliderTickRadius);
        final expansion = theme.expansionTileTheme;
        expect(expansion.textColor, colors['text.primary']);
        expect(expansion.collapsedIconColor, colors['text.secondary']);
        expect(expansion.expansionAnimationStyle!.duration, PircMotion.enter);
        expect(
          expansion.expansionAnimationStyle!.reverseDuration,
          PircMotion.exit,
        );
        final scrollbar = theme.scrollbarTheme;
        expect(scrollbar.thickness!.resolve({}), PircSize.scrollbarThickness);
        expect(
          scrollbar.thickness!.resolve({WidgetState.hovered}),
          PircSize.scrollbarThicknessHover,
        );
        expect(scrollbar.thumbColor!.resolve({}), colors['line.strong']);
        expect(scrollbar.radius, Radius.circular(PircRadius.pill));
        expect(scrollbar.trackVisibility!.resolve({}), isFalse);
        expect(scrollbar.crossAxisMargin, PircSize.scrollbarMargin);
        expect(scrollbar.mainAxisMargin, PircSize.scrollbarMargin);
        expect(scrollbar.minThumbLength, PircSize.scrollbarMinThumbLength);
        final tabs = theme.tabBarTheme;
        final indicator = tabs.indicator! as BoxDecoration;
        expect(indicator.color, colors['fill.hoverStrong']);
        expect(tabs.dividerColor, colors['line.hairline']);
        expect(tabs.dividerHeight, PircSize.strokeBorder);
        expect(tabs.labelColor, colors['text.primary']);
        expect(tabs.unselectedLabelColor, colors['text.muted']);
        expect(tabs.labelStyle?.fontSize, PircType.tabLabel.size);
        expect(
          tabs.unselectedLabelStyle?.fontSize,
          PircType.tabUnselected.size,
        );
        expect(tabs.unselectedLabelStyle?.fontWeight, FontWeight.w400);
        expect(tabs.splashFactory, NoSplash.splashFactory);
        expect(
          tabs.overlayColor!.resolve({WidgetState.hovered}),
          colors['fill.hover'],
        );
        final progress = theme.progressIndicatorTheme;
        expect(progress.color, colors['accent.default']);
        expect(progress.strokeWidth, PircSize.progressStrokeWidth);
        expect(progress.linearTrackColor, colors['surface.subtle']);
        expect(progress.linearMinHeight, PircSize.progressLinearMinHeight);
        final bar = theme.navigationBarTheme;
        expect(bar.backgroundColor, colors['surface.page']);
        expect(bar.surfaceTintColor, Colors.transparent);
        expect(bar.indicatorColor, Colors.transparent);
        expect(bar.height, PircSize.tabBarHeight);
        expect(
          bar.labelTextStyle!.resolve({WidgetState.selected})!.color,
          colors['accent.onSoft'],
        );
        expect(
          bar.labelTextStyle!.resolve({WidgetState.selected})!.fontSize,
          PircType.navigationLabel.size,
        );
        expect(
          bar.labelTextStyle!.resolve({WidgetState.selected})!.height,
          PircType.navigationLabel.lineHeight! / PircType.navigationLabel.size,
        );
        expect(bar.labelTextStyle!.resolve({})!.color, colors['text.muted']);
        expect(
          bar.iconTheme!.resolve({WidgetState.selected})!.color,
          colors['accent.onSoft'],
        );
        expect(bar.iconTheme!.resolve({})!.color, colors['text.muted']);
        expect(
          bar.overlayColor!.resolve({WidgetState.disabled}),
          Colors.transparent,
        );
        expect(
          bar.overlayColor!.resolve({WidgetState.pressed}),
          colors['fill.hoverStrong'],
        );
        final rail = theme.navigationRailTheme;
        expect(rail.backgroundColor, colors['surface.sidebar']);
        expect(rail.useIndicator, isFalse);
        expect(rail.indicatorColor, Colors.transparent);
        expect(rail.selectedIconTheme!.color, colors['accent.onSoft']);
        expect(rail.unselectedIconTheme!.color, colors['text.muted']);
        expect(rail.selectedLabelTextStyle?.color, colors['accent.onSoft']);
        expect(rail.unselectedLabelTextStyle?.color, colors['text.muted']);
        expect(
          rail.selectedLabelTextStyle?.fontSize,
          PircType.navigationLabel.size,
        );
        expect(
          rail.unselectedLabelTextStyle?.fontSize,
          PircType.navigationLabel.size,
        );
        final badge = theme.badgeTheme;
        expect(badge.textStyle?.fontSize, PircType.badge.size);
        expect(
          badge.textStyle?.height,
          PircType.badge.lineHeight! / PircType.badge.size,
        );
        expect(badge.textStyle?.fontWeight, FontWeight.w700);
        // Only compact tab badges add horizontal padding, on the widget.
        expect(badge.padding, isNull);
        expect(badge.largeSize, PircSize.badgeHeight);
      });

      testWidgets(
        '$brightness switches, segments, slider, expansion and tabs',
        (tester) async {
          var on = false;
          var segment = false;
          var slider = 0.2;
          await pumpTheme(
            tester,
            Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Switch(
                        key: const Key('switch'),
                        value: on,
                        onChanged: (value) => setState(() => on = value),
                      ),
                      const Switch(
                        key: Key('switch-disabled'),
                        value: true,
                        onChanged: null,
                      ),
                      SegmentedButton<bool>(
                        key: const Key('segments'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: false, label: Text('Off')),
                          ButtonSegment(value: true, label: Text('On')),
                        ],
                        selected: {segment},
                        onSelectionChanged: (values) =>
                            setState(() => segment = values.contains(true)),
                      ),
                      SegmentedButton<bool>(
                        key: const Key('segments-disabled'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: false,
                            label: Text('Locked off'),
                          ),
                          ButtonSegment(value: true, label: Text('Locked on')),
                        ],
                        selected: const {false},
                        onSelectionChanged: null,
                      ),
                      Slider(
                        key: const Key('slider'),
                        value: slider,
                        onChanged: (value) => setState(() => slider = value),
                      ),
                      const Slider(
                        key: Key('slider-disabled'),
                        value: 0.4,
                        onChanged: null,
                      ),
                      PircExpansionTile(
                        key: const Key('expansion'),
                        title: const Text('Details'),
                        children: const [Text('Expanded content')],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            brightness: brightness,
          );
          await tester.tap(find.byKey(const Key('switch')));
          await tester.pumpAndSettle();
          expect(
            tester.widget<Switch>(find.byKey(const Key('switch'))).value,
            isTrue,
          );
          await tester.tap(find.byKey(const Key('switch-disabled')));
          await tester.pump();
          expect(
            tester
                .widget<Switch>(find.byKey(const Key('switch-disabled')))
                .value,
            isTrue,
          );

          await tester.tap(find.text('On'));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<SegmentedButton<bool>>(
                  find.byKey(const Key('segments')),
                )
                .selected,
            {true},
          );
          await tester.tap(find.text('Locked on'));
          await tester.pump();
          expect(
            tester
                .widget<SegmentedButton<bool>>(
                  find.byKey(const Key('segments-disabled')),
                )
                .selected,
            {false},
          );

          await tester.drag(
            find.byKey(const Key('slider')),
            const Offset(80, 0),
          );
          await tester.pumpAndSettle();
          expect(
            tester.widget<Slider>(find.byKey(const Key('slider'))).value,
            greaterThan(0.2),
          );
          final disabledSlider = tester
              .widget<Slider>(find.byKey(const Key('slider-disabled')))
              .value;
          await tester.drag(
            find.byKey(const Key('slider-disabled')),
            const Offset(80, 0),
          );
          await tester.pump();
          expect(
            tester
                .widget<Slider>(find.byKey(const Key('slider-disabled')))
                .value,
            disabledSlider,
          );

          expect(find.text('Expanded content'), findsNothing);
          await tester.tap(find.text('Details'));
          await tester.pumpAndSettle();
          expect(find.text('Expanded content'), findsOneWidget);
          await tester.tap(find.text('Details'));
          await tester.pumpAndSettle();
          expect(find.text('Expanded content'), findsNothing);

          // Tabs and scrollbar.
          await pumpTheme(
            tester,
            DefaultTabController(
              length: 2,
              child: Scaffold(
                body: Column(
                  children: [
                    const TabBar(
                      key: Key('tabs'),
                      tabs: [
                        Tab(text: 'Tab one'),
                        Tab(text: 'Tab two'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          const Text('Page one'),
                          Scrollbar(
                            child: ListView(
                              children: [
                                for (var i = 0; i < 30; i++)
                                  SizedBox(height: 40, child: Text('Line $i')),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            brightness: brightness,
          );
          await tester.tap(find.text('Tab two'));
          await tester.pumpAndSettle();
          expect(find.text('Page one'), findsNothing);
          expect(find.text('Line 0'), findsOneWidget);
          expect(find.byType(Scrollbar), findsOneWidget);
        },
      );

      testWidgets('$brightness bottom bar and rail select destinations', (
        tester,
      ) async {
        var barIndex = 0;
        var railIndex = 0;
        await pumpTheme(
          tester,
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SizedBox(
                height: 260,
                child: Row(
                  children: [
                    NavigationRail(
                      key: const Key('rail'),
                      selectedIndex: railIndex,
                      labelType: NavigationRailLabelType.all,
                      onDestinationSelected: (index) =>
                          setState(() => railIndex = index),
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.chat),
                          label: Text('Rail chat'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.calendar_today),
                          label: Text('Cal'),
                        ),
                      ],
                    ),
                    const Expanded(child: SizedBox()),
                  ],
                ),
              ),
              bottomNavigationBar: NavigationBar(
                key: const Key('bar'),
                selectedIndex: barIndex,
                onDestinationSelected: (index) =>
                    setState(() => barIndex = index),
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.chat_bubble_outline),
                    selectedIcon: Icon(Icons.chat_bubble),
                    label: 'Chat',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.calendar_today_outlined),
                    selectedIcon: Icon(Icons.calendar_today),
                    label: 'Calendar',
                  ),
                ],
              ),
            ),
          ),
          brightness: brightness,
        );
        await tester.pumpAndSettle();
        Color? textColor(Finder finder) =>
            tester.renderObject<RenderParagraph>(finder).text.style?.color;
        Color? iconColor(Finder finder) => tester
            .renderObject<RenderParagraph>(
              find.descendant(of: finder, matching: find.byType(RichText)),
            )
            .text
            .style
            ?.color;
        Finder barIcon(IconData icon) => find.descendant(
          of: find.byKey(const Key('bar')),
          matching: find.byIcon(icon),
        );
        Finder railIcon(IconData icon) => find.descendant(
          of: find.byKey(const Key('rail')),
          matching: find.byIcon(icon),
        );

        final colors = PircTheme.colors(brightness);
        expect(textColor(find.text('Chat')), colors['accent.onSoft']);
        expect(textColor(find.text('Calendar')), colors['text.muted']);
        expect(iconColor(barIcon(Icons.chat_bubble)), colors['accent.onSoft']);
        expect(
          iconColor(barIcon(Icons.calendar_today_outlined)),
          colors['text.muted'],
        );
        expect(textColor(find.text('Rail chat')), colors['accent.onSoft']);
        expect(textColor(find.text('Cal')), colors['text.muted']);
        expect(iconColor(railIcon(Icons.chat)), colors['accent.onSoft']);
        expect(iconColor(railIcon(Icons.calendar_today)), colors['text.muted']);

        await tester.tap(find.text('Calendar'));
        await tester.pumpAndSettle();
        expect(barIndex, 1);
        expect(textColor(find.text('Calendar')), colors['accent.onSoft']);
        expect(textColor(find.text('Chat')), colors['text.muted']);
        expect(
          iconColor(barIcon(Icons.calendar_today)),
          colors['accent.onSoft'],
        );
        expect(
          iconColor(barIcon(Icons.chat_bubble_outline)),
          colors['text.muted'],
        );
        await tester.tap(railIcon(Icons.calendar_today));
        await tester.pumpAndSettle();
        expect(railIndex, 1);
        expect(textColor(find.text('Cal')), colors['accent.onSoft']);
        expect(textColor(find.text('Rail chat')), colors['text.muted']);
        expect(
          iconColor(railIcon(Icons.calendar_today)),
          colors['accent.onSoft'],
        );
        expect(iconColor(railIcon(Icons.chat)), colors['text.muted']);
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('an option row with a checked state reads as a checkbox', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    var taps = 0;
    for (final checked in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: PircTheme.of(Brightness.light),
          home: Scaffold(
            body: PircOptionRow(
              label: 'Model',
              checked: checked,
              onTap: () => taps++,
            ),
          ),
        ),
      );
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, checked);
      expect(
        tester.getSemantics(find.byType(PircOptionRow)),
        isSemantics(
          label: 'Model',
          hasCheckedState: true,
          isChecked: checked,
          isButton: false,
          hasTapAction: true,
        ),
      );
      // The box is not a control of its own: a tap on it is the row's.
      await tester.tapAt(tester.getCenter(find.byType(Checkbox)));
      await tester.pump();
    }
    expect(taps, 2);
    handle.dispose();
  });
}
