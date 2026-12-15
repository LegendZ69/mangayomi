import 'dart:async';
import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/more/download_queue/download_queue_screen.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/download_manager/download_queue_order.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// More › Download queue: a dropped row stays where it was dropped.
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400; step out of it for the
    // one download Isar needs.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('download_queue');
    isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        CategorySchema,
        CustomButtonSchema,
        UpdateSchema,
        HistorySchema,
        DownloadSchema,
        SourceSchema,
        SettingsSchema,
        TrackPreferenceSchema,
        TrackSchema,
        SourcePreferenceSchema,
        SourcePreferenceStringValueSchema,
      ],
      directory: directory.path,
      name: 'download_queue_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() {
      isar.settings.putSync(Settings());
      final manga = Manga(
        source: 'src',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: '',
        lang: 'en',
        link: '/series',
        name: 'Series',
        status: Status.unknown,
        description: '',
        sourceId: 1,
      );
      isar.mangas.putSync(manga);
      for (var i = 1; i <= 3; i++) {
        final chapter = Chapter(
          id: i,
          mangaId: manga.id,
          name: 'Chapter $i',
          url: '/c$i',
        )..manga.value = manga;
        isar.chapters.putSync(chapter);
        chapter.manga.saveSync();
        final download = Download(
          id: i,
          succeeded: 0,
          failed: 0,
          total: 10,
          isDownload: false,
          isStartDownload: false,
        )..chapter.value = chapter;
        isar.downloads.putSync(download);
        download.chapter.saveSync();
      }
    });
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  List<String> rows(WidgetTester tester) => [
    for (final text in tester.widgetList<Text>(find.textContaining('Chapter ')))
      text.data!,
  ];

  /// Lets Isar's watcher answer: it does on the real clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  testWidgets('a dropped row stays put while the order is being saved', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.light,
            colors: FlexColor.schemesList[2].light,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const DownloadQueueScreen(),
        ),
      ),
    );
    await settle(tester);
    expect(rows(tester), ['Chapter 1', 'Chapter 2', 'Chapter 3']);

    // A progress write holds the queue, as while downloads run.
    final progressWrite = Completer<void>();
    final held = dbWriteQueue.run(() => progressWrite.future);

    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(2, 0);
    await tester.pump();

    expect(DownloadQueueOrder.order, isEmpty);
    expect(rows(tester), ['Chapter 3', 'Chapter 1', 'Chapter 2']);

    // Saved, it is the saved order that keeps it there.
    progressWrite.complete();
    await held;
    await tester.pump();
    expect(DownloadQueueOrder.order, [3, 1, 2]);
    expect(rows(tester), ['Chapter 3', 'Chapter 1', 'Chapter 2']);
    // The queue's watcher re-reads after each write; let it finish, or
    // closing the database waits on it for good.
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}
