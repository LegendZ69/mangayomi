import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mangayomi/providers/date_format_state_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';

/// DateFormat construction parses the pattern each time; cache instances so
/// hot paths (grouped history/updates lists) don't rebuild them per call.
final _dateFormatCache = <String, DateFormat>{};

DateFormat _cachedFormatter(String pattern, String localeTag) =>
    _dateFormatCache.putIfAbsent(
      '$pattern|$localeTag',
      () => DateFormat(pattern, localeTag),
    );

// Chapter dates are whatever string an extension returned ("NaN", a
// formatted date, an out of range number), so they are parsed, not assumed.
DateTime? _fromEpoch(String? timestamp) {
  final ms = int.tryParse(timestamp ?? '');
  if (ms == null || ms.abs() > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(ms);
}

String dateFormat(
  String? timestamp, {
  required WidgetRef ref,
  required BuildContext context,
  String? stringDate,
  bool forHistoryValue = false,
  bool useRelativeTimesTamps = true,
  String dateFormat = "",
  bool showHOURorMINUTE = false,
  bool showInDaysFuture = false,
  // The moment relative labels count from; tests pin it.
  DateTime? now,
}) {
  final dateTime = stringDate != null
      ? DateTime.tryParse(stringDate)
      : _fromEpoch(timestamp);
  if (dateTime == null) return '';
  final l10n = l10nLocalizations(context)!;
  final locale = currentLocale(context);
  final relativeTimestamps = ref.read(relativeTimesTampsStateProvider);
  final dateFrmt = ref.read(dateFormatStateProvider);
  stringDate = null;
  final date = DateTime(dateTime.year, dateTime.month, dateTime.day);
  if (stringDate == null) {
    now ??= DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);

    if (date == today && useRelativeTimesTamps && relativeTimestamps != 0) {
      if (showHOURorMINUTE) {
        final difference = now.difference(dateTime);
        if (difference.inMinutes < 60) {
          return switch (difference.inMinutes) {
            0 => l10n.now,
            1 => l10n.n_minute_ago(difference.inMinutes),
            _ => l10n.n_minutes_ago(difference.inMinutes),
          };
        } else if (difference.inHours < 24) {
          return switch (difference.inHours) {
            1 => l10n.n_hour_ago(difference.inHours),
            _ => l10n.n_hours_ago(difference.inHours),
          };
        }
      }

      return l10n.today;
    } else if (date == yesterday &&
        useRelativeTimesTamps &&
        relativeTimestamps != 0) {
      return l10n.yesterday;
    } else if (useRelativeTimesTamps && relativeTimestamps == 2) {
      // Signed calendar days, counted on UTC dates: local midnights are 71
      // hours apart across a DST change, which inDays truncates to 2. A future
      // date is only "in N days" where the caller asked for that, never
      // "N days ago".
      final days = DateTime.utc(
        now.year,
        now.month,
        now.day,
      ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
      if (days >= 2 && days <= 7) {
        return days == 7 ? l10n.a_week_ago : l10n.n_days_ago(days);
      }
      // Unbounded, as before: the calendar says "in 30 days", not a date.
      if (showInDaysFuture && days < 0) {
        return switch (-days) {
          1 => l10n.in_n_day(1),
          7 => l10n.next_week,
          final n => l10n.in_n_days(n),
        };
      }
    }
    return forHistoryValue
        ? DateTime(dateTime.year, dateTime.month, dateTime.day).toString()
        : _cachedFormatter(
            dateFormat.isEmpty ? dateFrmt : dateFormat,
            locale.toLanguageTag(),
          ).format(date);
  }
  return date.toString();
}

String dateFormatHour(String timestamp, BuildContext context) {
  final dateTime = _fromEpoch(timestamp);
  if (dateTime == null) return '';
  final locale = currentLocale(context);
  final localeTag = locale.toLanguageTag();

  return _dateFormatCache
      .putIfAbsent('Hm|$localeTag', () => DateFormat.Hm(localeTag))
      .format(dateTime);
}

List<String> dateFormatsList = [
  "M/d/y",
  "MM/dd/yy",
  "dd/MM/yy",
  "yyyy-MM-dd",
  "dd MMM yyyy",
  "MMM dd, yyyy",
];

List<String> relativeTimestampsList(BuildContext context) {
  final l10n = l10nLocalizations(context)!;
  return [
    l10n.off,
    l10n.relative_timestamp_short,
    l10n.relative_timestamp_long,
  ];
}
