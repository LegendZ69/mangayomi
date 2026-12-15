import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/providers/date_format_state_provider.dart';
import 'package:mangayomi/utils/date.dart';
import 'package:material_ui/material_ui.dart';

class _Long extends RelativeTimesTampsState {
  @override
  int build() => 2;
}

class _Format extends DateFormatState {
  @override
  String build() => 'yyyy-MM-dd';
}

/// Renders [format] under the app's strings, with long relative timestamps.
Future<String> _render(
  WidgetTester tester,
  String Function(BuildContext context, WidgetRef ref) format,
) async {
  late String label;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        relativeTimesTampsStateProvider.overrideWith(_Long.new),
        dateFormatStateProvider.overrideWith(_Format.new),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: const [Locale('en')],
        home: Consumer(
          builder: (context, ref, _) {
            label = format(context, ref);
            return const SizedBox();
          },
        ),
      ),
    ),
  );
  expect(tester.takeException(), isNull);
  return label;
}

void main() {
  group('a chapter date an extension got wrong', () {
    // Dart and JS extensions hand back any string. One that did not parse
    // threw in every chapter row of the series.
    for (final value in ['NaN', '2026-11-18', '99999999999999999']) {
      testWidgets('"$value" renders as no date', (tester) async {
        expect(
          await _render(
            tester,
            (context, ref) => dateFormat(value, ref: ref, context: context),
          ),
          '',
        );
        expect(
          await _render(tester, (context, _) => dateFormatHour(value, context)),
          '',
        );
      });
    }
  });

  group('long relative dates', () {
    final now = DateTime(2026, 3, 10, 12);
    Future<String> label(
      WidgetTester tester,
      DateTime date, {
      bool future = false,
    }) => _render(
      tester,
      (context, ref) => dateFormat(
        date.millisecondsSinceEpoch.toString(),
        ref: ref,
        context: context,
        showInDaysFuture: future,
        now: now,
      ),
    );

    testWidgets('a future date is never "days ago"', (tester) async {
      expect(await label(tester, DateTime(2026, 3, 11)), '2026-03-11');
      expect(await label(tester, DateTime(2026, 4, 9)), '2026-04-09');
      expect(
        await label(tester, DateTime(2026, 3, 11), future: true),
        'in 1 day',
      );
      expect(
        await label(tester, DateTime(2026, 3, 13), future: true),
        'in 3 days',
      );
      // The calendar counts further ahead than a week too.
      expect(
        await label(tester, DateTime(2026, 4, 9), future: true),
        'in 30 days',
      );
    });

    testWidgets('a past date is never "in N days"', (tester) async {
      expect(
        await label(tester, DateTime(2026, 3, 7), future: true),
        '3 days ago',
      );
    });

    testWidgets('exactly a week ago says so', (tester) async {
      expect(await label(tester, DateTime(2026, 3, 3)), 'A week ago');
      expect(await label(tester, DateTime(2026, 3, 2)), '2026-03-02');
    });

    testWidgets('a DST change between does not lose a day', (tester) async {
      // US clocks went forward on 2026-03-08: the 7th to the 10th is 71 hours
      // in those zones, and inDays made it 2 days.
      expect(await label(tester, DateTime(2026, 3, 7)), '3 days ago');
      expect(await label(tester, DateTime(2026, 3, 8)), '2 days ago');
    });
  });
}
