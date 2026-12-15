import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/calendar/calendar_screen.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/utils/legacy_material.dart';
import 'package:shiori/shiori.dart';

/// Sixty series, one due each of the next sixty days: a list several
/// screens long under the calendar.
void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-calendar-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.writeTxn(() async {
      for (var days = 1; days <= 60; days++) {
        await db.mangas.put(
          Manga(
            source: 'Demo',
            author: '',
            artist: '',
            genre: const [],
            imageUrl: null,
            lang: 'en',
            link: '/series/$days',
            name: 'Series $days',
            status: Status.ongoing,
            description: '',
            sourceId: null,
            favorite: true,
            lastUpdate: now,
            smartUpdateDays: days,
          ),
        );
      }
    });
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> pumpCalendar(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => const CalendarScreen()),
            ],
          ),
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
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('Series 1'), findsOneWidget);
  }

  testWidgets('paging the month keeps the list as it is', (tester) async {
    await pumpCalendar(tester);
    final header = tester.element(find.byType(ShioriSectionHeader).first);

    await tester.tap(find.byIcon(Symbols.keyboard_arrow_right_rounded));
    await tester.pumpAndSettle();

    // Computed once per list from the database: each build made new keys,
    // so every header was mounted again (and every series read again).
    expect(tester.takeException(), isNull);
    expect(
      tester.element(find.byType(ShioriSectionHeader).first),
      same(header),
    );
  });

  testWidgets('tapping a day far down the list scrolls to it', (tester) async {
    await pumpCalendar(tester);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(now.year, now.month + 1, 15);
    final days = DateTime.utc(
      target.year,
      target.month,
      target.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    // Its header is screens below, never built until the list gets there.
    expect(find.text('Series $days'), findsNothing);

    await tester.tap(find.byIcon(Symbols.keyboard_arrow_right_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final series = find.text('Series $days');
    expect(series, findsOneWidget);
    final top = tester.getRect(series).top;
    expect(top, inInclusiveRange(0, 860));
  });
}
