// A terminal or browser stream that ends without saying why: the panel says
// "Disconnected", takes no input and attaches again (design: TerminalScreen).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/work/panels/terminal_panel.dart';
import 'package:xterm/xterm.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';

const _base = '/api/sessions/s2';
const _stream = '$_base/terminals/ab12cd34/stream';
const _browser = '$_base/browser/stream';
const _notice = 'Disconnected. Reconnecting…';

Future<FakeGateway> _panel(WidgetTester tester, String section) async {
  final gateway = FixtureSession('joined-mid-stream.json').install();
  gateway.json['GET $_base/terminals'] = (_) => {
    'terminals': [
      {
        'id': 'ab12cd34',
        'sessionId': 's2',
        'title': 'zsh',
        'cwd': '/w',
        'cols': 80,
        'rows': 24,
        'createdAt': 1,
        'exitCode': null,
        'exited': false,
      },
    ],
  };
  await pumpApp(
    tester,
    gateway: gateway,
    location: '/work?open=s2&side=panel:$section',
    reduceMotion: true,
  );
  await tester.pump(const Duration(seconds: 1));
  return gateway;
}

int _streams(FakeGateway gateway, String path) =>
    gateway.sockets.where((s) => s.target.path == path).length;

List<Map<Object?, Object?>> _sent(FakeGateway gateway, String type) => [
  for (final socket in gateway.sockets)
    if (socket.target.path == _stream)
      for (final message in socket.sent)
        if ((message! as Map)['type'] == type) message as Map,
];

/// A socket's end arrives in a microtask, which a frame then draws.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 10));
  await tester.pump();
}

Terminal _shown(WidgetTester tester) =>
    tester.widget<TerminalView>(find.byType(TerminalView)).terminal;

Future<FakeGateway> _terminal(WidgetTester tester) async {
  final gateway = await _panel(tester, 'terminal');
  await tester.tap(find.text('zsh'));
  await tester.pumpAndSettle();
  expect(find.byType(TerminalPage), findsOneWidget);
  gateway.socket(_stream)!.push({'type': 'ready', 'replay': r'$ '});
  await tester.pump();
  await tester.tap(find.text('Tab'));
  await tester.pump();
  expect(_sent(gateway, 'input'), hasLength(1));
  return gateway;
}

