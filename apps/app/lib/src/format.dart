import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';

/// The current time; tests fix it.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Calendar days from [from] to [to]. A day that a clock change makes 23 or
/// 25 hours long counts as one day.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// The start of the day [days] calendar days after [day].
DateTime addDays(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);

/// List time, for something that has happened: the time today, "Yesterday",
/// the weekday within a week, else the date. A time that lies ahead would
/// show as a clock time alone: use [clockTime] for those.
String listTime(BuildContext context, int millis, {DateTime? now}) {
  if (millis <= 0) return '';
  final locale = Localizations.localeOf(context).toLanguageTag();
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  final days = daysBetween(time, now ?? DateTime.now());
  if (days <= 0) return DateFormat.Hm(locale).format(time);
  if (days == 1) return AppLocalizations.of(context).yesterday;
  if (days < 7) return DateFormat.E(locale).format(time);
  return DateFormat.Md(locale).format(time);
}

/// Micro-dollars as US dollars with cents: `$0.80`.
String usd(int micros) {
  final cents = (micros / 10000).round();
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  return '$sign\$${abs ~/ 100}.${(abs % 100).toString().padLeft(2, '0')}';
}

/// A file size: `512 B`, `1.5 KB`, `11.0 MB`.
String formatBytes(num size) => size < 1024
    ? '$size B'
    : size < 1024 * 1024
    ? '${(size / 1024).toStringAsFixed(1)} KB'
    : size < 1024 * 1024 * 1024
    ? '${(size / 1024 / 1024).toStringAsFixed(1)} MB'
    : '${(size / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';

/// A whole number with the locale's grouping: `2,000,000`.
String grouped(BuildContext context, int value) => NumberFormat.decimalPattern(
  Localizations.localeOf(context).toLanguageTag(),
).format(value);

/// A clock time with the date when it is not today, and the year when it is
/// in another year.
String clockTime(BuildContext context, int millis, {DateTime? now}) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  if (DateUtils.isSameDay(time, today)) {
    return DateFormat.Hm(locale).format(time);
  }
  final date = time.year == today.year
      ? DateFormat.MMMd(locale)
      : DateFormat.yMMMd(locale);
  return date.add_Hm().format(time);
}
