import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_app/src/work/work_data.dart';
import 'package:pirc_app/src/work/work_list_screen.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/fonts.dart';
import 'support/harness.dart';
import 'support/work_fixtures.dart';

WorkList _build(
  WorkFixture f, [
  WorkFilter filter = WorkFilter.all,
  String q = '',
]) => buildWorkList(
  sessions: f.parsedSessions,
  workspaces: f.parsedWorkspaces,
  works: f.parsedWorks,
  pots: f.parsedPots,
  approvals: f.parsedApprovals,
  filter: filter,
  query: q,
);

List<String> _titles(WorkList list) => [
  for (final group in list.groups)
    for (final item in group.items) item.title,
];

Future<FakeGateway> _pumpWork(
  WidgetTester tester, {
  WorkFixture? fixture,
  double width = 375,
  double height = 812,
}) async {
  final gateway = (fixture ?? WorkFixture()).install();
  await pumpApp(
    tester,
    gateway: gateway,
    width: width,
    height: height,
    location: '/work',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  return gateway;
}

void _proposalTests() {
  testWidgets('a proposed schedule or calendar change needs you', (
    tester,
  ) async {
    final fixture = WorkFixture();
    final gateway = fixture.install();
    gateway.capabilities = capabilitiesJson(pendingProposals: true);
    final before = _build(fixture).needsYou;
    final quiet = fixture.parsedSessions
        .firstWhere((s) => s.runStatus != 'waiting_input')
        .id;
    gateway.json['GET /api/pending-proposals'] = (_) => {
      'proposals': [
        for (final kind in ['schedule', 'memory'])
          {
            'sessionId': kind == 'schedule' ? quiet : 'elsewhere',
            'interactionId': 'p-$kind',
            'epoch': '0',
            'kind': kind,
            'title': 'Schedule this task?',
          },
      ],
    };
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 2000,
      location: '/work',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    await tester.pumpAndSettle();
    expect(container.read(workBadgeProvider), before + 1);
    final list = container.read(workListProvider).value!;
    final row = list.groups
        .expand((group) => group.items)
        .whereType<SessionItem>()
        .firstWhere((item) => item.session.id == quiet);
    expect(row.needsYou, isTrue);
    expect(find.byType(NeedsYouIcon), findsNWidgets(before + 1));
  });
}

void _placeholderNameTests() {
  testWidgets('a new session\'s placeholder name is in the app\'s language', (
    tester,
  ) async {
    final fixture = WorkFixture();
    fixture.sessions.add(
      sessionJson(
        's-new',
        placeholderSessionName,
        pinned: true,
        updatedAt: fixedNow.millisecondsSinceEpoch,
      ),
    );
    await pumpApp(
      tester,
      gateway: fixture.install(),
      width: 375,
      location: '/work',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    expect(find.textContaining('新對話', findRichText: true), findsOneWidget);
    expect(
      find.textContaining(placeholderSessionName, findRichText: true),
      findsNothing,
    );
  });
}

Future<void> _openActions(WidgetTester tester, String title) async {
  await tester.longPress(find.textContaining(title, findRichText: true));
  await tester.pumpAndSettle();
}

/// The second line of a row: `host · <symbol> state`.
Finder _stateLine(String host, String state, {bool withSymbol = true}) =>
    find.textContaining(
      RegExp(
        '^${RegExp.escape(host)} · '
        '${withSymbol ? '\uFFFC ' : ''}${RegExp.escape(state)}\$',
      ),
      findRichText: true,
    );

/// The rendered colour of the leaf span containing [text].
Color? _spanColor(WidgetTester tester, String text) {
  final rich = tester.widget<Text>(
    find.descendant(
      of: find.byType(WorkRow),
      matching: find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.textSpan != null &&
            w.textSpan!.toPlainText().contains(text),
      ),
    ),
  );
  final span = rich.textSpan!;
  final position = TextPosition(offset: span.toPlainText().indexOf(text));
  return span.getSpanForPosition(position)?.style?.color;
}

Future<void> _chip(WidgetTester tester, String label) async {
  final chip = find.descendant(
    of: find.byType(FilterChips<WorkFilter>),
    matching: find.text(label),
  );
  await tester.dragUntilVisible(
    chip,
    find.byType(FilterChips<WorkFilter>),
    const Offset(-80, 0),
  );
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

void main() {
  _placeholderNameTests();
  _proposalTests();
  group('the list', () {
    test('rows are grouped by project, newest group first; '
        'unknown projects are "No project", last', () {
      final list = _build(WorkFixture());
      expect(
        [for (final g in list.groups) g.workspaceId],
        ['laptop:pirc', 'ci:pirc', 'laptop:travel', null],
      );
      expect(
        [for (final g in list.groups) g.name],
        ['pirc mobile', 'pirc mobile', 'Travel', null],
      );
    });

    test('pinned first, then newest; settled last', () {
      final fixture = WorkFixture()
        ..sessions.add(
          sessionJson(
            's-old',
            'Old and settled',
            settled: true,
            updatedAt: at(10, 59),
          ),
        );
      final group = _build(fixture).groups.first;
      expect(
        [for (final item in group.items) item.title],
        [
          'Flutter tablet layouts',
          'Compare three API specs',
          'Fix the login keyboard',
          'Old and settled',
        ],
      );
    });

    test('each filter keeps its rows', () {
      final f = WorkFixture();
      expect(_titles(_build(f, WorkFilter.needsYou)), [
        'Compare three API specs',
        'Check the nightly test',
      ]);
      expect(_titles(_build(f, WorkFilter.running)), [
        'Add iPad keyboard tests',
        'Fix the login keyboard',
      ]);
      expect(_titles(_build(f, WorkFilter.mine)), [
        'Flutter tablet layouts',
        'Fix the login keyboard',
        'Weekend trip budget',
      ]);
      expect(_titles(_build(f, WorkFilter.pots)), [
        'Compare three API specs',
        'Check the nightly test',
        'Add iPad keyboard tests',
      ]);
      expect(_build(f).needsYou, 2);
      expect(_build(f, WorkFilter.running).needsYou, 2, reason: 'all rows');
    });

    test('who started a row: a pot work, a schedule or the user', () {
      final items = {
        for (final g in _build(WorkFixture()).groups)
          for (final i in g.items) i.title: i,
      };
      final nightly = items['Check the nightly test']! as SessionItem;
      expect((nightly.source as FromPot).potName, 'Tester');
      final daily = items['Morning test run']! as SessionItem;
      expect((daily.source as FromSchedule).title, 'Every morning');
      expect(daily.mine, isFalse, reason: 'a schedule is not "Mine"');
      expect((items['Fix the login keyboard']! as SessionItem).mine, isTrue);
      final approval = items['Compare three API specs']! as ApprovalItem;
      expect(approval.potName, 'Butler');
    });

    test('search matches names and project names on the device', () {
      final f = WorkFixture();
      expect(_titles(_build(f, WorkFilter.all, 'IPAD')), [
        'Add iPad keyboard tests',
      ]);
      expect(_titles(_build(f, WorkFilter.all, 'travel')), [
        'Weekend trip budget',
      ]);
    });
  });

  testWidgets('rows show the source, the host and the state with text', (
    tester,
  ) async {
    await _pumpWork(tester);
    expect(
      find.text('Fix the login keyboard  You', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Check the nightly test  From Tester', findRichText: true),
      findsOneWidget,
    );
    expect(_stateLine('Laptop', 'Running'), findsOneWidget);
    expect(
      _stateLine('CI-runner', 'Waiting for your answer', withSymbol: false),
      findsOneWidget,
    );
    expect(_stateLine('Laptop', 'Settled'), findsOneWidget);
    expect(
      find.textContaining(
        'Not started · waiting for you to approve Claude Opus',
        findRichText: true,
      ),
      findsOneWidget,
    );
    final warning = PircTheme.colors(Brightness.light)['text.warning'];
    expect(_spanColor(tester, 'Waiting for your answer'), warning);
    expect(
      _spanColor(tester, 'waiting for you to approve Claude Opus'),
      warning,
    );
    expect(
      find.descendant(
        of: find.byType(WorkListScreen),
        matching: find.byType(Divider),
      ),
      findsNothing,
    );
    expect(find.text('Needs you'), findsOneWidget);
    expect(find.text('10:42'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    // The Work tab badge counts Needs you.
    final scaffold = tester.widget<AdaptiveScaffold>(
      find.byType(AdaptiveScaffold),
    );
    expect(scaffold.destinations[1].badge, 2);
  });

  testWidgets('work rows use compact 64 rows and quiet project headers', (
    tester,
  ) async {
    await _pumpWork(tester);
    final rows = find.byType(WorkRow);
    expect(rows, findsWidgets);
    for (final element in rows.evaluate()) {
      final rect = tester.getRect(
        find.byElementPredicate((candidate) => candidate == element),
      );
      expect(rect.height, closeTo(64, 0.01));
    }

    final colors = PircTheme.colors(Brightness.light);
    final project = find.text('pirc mobile').first;
    final title = tester.widget<Text>(project);
    expect(title.style?.fontSize, PircType.labelSection.size);
    expect(title.style?.fontWeight, FontWeight.w600);
    expect(title.style?.color, colors['text.muted']);
    final header = find
        .ancestor(of: project, matching: find.byType(InkWell))
        .first;
    final folder = find.descendant(
      of: header,
      matching: find.byIcon(LucideIcons.folder),
    );
    final icon = tester.widget<Icon>(folder);
    expect(icon.size, PircSize.iconInline);
    expect(icon.color, colors['text.muted']);
    final count = tester.widget<Text>(
      find.descendant(of: header, matching: find.text('3')).first,
    );
    expect(count.style?.fontSize, PircType.labelSection.size);
    expect(count.style?.fontWeight, FontWeight.w400);
  });

  testWidgets('work rows and project headers stay in bounds at 320 with 200% '
      'text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpWork(tester, width: 320, height: 1800);
    expect(tester.takeException(), isNull);
    final rows = find.byType(WorkRow);
    expect(rows, findsWidgets);
    for (final element in rows.evaluate()) {
      final row = find.byElementPredicate((candidate) => candidate == element);
      final rect = tester.getRect(row);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      expect(rect.height, greaterThanOrEqualTo(64));
      for (final child in tester.widgetList<Text>(
        find.descendant(of: row, matching: find.byType(Text)),
      )) {
        final textFinder = find.byWidget(child);
        if (textFinder.evaluate().isEmpty) continue;
        final textRect = tester.getRect(textFinder.first);
        expect(textRect.left, greaterThanOrEqualTo(rect.left));
        expect(textRect.right, lessThanOrEqualTo(rect.right));
      }
      final marks = find.descendant(
        of: row,
        matching: find.byType(NeedsYouIcon),
      );
      if (marks.evaluate().isNotEmpty) {
        final markRect = tester.getRect(marks.first);
        expect(markRect.right, lessThanOrEqualTo(rect.right - 16));
        expect(markRect.bottom, lessThanOrEqualTo(rect.bottom));
      }
    }
    for (final project in find.text('pirc mobile').evaluate()) {
      final header = find
          .ancestor(
            of: find.byElementPredicate((candidate) => candidate == project),
            matching: find.byType(InkWell),
          )
          .first;
      final rect = tester.getRect(header);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      final titleRect = tester.getRect(
        find.byElementPredicate((candidate) => candidate == project),
      );
      expect(titleRect.left, greaterThanOrEqualTo(rect.left));
      expect(titleRect.right, lessThanOrEqualTo(rect.right));
    }
  });

  testWidgets('effect approvals keep gold text without a diamond', (
    tester,
  ) async {
    final fixture = WorkFixture();
    fixture.effectApprovals.add({
      'id': 'e-open',
      'potId': 'p-butler',
      'op': 'browser.open',
      'target': 'example.com',
      'effectClass': 'raw_page_access',
      'state': 'pending',
      'createdAt': at(10, 46),
    });
    await _pumpWork(tester, fixture: fixture);
    const state = 'Waiting for you · browser.open · Reads a web page itself';
    expect(find.text(state, findRichText: true), findsOneWidget);
    expect(
      _spanColor(tester, state),
      PircTheme.colors(Brightness.light)['text.warning'],
    );
  });

  testWidgets('each filter shows its note', (tester) async {
    await _pumpWork(tester);
    await _chip(tester, 'Needs you');
    expect(
      find.textContaining('Reading it is not handling it'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Fix the login keyboard', findRichText: true),
      findsNothing,
    );
    await _chip(tester, 'Mine');
    expect(find.text('Only the work you opened.'), findsOneWidget);
    await _chip(tester, 'Opened by pots');
    expect(find.textContaining('take it over'), findsOneWidget);
    await tester.drag(
      find.byType(FilterChips<WorkFilter>),
      const Offset(400, 0),
    );
    await tester.pumpAndSettle();
    await _chip(tester, 'Running');
    expect(find.textContaining('Reading it'), findsNothing);
    expect(find.textContaining('take it over'), findsNothing);
  });

  testWidgets('the search field filters on the device', (tester) async {
    final gateway = await _pumpWork(tester);
    final reads = gateway.sent('GET', '/api/sessions').length;
    await tester.enterText(find.byType(TextField), 'travel');
    await tester.pumpAndSettle();
    expect(
      find.text('Weekend trip budget  You', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Fix the login keyboard  You', findRichText: true),
      findsNothing,
    );
    expect(gateway.sent('GET', '/api/sessions').length, reads);
  });

  testWidgets('search is a compact 44 field that keeps focus and query', (
    tester,
  ) async {
    final gateway = WorkFixture().install();
    final container = await pumpApp(
      tester,
      gateway: gateway,
      width: 375,
      height: 812,
      location: '/work',
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    final reads = gateway.sent('GET', '/api/sessions').length;
    final search = find.byType(TextField);
    expect(search, findsOneWidget);
    expect(tester.getSize(search).height, PircSize.touchTargetMin);
    final decoration = tester.widget<TextField>(search).decoration!;
    final colors = PircTheme.colors(Brightness.light);
    expect(decoration.filled, isTrue);
    expect(decoration.fillColor, colors['fill.hover']);
    expect(decoration.hintStyle?.color, colors['text.muted']);
    expect((decoration.prefixIcon! as Icon).size, PircSize.iconRow);
    final idle = decoration.border! as OutlineInputBorder;
    expect(idle.borderRadius, BorderRadius.circular(PircRadius.md));
    expect(idle.borderSide, BorderSide.none);
    final focused = decoration.focusedBorder! as OutlineInputBorder;
    expect(focused.borderRadius, BorderRadius.circular(PircRadius.md));
    expect(focused.borderSide.color, colors['accent.default']);
    expect(focused.borderSide.width, PircSize.strokeFocus);

    await tester.tap(search);
    await tester.pump();
    final editable = tester.widget<EditableText>(
      find.descendant(of: search, matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);

    const keyboard = 300.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(search);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(812 - keyboard));
    expect(editable.focusNode.hasFocus, isTrue);

    await tester.enterText(search, 'travel');
    await tester.pumpAndSettle();
    expect(
      find.text('Weekend trip budget  You', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Fix the login keyboard  You', findRichText: true),
      findsNothing,
    );
    expect(tester.widget<TextField>(search).controller?.text, 'travel');

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    container.read(themeModeProvider.notifier).select(ThemeMode.dark);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'travel',
    );
    expect(
      find.text('Weekend trip budget  You', findRichText: true),
      findsOneWidget,
    );
    expect(gateway.sent('GET', '/api/sessions').length, reads);
  });

  testWidgets('search grows for 200% text without clipping', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpWork(tester);
    final search = find.byType(TextField);
    expect(tester.getSize(search).height, greaterThan(PircSize.touchTargetMin));
    await tester.enterText(search, 'travel');
    await tester.pumpAndSettle();
    expect(
      find.text('Weekend trip budget  You', findRichText: true),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final (hint, path) in [
    ('sessions_changed', '/api/sessions'),
    ('pots_changed', '/api/pot-works'),
    ('approvals_changed', '/api/model-approvals'),
  ]) {
    testWidgets('$hint reads $path again', (tester) async {
      final fixture = WorkFixture();
      final gateway = await _pumpWork(tester, fixture: fixture);
      final before = gateway.sent('GET', path).length;
      fixture.sessions.add(
        sessionJson('s-new', 'A new one', updatedAt: at(10, 59)),
      );
      fixture.approvals.clear();
      fixture.works.clear();
      gateway.socket('/api/hints')!.push({'type': hint});
      await tester.pumpAndSettle();
      expect(gateway.sent('GET', path).length, before + 1);
      switch (hint) {
        case 'sessions_changed':
          expect(
            find.text('A new one  You', findRichText: true),
            findsOneWidget,
          );
        case 'pots_changed':
          expect(
            find.text('Check the nightly test  You', findRichText: true),
            findsOneWidget,
            reason: 'without its pot work the row is the user\'s',
          );
        case 'approvals_changed':
          expect(
            find.textContaining('approve Claude Opus', findRichText: true),
            findsNothing,
          );
      }
    });
  }

  group('row actions', () {
    testWidgets('rename sends the new name', (tester) async {
      final gateway = await _pumpWork(tester);
      gateway.json['PATCH /api/sessions/s-fix'] = (r) => {
        'session': sessionJson('s-fix', 'Fixed'),
      };
      await _openActions(tester, 'Fix the login keyboard  You');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('rename-field')), 'Keyboard');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(gateway.sent('PATCH', '/api/sessions/s-fix').single.json, {
        'name': 'Keyboard',
      });
    });

    testWidgets('pin and settle toggle', (tester) async {
      final gateway = await _pumpWork(tester);
      gateway.json['PATCH /api/sessions/s-fix'] = (r) => {
        'session': sessionJson('s-fix', 'x'),
      };
      gateway.json['PATCH /api/sessions/s-flutter'] = (r) => {
        'session': sessionJson('s-flutter', 'x'),
      };
      await _openActions(tester, 'Fix the login keyboard  You');
      await tester.tap(find.text('Pin'));
      await tester.pumpAndSettle();
      await _openActions(tester, 'Flutter tablet layouts  You');
      await tester.tap(find.text('Unpin'));
      await tester.pumpAndSettle();
      await _openActions(tester, 'Fix the login keyboard  You');
      await tester.tap(find.text('Settle'));
      await tester.pumpAndSettle();
      expect(
        [
          for (final r in gateway.requests.where((r) => r.method == 'PATCH'))
            r.json,
        ],
        [
          {'pinned': true},
          {'pinned': false},
          {'settled': true},
        ],
      );
    });

    testWidgets('deleting a running scheduled run says that it stops', (
      tester,
    ) async {
      final fixture = WorkFixture();
      fixture.sessions.first['origin'] = {
        'kind': 'schedule',
        'scheduleId': 's1',
        'title': 'Nightly',
      };
      await _pumpWork(tester, fixture: fixture);
      await _openActions(tester, 'Fix the login keyboard');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      expect(find.textContaining('scheduled run in it stops'), findsOneWidget);
    });

    testWidgets('delete asks first; a refusal is shown', (tester) async {
      final gateway = await _pumpWork(tester);
      gateway.json['DELETE /api/sessions/s-fix'] = (r) =>
          apiError(409, 'run_active', 'Stop the work before deleting it');
      await _openActions(tester, 'Fix the login keyboard  You');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this work?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(gateway.sent('DELETE', '/api/sessions/s-fix'), isEmpty);
      await _openActions(tester, 'Fix the login keyboard  You');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(gateway.sent('DELETE', '/api/sessions/s-fix'), hasLength(1));
      expect(
        find.text('That did not work: Stop the work before deleting it'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('work-row-error-s-fix')),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('an unknown row action checks the list and never repeats', (
      tester,
    ) async {
      final gateway = await _pumpWork(tester);
      gateway.json['DELETE /api/sessions/s-fix'] = (r) =>
          throw const TransportException('response lost');
      await _openActions(tester, 'Fix the login keyboard  You');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('work-row-error-s-fix')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Not sure this change reached the Gateway. Check the work list; it '
          'was not sent again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check status'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      final deletes = gateway.sent('DELETE', '/api/sessions/s-fix').length;
      expect(deletes, 1);
      final reads = gateway.sent('GET', '/api/sessions').length;
      await tester.tap(find.byKey(const ValueKey('work-row-check-s-fix')));
      await tester.pumpAndSettle();
      expect(gateway.sent('GET', '/api/sessions').length, greaterThan(reads));
      expect(gateway.sent('DELETE', '/api/sessions/s-fix').length, deletes);
      expect(find.byKey(const ValueKey('work-row-error-s-fix')), findsNothing);
    });

    testWidgets(
      'a delayed or failed row check keeps its notice and never repeats',
      (tester) async {
        final gateway = await _pumpWork(tester);
        final originalRead = gateway.json.remove('GET /api/sessions')!;
        Completer<ApiResponse?>? heldRead;
        gateway.routes.insert(0, (request) {
          if (request.method == 'GET' && request.path == '/api/sessions') {
            final held = heldRead;
            return held != null
                ? held.future
                : reply(200, originalRead(request));
          }
          return null;
        });
        gateway.json['DELETE /api/sessions/s-fix'] = (r) =>
            throw const TransportException('response lost');
        await _openActions(tester, 'Fix the login keyboard  You');
        await tester.tap(find.text('Delete…'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('work-row-error-s-fix')),
          findsOneWidget,
        );
        final deletes = gateway.sent('DELETE', '/api/sessions/s-fix').length;
        expect(deletes, 1);

        final pending = Completer<ApiResponse?>();
        heldRead = pending;
        final reads = gateway.sent('GET', '/api/sessions').length;
        await tester.tap(find.byKey(const ValueKey('work-row-check-s-fix')));
        await tester.pump();
        expect(gateway.sent('GET', '/api/sessions').length, reads + 1);
        expect(
          find.byKey(const ValueKey('work-row-error-s-fix')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('work-row-check-s-fix')),
              )
              .onPressed,
          isNull,
        );
        await tester.longPress(
          find.textContaining('Fix the login keyboard', findRichText: true),
        );
        await tester.pump();
        expect(find.text('Delete…'), findsNothing);

        pending.completeError(const TransportException('still lost'));
        heldRead = null;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('work-row-error-s-fix')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Not sure this change reached the Gateway. Check the work list; '
            'it was not sent again.',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey('work-row-check-s-fix')),
              )
              .onPressed,
          isNotNull,
        );
        expect(gateway.sent('DELETE', '/api/sessions/s-fix').length, deletes);

        await tester.tap(find.byKey(const ValueKey('work-row-check-s-fix')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('work-row-error-s-fix')),
          findsNothing,
        );
        expect(gateway.sent('DELETE', '/api/sessions/s-fix').length, deletes);
      },
    );

    testWidgets('a pending row action ignores another press and disposal', (
      tester,
    ) async {
      final gateway = await _pumpWork(tester);
      gateway.json.remove('DELETE /api/sessions/s-fix');
      final pending = Completer<ApiResponse?>();
      gateway.routes.insert(0, (request) {
        if (request.method == 'DELETE' &&
            request.path == '/api/sessions/s-fix') {
          return pending.future;
        }
        return null;
      });
      await _openActions(tester, 'Fix the login keyboard  You');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pump();
      expect(gateway.sent('DELETE', '/api/sessions/s-fix'), hasLength(1));
      await tester.longPress(
        find.textContaining('Fix the login keyboard', findRichText: true),
      );
      await tester.pump();
      expect(find.text('Delete…'), findsNothing);
      await disposeApp(tester);
      pending.completeError(const TransportException('response lost'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(gateway.sent('DELETE', '/api/sessions/s-fix'), hasLength(1));
    });

    testWidgets('a work conversation a pot opened can be deleted', (
      tester,
    ) async {
      final gateway = await _pumpWork(tester);
      gateway.json['DELETE /api/sessions/s-ipad'] = (r) => {'ok': true};
      await _openActions(tester, 'Add iPad keyboard tests  From Tester');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(gateway.sent('DELETE', '/api/sessions/s-ipad'), hasLength(1));
      expect(find.textContaining('That did not work'), findsNothing);
    });

    testWidgets('opening an unread session marks it read', (tester) async {
      final gateway = await _pumpWork(tester);
      gateway.json['POST /api/sessions/s-nightly/read'] = (r) => {
        'session': sessionJson('s-nightly', 'x'),
      };
      await tester.tap(
        find.text('Check the nightly test  From Tester', findRichText: true),
      );
      await tester.pumpAndSettle();
      expect(
        gateway.sent('POST', '/api/sessions/s-nightly/read'),
        hasLength(1),
      );
      // A read row does not mark again.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Fix the login keyboard  You', findRichText: true),
      );
      await tester.pumpAndSettle();
      expect(gateway.sent('POST', '/api/sessions/s-fix/read'), isEmpty);
    });

    testWidgets('a model approval row opens its sheet, not a conversation', (
      tester,
    ) async {
      final gateway = await _pumpWork(tester);
      await tester.tap(
        find.text('Compare three API specs  From Butler', findRichText: true),
      );
      await tester.pumpAndSettle();
      expect(gateway.sent('GET', '/api/model-approvals/a-api'), hasLength(1));
      expect(find.byKey(const ValueKey('pirc-sheet')), findsOneWidget);
      expect(
        gateway.requests.where((r) => r.path.startsWith('/api/sessions/')),
        isEmpty,
      );
    });
  });

  testWidgets(
    'needs-you rows show one compact alert icon, tooltip and accessible name',
    (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpWork(tester);
      final warning = PircTheme.colors(Brightness.light)['text.warning'];
      final marks = find.byType(NeedsYouIcon);
      expect(marks, findsNWidgets(2));
      expect(
        find.text('Needs you'),
        findsOneWidget,
        reason: 'filter chip only',
      );
      expect(find.byTooltip('Needs you'), findsNWidgets(2));
      for (final element in marks.evaluate()) {
        final mark = find.byElementPredicate(
          (candidate) => candidate == element,
        );
        expect(tester.getSize(mark), const Size.square(PircSize.iconInline));
        expect(
          find.descendant(of: mark, matching: find.byType(Text)),
          findsNothing,
        );
        final icon = tester.widget<Icon>(
          find.descendant(of: mark, matching: find.byType(Icon)),
        );
        expect(icon.icon, LucideIcons.circleAlert);
        expect(icon.size, PircSize.iconInline);
        expect(icon.color, warning);
      }
      for (final title in [
        'Check the nightly test  From Tester',
        'Compare three API specs  From Butler',
      ]) {
        final row = find.ancestor(
          of: find.text(title, findRichText: true),
          matching: find.byType(WorkRow),
        );
        final data = tester.getSemantics(row).getSemanticsData();
        expect('Needs you'.allMatches(data.label).length, 1, reason: title);
        expect(data.tooltip, isEmpty, reason: title);
      }
      handle.dispose();
    },
  );

  testWidgets('the needs-you icon keeps its localized tooltip and name', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpApp(
      tester,
      gateway: WorkFixture().install(),
      width: 375,
      location: '/work',
      saved: Saved(
        prefs: {
          PrefKeys.gatewayUrl: 'https://gateway.test/',
          PrefKeys.language: 'zh-TW',
        },
      ),
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    expect(find.byTooltip('待你'), findsNWidgets(2));
    expect(find.text('待你'), findsNothing);
    final row = find.ancestor(
      of: find.textContaining('Check the nightly test', findRichText: true),
      matching: find.byType(WorkRow),
    );
    final data = tester.getSemantics(row).getSemanticsData();
    expect('待你'.allMatches(data.label).length, 1);
    expect(data.tooltip, isEmpty);
    handle.dispose();
  });

  group('golden images', () {
    for (final width in [375.0, 700.0, 1000.0, 1300.0]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets('Work list $width ${mode.name}', (tester) async {
          await tester.runAsync(loadGoldenFonts);
          final gateway = WorkFixture().install();
          final container = await pumpApp(
            tester,
            gateway: gateway,
            width: width,
            height: 900,
            location: '/work',
            overrides: [clockProvider.overrideWithValue(() => fixedNow)],
          );
          container.read(themeModeProvider.notifier).select(mode);
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'goldens/work_list_${width.toInt()}_${mode.name}.png',
            ),
          );
        }, tags: ['golden']);
      }
    }
  });
}