void main() {
  appTest('control: an idle terminal keeps working', (tester) async {
    final gateway = await _terminal(tester);
    await tester.pump(const Duration(seconds: 90));
    await tester.tap(find.text('Tab'));
    await tester.pump();
    expect(_sent(gateway, 'input'), hasLength(2));
    expect(_streams(gateway, _stream), 1);
    expect(find.text(_notice), findsNothing);
  });

  appTest('a cut terminal says so, takes no input and attaches again', (
    tester,
  ) async {
    final gateway = await _terminal(tester);
    // As a proxy does with an idle stream, or a lost network.
    gateway.socket(_stream)!.serverClose(1006);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    expect(find.text(_notice), findsOneWidget);
    expect(
      tester.widget<TerminalView>(find.byType(TerminalView)).readOnly,
      isTrue,
    );
    await tester.tap(find.text('Tab'));
    _shown(tester).textInput('typed while cut');
    await tester.pump(const Duration(seconds: 1));
    expect(_streams(gateway, _stream), 2);
    // Open again, but not answered yet: nothing is sent.
    expect(find.text(_notice), findsOneWidget);
    _shown(tester).textInput('still waiting');
    gateway.socket(_stream)!.push({'type': 'ready', 'replay': r'$ back'});
    await tester.pumpAndSettle();
    expect(find.text(_notice), findsNothing);
    expect(_sent(gateway, 'input'), hasLength(1));
    // The new replay replaces the screen rather than following it.
    final screen = _shown(tester).buffer.getText().trim();
    expect(screen, r'$ back');
  });

  appTest('trying again replaces the attempt under way', (tester) async {
    final gateway = await _terminal(tester);
    gateway.connectGate = Completer<void>();
    gateway.socket(_stream)!.serverClose(1006);
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
    final slow = gateway.socket(_stream)!;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    final second = gateway.socket(_stream)!;
    expect(_streams(gateway, _stream), 3);
    gateway.connectGate!.complete();
    gateway.connectGate = null;
    await _settle(tester);
    expect(slow.closedByClient, isTrue);
    expect(second.closedByClient, isFalse);

    // Open but not answered: trying again lets go of this one too.
    await tester.tap(find.text('Try again'));
    await _settle(tester);
    expect(second.closedByClient, isTrue);
    final third = gateway.socket(_stream)!;
    third.push({'type': 'ready', 'replay': r'$ back'});
    await _settle(tester);
    // The end of an earlier socket says nothing about the one in place.
    second.serverClose(1006);
    await tester.pump(const Duration(seconds: 60));
    expect(find.text(_notice), findsNothing);
    expect(_streams(gateway, _stream), 4);
    expect(third.closedByClient, isFalse);
  });

  appTest('a browser view keeps one stream when tried again', (tester) async {
    final gateway = await _panel(tester, 'browser');
    gateway.connectGate = Completer<void>();
    gateway.socket(_browser)!.serverClose(1006);
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
    final slow = gateway.socket(_browser)!;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    final second = gateway.socket(_browser)!;
    gateway.connectGate!.complete();
    gateway.connectGate = null;
    await _settle(tester);
    expect(slow.closedByClient, isTrue);
    second.push({
      'type': 'state',
      'state': {'url': 'about:blank', 'mode': 'user'},
    });
    await _settle(tester);
    slow.serverClose(1006);
    await tester.pump(const Duration(seconds: 60));
    expect(find.text(_notice), findsNothing);
    expect(_streams(gateway, _browser), 3);
    expect(second.closedByClient, isFalse);
  });

  appTest('the size on screen is sent when a terminal opens', (tester) async {
    final gateway = await _terminal(tester);
    final shown = _shown(tester);
    expect((shown.viewWidth, shown.viewHeight), isNot((80, 24)));
    final first = _sent(gateway, 'resize').first;
    expect((first['cols'], first['rows']), (shown.viewWidth, shown.viewHeight));
  });

  appTest('a terminal the host no longer has says so and stops', (
    tester,
  ) async {
    final gateway = await _terminal(tester);
    gateway.socket(_stream)!.serverClose(4404);
    await tester.pump(const Duration(seconds: 60));
    expect(
      find.text('This terminal is no longer running on the host.'),
      findsOneWidget,
    );
    expect(_streams(gateway, _stream), 1);
  });

  appTest('an exited terminal does not attach again', (tester) async {
    final gateway = await _terminal(tester);
    gateway.socket(_stream)!.push({'type': 'exit', 'exitCode': 0});
    await tester.pump();
    gateway.socket(_stream)!.serverClose(1000);
    await tester.pump(const Duration(seconds: 60));
    expect(find.text('Exited (0)'), findsOneWidget);
    expect(find.text(_notice), findsNothing);
    expect(_streams(gateway, _stream), 1);
  });

  appTest('a cut browser view says so, takes no input and attaches again', (
    tester,
  ) async {
    final gateway = await _panel(tester, 'browser');
    const state = {
      'type': 'state',
      'state': {'url': 'https://example.test/', 'mode': 'user'},
    };
    gateway.socket(_browser)!.push(state);
    await tester.pumpAndSettle();
    final first = gateway.socket(_browser)!;
    first.serverClose(1006);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    expect(find.text(_notice), findsOneWidget);
    await tester.tap(find.text('Return control'), warnIfMissed: false);
    await tester.pump(const Duration(seconds: 1));
    expect(_streams(gateway, _browser), 2);
    expect(gateway.socket(_browser)!.sent, isEmpty);
    gateway.socket(_browser)!.push(state);
    await tester.pumpAndSettle();
    expect(find.text(_notice), findsNothing);
    await tester.tap(find.text('Return control'));
    expect(gateway.socket(_browser)!.sent, hasLength(1));
  });
}
