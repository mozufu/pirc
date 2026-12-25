// What a diagnostic event may hold: route patterns, error types and frames.
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/diagnostics/diagnostic_event.dart';

class _Trace implements StackTrace {
  _Trace(this.text);
  final String text;
  @override
  String toString() => text;
}

void main() {
  test('a route keeps its words and replaces every name', () {
    expect(
      diagnosticRoute('/api/sessions/1f3b-9c/commands/abc'),
      '/api/sessions/:id/commands/:id',
    );
    expect(
      diagnosticRoute('/api/pots/p%20q/memory/e1?query=secret'),
      '/api/pots/:id/memory/:id',
    );
    expect(
      diagnosticRoute('/api/sessions/s1/panel/files/content'),
      '/api/sessions/:id/panel/files/content',
    );
    expect(diagnosticRoute('/api/secret.txt'), '/api/:id');
    expect(diagnosticRoute('/api/a/b/c/d/e/f/g/h/i/j/k'), endsWith('/...'));
  });

  test('an error type is a name, never a message', () {
    expect(diagnosticErrorType(StateError('MARKER')), 'StateError');
    expect(diagnosticErrorType('MARKER'), 'String');
    expect(diagnosticErrorType(Exception('MARKER')), '_Exception');
  });

  test('frames come from the VM, a Web build and a compiled release', () {
    expect(
      [
        for (final frame in diagnosticFrames(
          _Trace(
            '#0      _Page.build.<anonymous closure> '
            '(package:pirc_app/src/x.dart:12:3)\n'
            '<asynchronous suspension>\n'
            '#1      Timer._fire (dart:async/timer.dart:9)\n'
            '#2      main (file:///Users/MARKER/x.dart:1:2)',
          ),
        ))
          frame.toJson(),
      ],
      [
        {
          'file': 'package:pirc_app/src/x.dart',
          'line': 12,
          'column': 3,
          'member': '_Page.build.<closure>',
        },
        {'file': 'dart:async/timer.dart', 'line': 9, 'member': 'Timer._fire'},
      ],
    );

    expect(
      [
        for (final frame in diagnosticFrames(
          _Trace(
            'Error: MARKER\n'
            '    at Object.a (https://MARKER.example/main.dart.js:3:14)\n'
            'b@https://MARKER.example/main.dart.js_1.part.js:5:6',
          ),
        ))
          frame.toJson(),
      ],
      [
        {'file': 'main.dart.js', 'line': 3, 'column': 14},
        {'file': 'main.dart.js_1.part.js', 'line': 5, 'column': 6},
      ],
    );

    const compiled =
        '*** *** ***\n'
        "build_id: '0123456789abcdef0123456789abcdef'\n"
        'isolate_dso_base: 7000, vm_dso_base: 7000\n'
        '    #00 abs 0000007b1c2d3e4f virt 00000000002d3e4f '
        '_kDartIsolateSnapshotInstructions+0x2d3e4f\n';
    expect(diagnosticFrames(_Trace(compiled)).single.toJson(), {
      'snapshot': 'isolate',
      'virt': '00000000002d3e4f',
      'offset': '2d3e4f',
    });
    expect(
      diagnosticBuildId(_Trace(compiled)),
      '0123456789abcdef0123456789abcdef',
    );
    expect(diagnosticBuildId(_Trace('#0 x')), isNull);
  });

  test('an event round-trips through its JSON', () {
    final event = DiagnosticEvent(
      DiagnosticType.commandEnded,
      time: 5,
      commandId: 'c-1',
      sessionId: 'node:s1',
      command: 'prompt',
      result: 'accepted',
      requestId: 'abcdefghij12',
      durationMs: 3,
    );
    expect(DiagnosticEvent.fromJson(event.toJson())!.toJson(), event.toJson());
  });

  test('a value that does not fit its field is left out or renamed', () {
    final json = DiagnosticEvent(
      DiagnosticType.requestFailed,
      time: 5,
      method: 'MARKER',
      code: 'MARKER text',
      failure: 'MARKER',
      requestId: 'MARKER',
      commandId: 'MARKER with spaces',
      sessionId: 'file.txt',
      command: 'MARKER text',
      result: 'MARKER',
      error: 'MARKER text: here!',
      buildId: 'MARKER',
    ).toJson();
    expect(json.toString(), isNot(contains('MARKER')));
    expect(json['method'], 'OTHER');
    expect(json['code'], 'other');
  });
}
