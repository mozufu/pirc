import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/known_text.dart';

void main() {
  const sent =
      "This pot's daily token limit has 1000 tokens left, too little for the "
      'next request. Messages wait meanwhile: raise the limit, choose another '
      'model, or take them back.';

  test('a limit notice is said in the app\'s language, naming the limit', () {
    final zh = lookupAppLocalizations(const Locale('zh'));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(systemNotice(en, sent), sent.replaceFirst('1000', '1,000'));
    expect(
      systemNotice(zh, sent),
      '${zh.limitPotTokens('1,000')}${zh.limitMessagesWait}',
    );
    expect(
      systemNotice(
        zh,
        "Butler could not answer this message: The account's monthly money "
        'limit has US\$0.12 left, too little for the next request.',
      ),
      'Butler could not answer this message: '
      '${zh.limitAccountMoney('US\$0.12')}',
    );
    expect(systemNotice(zh, 'Anything else'), 'Anything else');
  });
}
