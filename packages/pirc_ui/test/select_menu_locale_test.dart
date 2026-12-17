import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/select_menu_fixtures.dart';

class _ZhMaterialLocalizations extends DefaultMaterialLocalizations {
  const _ZhMaterialLocalizations();

  @override
  String get closeButtonTooltip => '關閉';

  @override
  String get closeButtonLabel => '關閉';

  @override
  String get modalBarrierDismissLabel => '關閉';
}

class _ZhCupertinoLocalizationsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _ZhCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'zh';

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      SynchronousFuture<CupertinoLocalizations>(
        const DefaultCupertinoLocalizations(),
      );

  @override
  bool shouldReload(_ZhCupertinoLocalizationsDelegate old) => false;
}

class _ZhMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _ZhMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'zh';

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture<MaterialLocalizations>(
        const _ZhMaterialLocalizations(),
      );

  @override
  bool shouldReload(_ZhMaterialLocalizationsDelegate old) => false;
}

Future<void> _pumpZh(WidgetTester tester, Widget home) => pumpPirc(
  tester,
  home,
  locale: const Locale('zh', 'TW'),
  localizationsDelegates: const [
    _ZhMaterialLocalizationsDelegate(),
    _ZhCupertinoLocalizationsDelegate(),
  ],
);

void main() {
  testWidgets('no hardcoded English hint or barrier label on zh', (
    tester,
  ) async {
    await _pumpZh(
      tester,
      Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectHost<String>(
              fieldKey: const Key('field'),
              label: '顏色',
              options: colorOptions(),
              initialValue: null,
            ),
            PircActionMenu<String>(
              key: const Key('actions'),
              items: actionOptions(),
              onSelected: (_) {},
            ),
          ],
        ),
      ),
    );
    expect(find.text('Select'), findsNothing);
    expect(find.text('Close'), findsNothing);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pumpAndSettle();
    expect(modalBarrierLabels(tester), contains('關閉'));
    expect(modalBarrierLabels(tester), isNot(contains('Dismiss')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('actions')));
    await tester.pumpAndSettle();
    expect(modalBarrierLabels(tester), contains('關閉'));
    expect(modalBarrierLabels(tester), isNot(contains('Dismiss')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'sheet close and barrier labels use MaterialLocalizations on zh',
    (tester) async {
      PircSelectResult<String>? result;
      await _pumpZh(
        tester,
        Builder(
          builder: (context) => Center(
            child: FilledButton(
              key: const Key('open'),
              onPressed: () async {
                result = await showPircSelectSheet<String>(
                  context,
                  options: colorOptions(),
                  value: 'blue',
                  title: '選顏色',
                );
              },
              child: const Text('開啟'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('關閉'), findsOneWidget);
      expect(find.byTooltip('Close'), findsNothing);
      expect(modalBarrierLabels(tester), contains('關閉'));
      expect(modalBarrierLabels(tester), isNot(contains('Dismiss')));
      await tester.tap(find.byTooltip('關閉'));
      await tester.pumpAndSettle();
      expect(result, isA<PircCancelled<String>>());
      expect(find.byKey(sheetKey), findsNothing);
    },
  );

  testWidgets('required form field uses only app-supplied localized messages', (
    tester,
  ) async {
    final formKey = GlobalKey<FormState>();
    await _pumpZh(
      tester,
      Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PircSelectFormField<String>(
                key: const Key('bare-required'),
                label: '主機',
                options: const [PircSelectOption(value: 'a', label: 'A')],
                isRequired: true,
                onChanged: (_) {},
              ),
              PircSelectFormField<String>(
                key: const Key('localized-required'),
                label: '模型',
                options: const [PircSelectOption(value: 'a', label: 'A')],
                isRequired: true,
                requiredHint: '必填',
                requiredMessage: '請選擇模型',
                onChanged: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Required'), findsNothing);
    expect(find.text('必填'), findsOneWidget);
    expect(formKey.currentState!.validate(), isFalse);
    await tester.pump();
    expect(find.text('Required'), findsNothing);
    expect(find.text('必填'), findsNothing);
    expect(find.text('請選擇模型'), findsOneWidget);
    expect(find.textContaining('Required'), findsNothing);
  });
}
