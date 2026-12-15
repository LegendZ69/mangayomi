import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/calendar/widgets/upcoming_calendar.dart';
import 'package:mangayomi/utils/legacy_material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// The calendar reports the month it pages to, and the screen hands it back
/// as the 1st of that month, as CalendarScreen does.
void main() {
  Future<void> pump(WidgetTester tester, DateTime yearMonth) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var selected = yearMonth;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildShioriTheme(
          brightness: Brightness.dark,
          colors: FlexColor.schemesList[2].dark,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        // table_calendar is built on the old Material library, as in the app.
        builder: (context, child) => LegacyMaterialBridge(child: child!),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => UpcomingCalendar(
              selectedYearMonth: selected,
              events: const {},
              setSelectedYearMonth: (value) => setState(() => selected = value),
              onClickDay: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Month, then two weeks, then week.
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 weeks'));
    await tester.pumpAndSettle();
    expect(find.text('Week'), findsOneWidget);
  }

  /// The seven days of the Monday-to-Sunday week holding [day] are the ones
  /// shown.
  void expectWeekOf(DateTime day) {
    final monday = DateTime(day.year, day.month, day.day - (day.weekday - 1));
    for (var i = 0; i < 7; i++) {
      final shown = DateTime(monday.year, monday.month, monday.day + i);
      expect(find.text('${shown.day}'), findsOneWidget, reason: '$shown');
    }
  }

  testWidgets('the week view opens on this week', (tester) async {
    final now = DateTime.now();
    await pump(tester, DateTime(now.year, now.month));
    expectWeekOf(now);
  });

  testWidgets('the week view pages one week at a time across months', (
    tester,
  ) async {
    final now = DateTime.now();
    // A month that starts on a Monday: paging a week from it lands on a
    // Monday, and the 1st of the next month is in an earlier week unless it
    // is a Monday too.
    var start = DateTime(now.year, now.month + 2);
    while (start.weekday != DateTime.monday) {
      start = DateTime(start.year, start.month + 1);
    }
    await pump(tester, start);
    expectWeekOf(start);

    for (var week = 1; week <= 10; week++) {
      await tester.tap(find.byIcon(Symbols.keyboard_arrow_right_rounded));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expectWeekOf(DateTime(start.year, start.month, start.day + 7 * week));
    }
  });
}
