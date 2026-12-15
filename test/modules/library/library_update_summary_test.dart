import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/library/widgets/library_update_runner.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/update_repository.dart';
import 'package:mangayomi/router/router.dart';
import 'package:mangayomi/services/library_updater.dart';
import 'package:mangayomi/services/update_errors_provider.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final l10n = AppLocalizationsEn();

  group('libraryUpdateSummary', () {
    String? summary(
      int chapters,
      int series, {
      bool episodes = false,
      bool quiet = false,
    }) => libraryUpdateSummary(
      l10n,
      LibraryUpdateResult(newChapters: chapters, seriesWithNew: series),
      episodes: episodes,
      quietWhenNothing: quiet,
    );

    test('says nothing arrived', () {
      expect(summary(0, 0), 'No new chapters');
      expect(summary(0, 0, episodes: true), 'No new episodes');
    });

    test('counts one chapter in one series', () {
      expect(summary(1, 1), '1 new chapter in 1 series');
    });

    test('counts many chapters in many series', () {
      expect(summary(5, 3), '5 new chapters in 3 series');
    });

    test('speaks of episodes for anime', () {
      expect(summary(1, 1, episodes: true), '1 new episode in 1 series');
      expect(summary(4, 2, episodes: true), '4 new episodes in 2 series');
    });

    test('stays quiet about nothing when asked to', () {
      expect(summary(0, 0, quiet: true), isNull);
      expect(summary(2, 1, quiet: true), '2 new chapters in 1 series');
    });

    test('never names zero series beside new chapters', () {
      expect(summary(2, 0), '2 new chapters in 1 series');
    });
  });

  test('a result built as before still means what it did', () {
    final failure = UpdateError(mangaId: 1, name: 'A', error: 'offline');
    final result = LibraryUpdateResult(failures: [failure], queued: 2);
    expect(result.failures, [failure]);
    expect(result.queued, 2);
    expect(result.newChapters, 0);
    expect(result.seriesWithNew, 0);
  });

  group('updateRepository.countByMangaId', () {
    late Directory dir;
    late Isar db;

    setUpAll(() async {
      await Isar.initializeIsarCore(download: true);
    });

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('mangayomi-update-count-');
      db = await StorageProvider().initDB(dir.path);
      app.isar = db;
    });

    tearDown(() async {
      await db.close(deleteFromDisk: true);
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('counts only that series\' updates', () async {
      await db.writeTxn(
        () => db.updates.putAll([
          Update(mangaId: 1, chapterName: 'a', date: '0'),
          Update(mangaId: 1, chapterName: 'b', date: '0'),
          Update(mangaId: 2, chapterName: 'c', date: '0'),
        ]),
      );
      expect(updateRepository.countByMangaId(1), 2);
      expect(updateRepository.countByMangaId(2), 1);
      expect(updateRepository.countByMangaId(3), 0);
      expect(updateRepository.countByMangaId(null), 0);
    });
  });

  group('announceLibraryUpdate', () {
    Future<void> pumpApp(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        builder: BotToastInit(),
        navigatorObservers: [BotToastNavigatorObserver()],
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

    testWidgets('says what was found, with the way to Updates', (tester) async {
      await pumpApp(tester);
      announceLibraryUpdate(
        l10n,
        const LibraryUpdateResult(newChapters: 5, seriesWithNew: 3),
        episodes: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('5 new chapters in 3 series'), findsOneWidget);
      expect(find.text('Updates'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    });

    testWidgets('says nothing arrived, with nowhere to go', (tester) async {
      await pumpApp(tester);
      announceLibraryUpdate(l10n, const LibraryUpdateResult(), episodes: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('No new chapters'), findsOneWidget);
      expect(find.text('Updates'), findsNothing);

      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });

    testWidgets('a scheduled run that found nothing stays quiet', (
      tester,
    ) async {
      await pumpApp(tester);
      announceLibraryUpdate(
        l10n,
        const LibraryUpdateResult(),
        episodes: false,
        quietWhenNothing: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('No new chapters'), findsNothing);
    });
  });
}
