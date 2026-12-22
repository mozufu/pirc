import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

Widget _app({
  required Widget child,
  double textScale = 1,
  EdgeInsets padding = EdgeInsets.zero,
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  theme: PircTheme.of(brightness),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(800, 600),
      padding: padding,
      textScaler: TextScaler.linear(textScale),
    ),
    child: child,
  ),
);

void main() {
  testWidgets('is a PreferredSizeWidget that fills the top safe area', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 600);
    addTearDown(tester.view.reset);
    var taps = 0;
    await tester.pumpWidget(
      _app(
        padding: const EdgeInsets.only(top: 24),
        brightness: Brightness.dark,
        child: Scaffold(
          appBar: PircTopBar.appBar(
            centerTitle: true,
            leading: IconButton(
              tooltip: 'Back',
              icon: const Icon(LucideIcons.chevronLeft),
              onPressed: () => taps++,
            ),
            title: 'New pot',
            subtitle: 'Step 1 of 4 · Look',
            actions: [
              IconButton(
                tooltip: 'Save',
                icon: const Icon(LucideIcons.check),
                onPressed: () => taps++,
              ),
            ],
          ),
        ),
      ),
    );
    final colors = PircColorTokens.of(tester.element(find.byType(Scaffold)));
    final bar = tester.widget<PircTopBar>(find.byType(PircTopBar));
    expect(bar.preferredSize.height, PircSize.topBar);
    expect(tester.getRect(find.byType(PircTopBar)).height, 80);
    final surface = find
        .descendant(
          of: find.byType(PircTopBar),
          matching: find.byType(Material),
        )
        .first;
    expect(tester.getRect(surface), const Rect.fromLTWH(0, 0, 375, 80));
    expect(tester.widget<Material>(surface).color, colors['surface.page']);
    // Centered on the screen and clear of the 44 px actions.
    expect(tester.getCenter(find.text('New pot')).dx, closeTo(375 / 2, 0.6));
    expect(
      tester.getCenter(find.text('Step 1 of 4 · Look')).dx,
      closeTo(375 / 2, 0.6),
    );
    final title = tester.getRect(find.text('New pot'));
    expect(title.left, greaterThanOrEqualTo(4 + 48 + 16));
    expect(title.right, lessThanOrEqualTo(375 - 48 - 16));
    await tester.tap(find.byTooltip('Back'));
    await tester.tap(find.byTooltip('Save'));
    expect(taps, 2);
  });

  for (final brightness in Brightness.values) {
    testWidgets('$brightness app bar controls use bar ink', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          brightness: brightness,
          child: Builder(
            builder: (context) {
              final colors = PircColorTokens.of(context);
              return Scaffold(
                appBar: PircTopBar.appBar(
                  leading: IconButton(
                    key: const Key('top-leading'),
                    onPressed: () {},
                    icon: const Icon(LucideIcons.chevronLeft),
                  ),
                  title: 'Work',
                  actions: [
                    IconButton(
                      key: const Key('top-action'),
                      onPressed: () {},
                      icon: const Icon(LucideIcons.search),
                    ),
                    IconButton(
                      key: const Key('top-disabled'),
                      onPressed: null,
                      icon: const Icon(LucideIcons.moreHorizontal),
                    ),
                    IconButton(
                      key: const Key('top-explicit'),
                      style: IconButton.styleFrom(
                        foregroundColor: colors['status.danger'],
                      ),
                      onPressed: () {},
                      icon: const Icon(LucideIcons.x),
                    ),
                  ],
                ),
                body: Center(
                  child: IconButton(
                    key: const Key('standalone'),
                    onPressed: () {},
                    icon: const Icon(LucideIcons.edit),
                  ),
                ),
              );
            },
          ),
        ),
      );
      final colors = PircColorTokens.of(tester.element(find.byType(Scaffold)));
      Color? iconColor(Key key) {
        final icon = find.descendant(
          of: find.byKey(key),
          matching: find.byType(Icon),
        );
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: icon, matching: find.byType(RichText)),
        );
        return paragraph.text.style?.color;
      }

      expect(iconColor(const Key('top-leading')), colors['text.primary']);
      expect(iconColor(const Key('top-action')), colors['text.primary']);
      expect(iconColor(const Key('top-disabled')), colors['text.faint']);
      expect(iconColor(const Key('top-explicit')), colors['status.danger']);
      expect(iconColor(const Key('standalone')), colors['text.secondary']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'long title and large text ellipsize without overlapping actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          textScale: 2,
          child: Scaffold(
            appBar: PircTopBar.appBar(
              centerTitle: true,
              leading: IconButton(
                tooltip: 'Back',
                icon: const Icon(LucideIcons.chevronLeft),
                onPressed: () {},
              ),
              title:
                  'A very long workspace and conversation title that must not '
                  'overlap the search, versions and copy actions on either side',
              subtitle: 'A long subtitle that is also truncated in the bar',
              actions: [
                IconButton(
                  tooltip: 'Search',
                  icon: const Icon(LucideIcons.search),
                  onPressed: () {},
                ),
                IconButton(
                  tooltip: 'History',
                  icon: const Icon(LucideIcons.history),
                  onPressed: () {},
                ),
                IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(LucideIcons.copy),
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final title = tester.getRect(
        find.textContaining('A very long workspace'),
      );
      expect(title.left, greaterThanOrEqualTo(4 + 48));
      expect(title.right, lessThanOrEqualTo(320 - 3 * 48));
      expect(find.textContaining('A long subtitle'), findsOneWidget);
    },
  );

  testWidgets('desktop pane left-aligns at 16 or after a leading action', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        child: Scaffold(
          appBar: PircTopBar.appBar(
            centerTitle: false,
            title: 'Settings',
            actions: [
              IconButton(
                tooltip: 'Edit',
                icon: const Icon(LucideIcons.pencil),
                onPressed: () {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.getTopLeft(find.text('Settings')).dx, 16);
    final action = tester.getRect(
      find.widgetWithIcon(IconButton, LucideIcons.pencil),
    );
    expect(action.right, 700);

    await tester.pumpWidget(
      _app(
        child: Scaffold(
          appBar: PircTopBar.appBar(
            centerTitle: false,
            leading: IconButton(
              tooltip: 'Back',
              icon: const Icon(LucideIcons.chevronLeft),
              onPressed: () {},
            ),
            title: 'Account and this device',
            subtitle: 'ana',
          ),
        ),
      ),
    );
    expect(tester.getTopLeft(find.text('Account and this device')).dx, 72);
    expect(tester.getTopLeft(find.text('ana')).dx, 72);
  });

  testWidgets('supports a bottom band and keeps the title height in a body', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 600);
    addTearDown(tester.view.reset);
    var tab = 0;
    await tester.pumpWidget(
      _app(
        child: DefaultTabController(
          length: 2,
          child: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              appBar: PircTopBar.appBar(
                title: 'Project',
                bottom: TabBar(
                  onTap: (i) => setState(() => tab = i),
                  tabs: const [
                    Tab(text: 'Conversations'),
                    Tab(text: 'Resources'),
                  ],
                ),
                showDivider: true,
              ),
              body: Text('tab $tab'),
            ),
          ),
        ),
      ),
    );
    final bar = tester.widget<PircTopBar>(find.byType(PircTopBar));
    expect(bar.preferredSize.height, PircSize.topBar + kTextTabBarHeight);
    expect(tester.getRect(find.byType(PircTopBar)).height, 104);
    await tester.tap(find.text('Resources'));
    await tester.pumpAndSettle();
    expect(find.text('tab 1'), findsOneWidget);

    // In a body column (not Scaffold.appBar), expanded text grows the bar.
    await tester.pumpWidget(
      _app(
        textScale: 2,
        child: Scaffold(
          backgroundColor: const Color(0xFFF4EFE7),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PircTopBar(title: 'New pot', subtitle: 'Step 1 of 4 · Look'),
                const Expanded(child: SizedBox()),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.getRect(find.byType(PircTopBar)).height, greaterThan(56));
    expect(tester.takeException(), isNull);
  });

  testWidgets('follows the theme alignment when centerTitle is omitted', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 600);
    addTearDown(tester.view.reset);
    final theme = PircTheme.of(Brightness.light).copyWith(
      appBarTheme: PircTheme.of(
        Brightness.light,
      ).appBarTheme.copyWith(centerTitle: false),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          appBar: PircTopBar.appBar(
            leading: IconButton(
              tooltip: 'Back',
              icon: const Icon(LucideIcons.chevronLeft),
              onPressed: () {},
            ),
            title: 'Settings',
          ),
          body: const SizedBox(),
        ),
      ),
    );
    expect(tester.getTopLeft(find.text('Settings')).dx, 72);
  });

  testWidgets('appBar factory follows the AppBarTheme surface and text', (
    tester,
  ) async {
    final base = PircTheme.of(Brightness.light);
    final theme = base.copyWith(
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: const Color(0xFFEFF1F4),
        foregroundColor: const Color(0xFF1E3256),
        centerTitle: false,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          appBar: PircTopBar.appBar(
            title: 'Settings',
            subtitle: 'Grouped page',
          ),
          body: const SizedBox(),
        ),
      ),
    );
    final surface = find
        .descendant(
          of: find.byType(PircTopBar),
          matching: find.byType(Material),
        )
        .first;
    expect(tester.widget<Material>(surface).color, const Color(0xFFEFF1F4));
    expect(
      tester.widget<Text>(find.text('Settings')).style?.color,
      const Color(0xFF1E3256),
    );
    final subtitle = tester.widget<Text>(find.text('Grouped page'));
    expect(subtitle.style?.fontSize, PircType.captionSmall.size);
    expect(subtitle.style?.height, 16 / 12);
    expect(tester.getTopLeft(find.text('Settings')).dx, 16);
  });

  testWidgets('a wide leading row is constrained to its leadingWidth', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        child: Scaffold(
          appBar: PircTopBar.appBar(
            centerTitle: true,
            leadingWidth: 96,
            leading: Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  icon: const Icon(LucideIcons.chevronLeft),
                  onPressed: () {},
                ),
                IconButton(
                  tooltip: 'Search',
                  icon: const Icon(LucideIcons.search),
                  onPressed: () {},
                ),
              ],
            ),
            title: 'New session',
            actions: [
              IconButton(
                tooltip: 'Panels',
                icon: const Icon(LucideIcons.panelLeft),
                onPressed: () {},
              ),
              IconButton(
                tooltip: 'Access',
                icon: const Icon(LucideIcons.shield),
                onPressed: () {},
              ),
            ],
          ),
          body: const SizedBox(),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester
          .getRect(find.widgetWithIcon(IconButton, LucideIcons.chevronLeft))
          .left,
      0,
    );
    expect(
      tester.getRect(find.widgetWithIcon(IconButton, LucideIcons.search)).left,
      48,
    );
    final title = tester.getRect(find.text('New session'));
    expect(title.width, greaterThan(40));
    expect(title.center.dx, closeTo(375 / 2, 0.6));
    expect(title.left, greaterThanOrEqualTo(96 + 16));
    expect(title.right, lessThanOrEqualTo(375 - 96 - 16));
  });

  testWidgets('appBar form implies a drawer button when the scaffold has a '
      'drawer', (tester) async {
    await tester.pumpWidget(
      _app(
        child: Scaffold(
          drawer: const Drawer(child: Text('Drawer body')),
          appBar: PircTopBar.appBar(title: 'Work'),
          body: const SizedBox(),
        ),
      ),
    );
    expect(find.byType(BackButton), findsNothing);
    final drawer = find.byType(DrawerButton);
    expect(drawer, findsOneWidget);
    await tester.tap(drawer);
    await tester.pumpAndSettle();
    expect(find.text('Drawer body'), findsOneWidget);
  });

  testWidgets('appBar form implies a back button when the route can pop', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        child: Builder(
          builder: (context) => Scaffold(
            appBar: PircTopBar.appBar(title: 'Root'),
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: PircTopBar.appBar(title: 'Detail'),
                      body: const Text('Detail body'),
                    ),
                  ),
                ),
                child: const Text('Open detail'),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(BackButton), findsNothing);
    await tester.tap(find.text('Open detail'));
    await tester.pumpAndSettle();
    expect(find.text('Detail body'), findsOneWidget);
    final back = find.byType(BackButton);
    expect(back, findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('Root'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets('raw top bar does not imply leading controls', (tester) async {
    await tester.pumpWidget(
      _app(
        child: Scaffold(
          drawer: const Drawer(child: Text('Drawer body')),
          appBar: const PreferredSize(
            preferredSize: Size.fromHeight(PircSize.topBar),
            child: PircTopBar(title: 'Custom'),
          ),
          body: const SizedBox(),
        ),
      ),
    );
    expect(find.byType(BackButton), findsNothing);
    expect(find.byType(DrawerButton), findsNothing);
  });

  testWidgets('a title without a subtitle stays vertically centred', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        child: Scaffold(
          appBar: PircTopBar.appBar(centerTitle: true, title: 'Calendar'),
          body: const SizedBox(),
        ),
      ),
    );
    final bar = tester.getRect(find.byType(PircTopBar));
    final title = tester.getRect(find.text('Calendar'));
    expect(title.center.dy, closeTo(bar.center.dy, 0.6));
  });
}
