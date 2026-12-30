/// Why a Node refused a project's `.pirc/config.json`, in the app's words.
library;

import '../l10n/app_localizations.dart';

/// The words of `problem` (`{code, values}`), or null for one this app cannot
/// read whole: the English sentence is shown then.
String? configProblem(AppLocalizations l10n, Object? problem) {
  if (l10n.localeName == 'en') return null;
  if (problem case {'code': final String code, 'values': final Map values}) {
    switch ((code, values)) {
      case (
        'config_unreadable',
        {'file': String file, 'detail': String detail},
      ):
        return l10n.configUnreadable(file, detail);
      case (
        'config_json',
        {
          'file': String file,
          'line': int line,
          'column': int column,
          'detail': String detail,
        },
      ):
        return l10n.configJson(file, line, column, detail);
      case ('config_invalid', {'issues': final List issues})
          when issues.isNotEmpty:
        final lines = [for (final issue in issues) _issue(l10n, issue)];
        return lines.contains(null) ? null : lines.join('\n');
    }
  }
  return null;
}

String? _issue(AppLocalizations l10n, Object? issue) {
  if (issue is! Map) return null;
  final field = issue['field'];
  if (field is! String) return null;
  final words = switch (issue) {
    {'code': 'required', 'expected': final String expected} =>
      l10n.configRequired(expected),
    {
      'code': 'type',
      'expected': final String expected,
      'received': final String received,
    } =>
      l10n.configType(expected, received),
    {'code': 'integer'} => l10n.configInteger,
    {
      'code': 'option',
      'options': final String options,
      'received': final String received,
    } =>
      l10n.configOption(options, received),
    {
      'code': final String code,
      'bound': final String bound,
      'characters': final bool characters,
    } =>
      switch ((code, characters)) {
        ('atLeast', false) => l10n.agentFieldAtLeast(bound),
        ('moreThan', false) => l10n.agentFieldOver(bound),
        ('atMost', false) => l10n.configAtMost(bound),
        ('lessThan', false) => l10n.configUnder(bound),
        ('atLeast', true) => l10n.configCharactersAtLeast(bound),
        ('moreThan', true) => l10n.configCharactersOver(bound),
        ('atMost', true) => l10n.configCharactersAtMost(bound),
        ('lessThan', true) => l10n.configCharactersUnder(bound),
        _ => null,
      },
    {'code': 'unknownKeys', 'keys': final String keys} =>
      l10n.configUnknownKeys(keys),
    _ => null,
  };
  return words == null ? null : l10n.agentField(field, words);
}
