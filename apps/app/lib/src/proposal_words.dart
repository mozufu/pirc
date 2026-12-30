/// The card of an agent's proposal (memory, calendar, schedule) in the app's
/// words, from the values the Gateway sends beside its English sentences.
///
/// The user approves what the card says, so it says everything the sentences
/// say: a code or a value this app does not know leaves the English as sent.
library;

import 'dart:convert';

import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';

/// The card's text for [proposal] (`{code, values}`), or null when this app
/// cannot say all of it. Dates are written as [locale] does.
String? proposalMessage(
  AppLocalizations l10n,
  String locale,
  Map<String, Object?>? proposal,
) {
  final values = proposal?['values'];
  if (values is! Map) return null;
  try {
    return switch (proposal!['code']) {
      'memory_change' => _memory(l10n, _Values(values)),
      'calendar_change' => _calendar(l10n, locale, _Values(values)),
      'schedule_change' => _schedule(l10n, locale, _Values(values)),
      _ => null,
    };
  } on _Unknown {
    return null;
  }
}

/// A value that is missing, of another kind, or one this app does not know.
class _Unknown implements Exception {}

Never _unknown() => throw _Unknown();

/// A JSON object of which every key must be read.
class _Values {
  _Values(Map<Object?, Object?> map) : _rest = {...map};

  final Map<Object?, Object?> _rest;

  T? maybe<T>(String key) {
    final value = _rest.remove(key);
    if (value == null) return null;
    return value is T ? value as T : _unknown();
  }

  T get<T>(String key) => maybe<T>(key) ?? _unknown();

  _Values? object(String key) {
    final map = maybe<Map<Object?, Object?>>(key);
    return map == null ? null : _Values(map);
  }

  /// Fails when a key was not read: the card would leave it out.
  void done() {
    if (_rest.isNotEmpty) _unknown();
  }
}

String _memory(AppLocalizations l10n, _Values values) {
  // The title names the action.
  values.get<String>('action');
  final parts = <String>[];
  if (values.object('current') case final current?) {
    final content = current.maybe<String>('content');
    parts.add(
      '${l10n.cardMemoryCurrent(current.get<String>('id'))}\n'
      '${content ?? l10n.cardMemoryForgotten}',
    );
    current.done();
  }
  if (values.maybe<String>('proposed') case final proposed?) {
    parts.add('${l10n.cardMemoryProposed}\n$proposed');
  }
  parts.add('${l10n.cardMemoryQuote}\n“${values.get<String>('quote')}”');
  parts.add(l10n.cardMemoryNote);
  values.done();
  return parts.join('\n\n');
}

/// A time on the clock of the proposal's own zone, as the language writes it.
/// Nothing converts it: it is read and written as UTC.
String _clock(String locale, String wall) {
  final dateOnly = wall.length == 10;
  final time = DateTime.tryParse(
    dateOnly ? '${wall}T00:00Z' : '${wall.replaceFirst(' ', 'T')}Z',
  );
  if (time == null) return wall;
  final format = DateFormat.yMMMEd(locale);
  return (dateOnly ? format : format.add_Hm()).format(time);
}

String _calendar(AppLocalizations l10n, String locale, _Values values) {
  final operation = values.get<String>('operation');
  if (!const ['create', 'update', 'delete'].contains(operation)) _unknown();
  final lines = [l10n.cardEventProposed(values.get<String>('title'))];
  final event = values.object('event');
  final current = values.object('current');
  final after = values.object('after');
  final scope = values.maybe<String>('scope');
  values.done();
  if (event != null) {
    if (current != null || after != null || scope != null) _unknown();
    lines.add(_event(l10n, locale, event));
  } else {
    if (current == null || scope == null) _unknown();
    lines.addAll(['', l10n.cardEventCurrent, _event(l10n, locale, current)]);
    if (after != null) {
      lines.addAll(['', l10n.cardEventAfter, _event(l10n, locale, after)]);
    }
    final range = switch (scope) {
      'occurrence' => l10n.cardScopeOccurrence,
      'following' => l10n.cardScopeFollowing,
      'series' => l10n.cardScopeSeries,
      _ => _unknown(),
    };
    lines.add(
      '\n${operation == 'delete' ? l10n.cardDeleteScope(range) : l10n.cardEditScope(range)}',
    );
  }
  return lines.join('\n');
}

