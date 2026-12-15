import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/fetch_interval.dart';

void main() {
  group('FetchInterval.computeExpectedDate', () {
    final now = DateTime(2026, 1, 10, 15);

    DateTime? expected(DateTime lastUpdate, int interval, {DateTime? at}) =>
        FetchInterval.computeExpectedDate(
          lastChapterDateMs: null,
          lastUpdateMs: lastUpdate.millisecondsSinceEpoch,
          interval: interval,
          now: at ?? now,
        );

    test('steps whole intervals from the last update', () {
      expect(expected(DateTime(2026, 1, 1, 9), 7), DateTime(2026, 1, 15));
    });

    test('is not in the past for a series not refreshed for long', () {
      // More than ten intervals ago: the interval grows, and the date has to
      // be stepped with the grown interval too.
      for (final (daysAgo, interval) in [(77, 7), (11, 1), (200, 3)]) {
        final date = expected(now.subtract(Duration(days: daysAgo)), interval);
        expect(
          date!.isAfter(now),
          isTrue,
          reason: '$daysAgo days ago, interval $interval: $date',
        );
      }
    });

    test('lands on midnight of the right day across a clock change', () {
      // Spans the end and the start of daylight saving time where the local
      // zone has one (October/November and March in Europe and the US).
      expect(
        expected(DateTime(2026, 10, 20), 14, at: DateTime(2026, 11, 1)),
        DateTime(2026, 11, 3),
      );
      expect(
        expected(DateTime(2026, 3, 1), 14, at: DateTime(2026, 4, 1)),
        DateTime(2026, 4, 12),
      );
    });
  });
}
