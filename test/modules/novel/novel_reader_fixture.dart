import 'dart:async';
import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/modules/novel/novel_reader_view.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/get_html_content.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

typedef NovelHtml = (String, EpubNovel?);

/// A novel with one chapter in a fresh isar, and the reader opened on it
/// from a page under it.
///
/// The reader writes through the database's write queue, a chain of futures
/// shared by the process, and under a widget test's fake clock a write only
/// gets through when the chain started in that same test. So a test whose
/// reader writes comes first in its file, and ends with [settleWrites]: an
/// asynchronous write left open keeps isar from closing. A reader that got
/// its text is closed by unmounting it, not by a pop of its route, after
/// which its last writes were not seen to get through.
class NovelReaderFixture {
  late Directory _directory;
  late int chapterId;

  static const _wakelock =
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';

  void register() {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await Isar.initializeIsarCore(download: true);
      } finally {
        HttpOverrides.global = overrides;
      }
    });

    setUp(() async {
      _directory = Directory.systemTemp.createTempSync('novel_reader');
      isar = await Isar.open(
        [
          MangaSchema,
          ChapterSchema,
          SettingsSchema,
          SourceSchema,
          HistorySchema,
          // A chapter read to its end goes to the trackers.
          TrackSchema,
          TrackPreferenceSchema,
        ],
        directory: _directory.path,
        name: 'novel_reader_${_directory.path.hashCode}',
      );
      final manga = Manga(
        source: 'test',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: null,
        lang: 'en',
        link: '/novel',
        name: 'Novel',
        status: Status.ongoing,
        description: '',
        sourceId: 1,
        itemType: ItemType.novel,
      );
      final chapter = Chapter(mangaId: null, name: 'Chapter 1', url: '/1');
      isar.writeTxnSync(() {
        isar.settings.putSync(Settings());
        isar.mangas.putSync(manga);
        chapter
          ..mangaId = manga.id
          ..manga.value = manga;
        isar.chapters.putSync(chapter);
        chapter.manga.saveSync();
      });
      chapterId = chapter.id!;

      // Whatever the reader asks of the window and the wakelock.
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (call) async => call.method == 'isFullScreen' ? false : null,
      );
      messenger.setMockMessageHandler(
        _wakelock,
        (message) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      );
    });

    tearDown(() async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        null,
      );
      messenger.setMockMessageHandler(_wakelock, null);
      await isar.close(deleteFromDisk: true);
      if (_directory.existsSync()) _directory.deleteSync(recursive: true);
    });
  }

  Chapter get chapter => isar.chapters.getSync(chapterId)!;

  /// Stores the chapter as [read], last left at [lastPageRead].
  void seed({required bool read, required String lastPageRead}) {
    isar.writeTxnSync(() {
      isar.chapters.putSync(
        chapter
          ..isRead = read
          ..lastPageRead = lastPageRead,
      );
    });
  }

  /// Opens the reader on [id] (the chapter's, by default), [html] answering
  /// for the chapter's text.
  Future<void> open(
    WidgetTester tester,
    FutureOr<NovelHtml> Function() html, {
    int? id,
  }) async {
    final container = ProviderContainer(
      // A failure is the answer here, not something to wait out.
      retry: (retryCount, error) => null,
      overrides: [getHtmlContentProvider.overrideWith((ref, _) => html())],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NovelReaderView(chapterId: id ?? chapterId),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  /// Lets the reader's writes through. Isar answers on the real event loop,
  /// which the fake clock does not turn; and the history entry queues its
  /// second write only once its first is done, hence more than one pass.
  Future<void> settleWrites(WidgetTester tester) async {
    for (var pass = 0; pass < 3; pass++) {
      var done = false;
      unawaited(dbWriteQueue.run(() {}).then((_) => done = true));
      for (var i = 0; i < 100 && !done; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        // Not settled: the reader's page keeps a frame going.
        await tester.pump(const Duration(milliseconds: 20));
      }
    }
  }

  Future<void> goBack(WidgetTester tester) async {
    await tester.tap(find.byType(BackButtonIcon));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }
}
