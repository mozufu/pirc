import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/message_fold.dart';
import 'package:pirc_app/src/message_pictures.dart';
import 'package:pirc_app/src/render_bridge.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/markdown_text.dart';

const _reply = 'The **quick** brown fox jumps over the lazy dog.';
const _shown = 'The quick brown fox jumps over the lazy dog.';

/// A new message of a pot that appears bit by bit.
class _Host extends StatefulWidget {
  const _Host({
    super.key,
    this.body = _reply,
    this.reveal = true,
    this.motion = PircMotionPreference.full,
  });

  final String body;
  final bool reveal;
  final PircMotionPreference motion;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: appTheme(Brightness.light),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: PircMotionScope(
        preference: widget.motion,
        child: SingleChildScrollView(
          child: BubbleReading(
            viewportHeight: 600,
            expanded: _expanded,
            onExpandedChanged: (value) => setState(() => _expanded = value),
            expandLabel: 'Show full message',
            collapseLabel: 'Collapse',
            reveal: widget.reveal,
            selectTextLabel: 'Select text',
            onCopyWhole: () {},
            copyWholeLabel: 'Copy whole message',
            child: Bubble.document(
              parts: potMessageParts(messageId: 'm1', body: widget.body),
              avatar: const SizedBox.square(dimension: 28),
            ),
          ),
        ),
      ),
    ),
  );
}

String _visible(WidgetTester tester) =>
    drawnTextIn(tester, find.byType(PotMessageBody)).replaceAll('\uFFFC', '');

void main() {
  const step = Duration(milliseconds: 50);

  testWidgets('it grows, ends whole and is not played again', (tester) async {
    await tester.pumpWidget(const _Host());
    final first = _visible(tester);
    expect(first.length, lessThan(5));
    await tester.pump(step);
    await tester.pump(step);
    await tester.pump(step);
    final later = _visible(tester);
    expect(later.length, greaterThan(first.length));
    expect(later.length, lessThan(_shown.length));
    // A rebuild does not start it again.
    await tester.pumpWidget(const _Host());
    expect(_visible(tester), later);
    await tester.pumpAndSettle();
    expect(_visible(tester), _shown);
    await tester.pumpWidget(const _Host(reveal: false));
    await tester.pumpWidget(const _Host());
    await tester.pump(step);
    expect(_visible(tester), _shown);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a tap on the text shows it whole', (tester) async {
    await tester.pumpWidget(const _Host());
    await tester.pump(step);
    await tester.tapAt(
      tester.getTopLeft(find.byType(PotMessageBody)) + const Offset(4, 6),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 10));
    expect(_visible(tester), _shown);
  });

  testWidgets('with less motion the message is there at once, also when that '
      'is chosen meanwhile', (tester) async {
    for (final motion in [
      PircMotionPreference.reduced,
      PircMotionPreference.off,
    ]) {
      await tester.pumpWidget(_Host(key: ValueKey(motion), motion: motion));
      expect(_visible(tester), _shown);
    }
    await tester.pumpWidget(const _Host(key: ValueKey('change')));
    await tester.pump(step);
    expect(_visible(tester), isNot(_shown));
    await tester.pumpWidget(
      const _Host(key: ValueKey('change'), motion: PircMotionPreference.off),
    );
    expect(_visible(tester), _shown);
    await tester.pumpWidget(const _Host(key: ValueKey('change')));
    await tester.pump(step);
    expect(_visible(tester), _shown);
  });

  testWidgets('it is read out whole, never in parts', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(const _Host());
    expect(find.bySemanticsLabel(_shown), findsOneWidget);
    await tester.pump(step);
    expect(find.bySemanticsLabel(_shown), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(_shown), findsOneWidget);
    handle.dispose();
  });

  testWidgets('it waits while the menu is open', (tester) async {
    await tester.pumpWidget(const _Host());
    await tester.longPressAt(
      tester.getTopLeft(find.byType(PotMessageBody)) + const Offset(4, 6),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Copy whole message'), findsOneWidget);
    final paused = _visible(tester);
    expect(paused, isNot(_shown));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_visible(tester), paused);
    await tester.tap(find.text('Copy whole message'));
    await tester.pumpAndSettle();
    expect(_visible(tester), _shown);
  });

  testWidgets('a long one folds, and opens whole', (tester) async {
    final body = [for (var i = 1; i <= 30; i++) 'Line $i'].join('\n');
    await tester.pumpWidget(_Host(body: body));
    await tester.pumpAndSettle();
    expect(_visible(tester), isNot(contains('Line 30')));
    await tester.tap(find.text('Show full message'));
    await tester.pumpAndSettle();
    expect(_visible(tester), contains('Line 30'));
    expect(find.text('Collapse'), findsOneWidget);
  });

  testWidgets('a family of joined people is one character', (tester) async {
    const emoji = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}';
    await tester.pumpWidget(_Host(body: List.filled(10, emoji).join()));
    expect(_visible(tester), '$emoji$emoji');
    await tester.pumpAndSettle();
    expect(_visible(tester), List.filled(10, emoji).join());
  });
}