String _event(AppLocalizations l10n, String locale, _Values event) {
  final start = _clock(locale, event.get<String>('start'));
  final end = _clock(locale, event.get<String>('end'));
  final zone = event.get<String>('timezone');
  final lines = [
    event.get<bool>('allDay')
        ? l10n.cardEventWhenAllDay(start, end, zone)
        : l10n.cardEventWhen(start, end, zone),
  ];
  if (event.maybe<Map<Object?, Object?>>('recurrence') case final rule?) {
    lines.add(l10n.cardEventRepeats(_rule(l10n, locale, rule)));
  }
  if (event.maybe<List<Object?>>('reminderMinutes') case final minutes?) {
    lines.add(l10n.cardEventReminders(minutes.join(l10n.cardListSeparator)));
  }
  if (event.maybe<String>('location') case final location?) {
    lines.add(l10n.cardEventLocation(location));
  }
  if (event.maybe<String>('description') case final description?) {
    lines.add(l10n.cardEventDescription(description));
  }
  event.done();
  return lines.join('\n');
}

/// A repeat rule in words; one this app cannot read whole stays as the data.
String _rule(AppLocalizations l10n, String locale, Map<Object?, Object?> raw) {
  try {
    final rule = _Values(raw);
    final interval = rule.maybe<int>('interval') ?? 1;
    final every = switch (rule.get<String>('frequency')) {
      'daily' =>
        interval == 1 ? l10n.repeatDaily : l10n.cardEveryDays(interval),
      'weekly' =>
        interval == 1 ? l10n.repeatWeekly : l10n.cardEveryWeeks(interval),
      'monthly' =>
        interval == 1 ? l10n.repeatMonthly : l10n.cardEveryMonths(interval),
      'yearly' =>
        interval == 1 ? l10n.repeatYearly : l10n.cardEveryYears(interval),
      _ => _unknown(),
    };
    final parts = [every];
    if (rule.maybe<List<Object?>>('weekdays') case final days?
        when days.isNotEmpty) {
      final format = DateFormat.E(locale);
      parts.add(
        l10n.cardRepeatOn(
          [
            for (final day in days)
              // 2026-01-04 was a Sunday, day 0.
              day is int && day >= 0 && day <= 6
                  ? format.format(DateTime.utc(2026, 1, 4 + day))
                  : _unknown(),
          ].join(l10n.cardListSeparator),
        ),
      );
    }
    if (rule.maybe<String>('until') case final until?) {
      parts.add(l10n.cardRepeatUntil(_clock(locale, until)));
    }
    if (rule.maybe<int>('count') case final count?) {
      parts.add(l10n.cardRepeatCount(count));
    }
    rule.done();
    return parts.join(l10n.cardClauseSeparator);
  } on _Unknown {
    return jsonEncode(raw);
  }
}

String _schedule(AppLocalizations l10n, String locale, _Values values) {
  final operation = values.get<String>('operation');
  if (!const ['create', 'change', 'delete'].contains(operation)) _unknown();
  final title = values.get<String>('title');
  final workspace = values.object('workspace') ?? _unknown();
  final place =
      workspace.maybe<String>('id') ??
      l10n.cardScheduleWorkspace(
        workspace.get<String>('name'),
        workspace.get<String>('host'),
      );
  workspace.done();
  final when = values.object('when') ?? _unknown();
  final zone = when.get<String>('timezone');
  final cron = when.maybe<String>('cron');
  final time = cron == null
      ? l10n.cardScheduleOnce(_clock(locale, when.get<String>('at')), zone)
      : l10n.cardScheduleCron(cron, zone);
  when.done();
  if (operation == 'delete') {
    values.done();
    return [
      title,
      '',
      l10n.cardScheduleWhere(place),
      l10n.cardScheduleWhen(time),
      '',
      l10n.cardScheduleDeletes,
    ].join('\n');
  }
  final next = values.maybe<String>('next');
  final lines = [
    title,
    '',
    l10n.cardScheduleWhereNew(place),
    next == null
        ? l10n.cardScheduleWhen(time)
        : l10n.cardScheduleNext(time, _clock(locale, next), zone),
  ];
  if (values.object('model') case final model?) {
    final name = model.maybe<String>('name') ?? l10n.cardScheduleModelDefault;
    final thinking = model.maybe<String>('thinking');
    model.done();
    lines.add(
      thinking == null
          ? l10n.cardScheduleModel(name)
          : l10n.cardScheduleModelThinking(name, thinking),
    );
  }
  if (values.maybe<String>('notify') case final notify?) {
    lines.add(switch (notify) {
      'none' => l10n.cardScheduleNotifyNone,
      'needs_you' => l10n.cardScheduleNotifyNeedsYou,
      _ => _unknown(),
    });
  }
  lines.addAll(['', values.get<String>('prompt')]);
  values.done();
  return lines.join('\n');
}
