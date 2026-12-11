import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/app.dart';
import 'package:pirc_app/src/format.dart';
import 'package:pirc_app/src/preferences.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'support/harness.dart';

FakeGateway _gateway() {
  final g = FakeGateway();
  g.json['GET /api/sessions'] = (_) => {'sessions': <Object?>[]};
  g.json['GET /api/activity'] = (_) => {'activity': <Object?>[]};
  g.json['GET /api/pots'] = (_) => {'pots': <Object?>[]};
  return g;
}

/// A locale from a BCP 47 tag: `zh`, `zh-CN`, `zh-Hans`, `zh-Hans-CN`.
Locale _tag(String tag) {
  final parts = tag.split('-');
  return switch (parts.length) {
    1 => Locale(parts[0]),
    2 when parts[1].length == 4 => Locale.fromSubtags(
      languageCode: parts[0],
      scriptCode: parts[1],
    ),
    2 => Locale(parts[0], parts[1]),
    _ => Locale.fromSubtags(
      languageCode: parts[0],
      scriptCode: parts[1],
      countryCode: parts[2],
    ),
  };
}

void _systemLocale(WidgetTester tester, String tag) {
  tester.platformDispatcher.localesTestValue = [_tag(tag)];
  tester.platformDispatcher.localeTestValue = _tag(tag);
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);
}

void main() {
  group('resolveLocale', () {
    for (final tag in [
      'zh',
      'zh-CN',
      'zh-Hans',
      'zh-Hans-CN',
      'zh-SG',
      'zh-Hant',
      'zh-HK',
      'zh-Hant-HK',
      'zh-MO',
      'zh-TW',
      'zh-Hant-TW',
    ]) {
      test('$tag is Traditional Chinese (Taiwan)', () {
        expect(
          resolveLocale([_tag(tag)], supportedLocales),
          const Locale('zh', 'TW'),
        );
      });
    }

    test('the first language the app has decides', () {
      expect(
        resolveLocale([
          _tag('fr-FR'),
          _tag('zh-CN'),
          _tag('en-US'),
        ], supportedLocales),
        const Locale('zh', 'TW'),
      );
      expect(
        resolveLocale([_tag('en-GB'), _tag('zh-CN')], supportedLocales),
        const Locale('en'),
      );
    });

    test('other languages and an empty list fall back to English', () {
      expect(
        resolveLocale([_tag('fr-FR')], supportedLocales),
        const Locale('en'),
      );
      expect(resolveLocale(null, supportedLocales), const Locale('en'));
      expect(resolveLocale(const [], supportedLocales), const Locale('en'));
    });
  });

  // What Flutter's own widgets and `intl` show for each system locale, through
  // the whole app. Plain `zh` says 确定 and 搜索 (Simplified); zh_TW says 確定
  // and 搜尋.
  for (final tag in [
    'zh-CN',
    'zh-Hans-CN',
    'zh',
    'zh-SG',
    'zh-TW',
    'zh-HK',
    'en-US',
  ]) {
    final chinese = tag.startsWith('zh');
    testWidgets(
      'system locale $tag shows ${chinese ? 'Traditional Chinese' : 'English'}',
      (tester) async {
        _systemLocale(tester, tag);
        final container = await pumpApp(tester, gateway: _gateway());
        BuildContext context() => tester.element(find.byType(AdaptiveScaffold));
        final material = MaterialLocalizations.of(context());
        final cupertino = CupertinoLocalizations.of(context());
        final app = AppLocalizations.of(context());
        final fixed = DateTime(2026, 12, 7);

        if (chinese) {
          expect(Localizations.localeOf(context()), const Locale('zh', 'TW'));
          expect(material.okButtonLabel, '確定');
          expect(material.cancelButtonLabel, '取消');
          expect(material.searchFieldLabel, '搜尋');
          expect(material.backButtonTooltip, '返回');
          expect(cupertino.alertDialogLabel, '警告');
          // The app's own strings are the zh catalog.
          expect(app.localeName, 'zh');
          expect(app.yesterday, '昨天');
          expect(RenderL10n.language, 'zh-TW');
          // `intl` uses the Taiwan data: 週一, not Simplified 周一.
          expect(
            listTime(
              context(),
              fixed.millisecondsSinceEpoch,
              now: DateTime(2026, 12, 11),
            ),
            '週一',
          );
          expect(
            DateFormat.E(
              Localizations.localeOf(context()).toLanguageTag(),
            ).format(fixed),
            '週一',
          );
        } else {
          expect(Localizations.localeOf(context()), const Locale('en'));
          expect(material.okButtonLabel, 'OK');
          expect(app.localeName, 'en');
          expect(app.yesterday, 'Yesterday');
          expect(RenderL10n.language, 'en');
        }
        // The language setting is still on "system".
        expect(container.read(languageProvider), isNull);
      },
    );
  }

  testWidgets('the language setting works on a Simplified system locale', (
    tester,
  ) async {
    _systemLocale(tester, 'zh-Hans-CN');
    final container = await pumpApp(tester, gateway: _gateway());
    BuildContext context() => tester.element(find.byType(AdaptiveScaffold));

    container.read(languageProvider.notifier).select('en');
    await tester.pumpAndSettle();
    expect(Localizations.localeOf(context()), const Locale('en'));
    expect(MaterialLocalizations.of(context()).okButtonLabel, 'OK');

    container.read(languageProvider.notifier).select('zh-TW');
    await tester.pumpAndSettle();
    expect(Localizations.localeOf(context()), const Locale('zh', 'TW'));
    expect(MaterialLocalizations.of(context()).okButtonLabel, '確定');
    expect(AppLocalizations.of(context()).yesterday, '昨天');

    // Back to the system's: still Traditional.
    container.read(languageProvider.notifier).select(null);
    await tester.pumpAndSettle();
    expect(Localizations.localeOf(context()), const Locale('zh', 'TW'));
    expect(MaterialLocalizations.of(context()).searchFieldLabel, '搜尋');
  });
}
