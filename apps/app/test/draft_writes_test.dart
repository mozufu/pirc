import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/connection/storage.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/router.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/harness.dart';
import 'support/session_fixture.dart';
import 'support/work_fixtures.dart';

const _field = Key('composer-field');
const _key = 'flutter.draft.s1';

/// Records each value written for a draft.
class _Writes extends SharedPreferencesStorePlatform {
  _Writes(this._inner);
  final SharedPreferencesStorePlatform _inner;
  final drafts = <String>[];

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (key == _key) drafts.add(value as String);
    return _inner.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) => _inner.remove(key);
  @override
  Future<bool> clear() => _inner.clear();
  @override
  Future<Map<String, Object>> getAll() => _inner.getAll();
}

Future<_Writes> _open(WidgetTester tester) async {
  final gateway = FixtureSession('streaming-turn.json').install();
  await pumpApp(
    tester,
    gateway: gateway,
    width: 375,
    height: 900,
    location: '/work?open=s1',
    overrides: [clockProvider.overrideWithValue(() => fixedNow)],
  );
  final writes = _Writes(SharedPreferencesStorePlatform.instance);
  SharedPreferencesStorePlatform.instance = writes;
  return writes;
}

Future<String> _type(WidgetTester tester, int count) async {
  var text = '';
  for (var i = 0; i < count; i++) {
    text += 'a';
    await tester.enterText(find.byKey(_field), text);
    await tester.pump(const Duration(milliseconds: 100));
  }
  return text;
}

void main() {
  appTest('typing writes the draft once, after the last key', (tester) async {
    final writes = await _open(tester);
    final text = await _type(tester, 50);
    expect(writes.drafts, isEmpty);
    await tester.pump(draftWriteDelay);
    expect(writes.drafts, [text]);
  });

  appTest('leaving the page writes the last draft at once', (tester) async {
    final writes = await _open(tester);
    final text = await _type(tester, 3);
    final context = tester.element(find.byKey(_field));
    ProviderScope.containerOf(context).read(routerProvider).go('/me');
    await tester.pump();
    expect(writes.drafts, [text]);
  });

  appTest('going to the background writes the last draft at once', (
    tester,
  ) async {
    final writes = await _open(tester);
    final text = await _type(tester, 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(writes.drafts, [text]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });

  test('a change of account keeps the last key with its owner', () async {
    SharedPreferences.setMockInitialValues({'draftsOwner': 'first'});
    final prefs = await SharedPreferences.getInstance();
    keepTypedDraft(prefs, 'draft.s1', 'half a thought');
    switchStoredDrafts(prefs, 'second');
    expect(prefs.getString('draft.s1'), isNull);
    expect(prefs.getString('heldDrafts.first.draft.s1'), 'half a thought');
  });

  appTest('a caret that only moves measures no text', (tester) async {
    await _open(tester);
    await tester.enterText(find.byKey(_field), 'A line that stays as it is.');
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    var painters = 0;
    void count(ObjectEvent event) {
      if (event is ObjectCreated && event.object is TextPainter) painters++;
    }

    final field = tester.widget<TextField>(find.byKey(_field));
    FlutterMemoryAllocations.instance.addListener(count);
    for (var offset = 0; offset < 10; offset++) {
      field.controller!.selection = TextSelection.collapsed(offset: offset);
      await tester.pump();
    }
    FlutterMemoryAllocations.instance.removeListener(count);
    expect(painters, 0);
    await tester.pump(draftWriteDelay);
  });
}
