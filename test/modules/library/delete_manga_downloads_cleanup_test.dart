// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/modules/manga/detail/providers/export_metadata.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shiori/shiori.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

void main() {
  late Directory directory;
  late PathProviderPlatform previousPaths;
  late BuildContext hostContext;
  late WidgetRef hostRef;

  setUpAll(() async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
    directory = Directory.systemTemp.createTempSync('delete_manga_cleanup_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    isar = await StorageProvider().initDB(directory.path);
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPaths;
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Widget host() => ProviderScope(
    retry: (_, _) => null,
    child: MaterialApp(
      theme: buildShioriTheme(
        brightness: Brightness.light,
        colors: FlexColor.schemesList[2].light,
        tintSurfaces: false,
        blendLevel: 10,
        density: ShioriDensity.phone,
      ),
      builder: BotToastInit(),
      navigatorObservers: [BotToastNavigatorObserver()],
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Consumer(
        builder: (context, ref, _) {
          hostContext = context;
          hostRef = ref;
          ref.watch(mangasListStateProvider);
          ref.watch(isLongPressedStateProvider);
          return const Scaffold(body: Text('library'));
        },
      ),
    ),
  );

  Future<Manga> putManga({
    required String name,
    String source = 'AsmHentai',
    String lang = 'all',
    bool isLocalArchive = false,
    String? link,
  }) async {
    final manga = Manga(
      source: source,
      author: '',
      artist: '',
      genre: const [],
      imageUrl: '',
      lang: lang,
      link: link ?? '/$name',
      name: name,
      status: Status.completed,
      description: '',
      sourceId: isLocalArchive ? null : 1,
      favorite: true,
      isLocalArchive: isLocalArchive,
    );
    isar.writeTxnSync(() => isar.mangas.putSync(manga));
    return manga;
  }

  Future<Chapter> putChapter(
    Manga manga, {
    required String name,
    bool downloaded = false,
    String? archivePath,
  }) async {
    final chapter = Chapter(
      mangaId: manga.id,
      name: name,
      url: '/$name',
      archivePath: archivePath,
    )..manga.value = manga;
    isar.writeTxnSync(() {
      isar.chapters.putSync(chapter);
      chapter.manga.saveSync();
      if (downloaded) {
        final download = Download(
          id: chapter.id,
          succeeded: 1,
          failed: 0,
          total: 1,
          isDownload: true,
          isStartDownload: false,
        )..chapter.value = chapter;
        isar.downloads.putSync(download);
        download.chapter.saveSync();
      }
    });
    return chapter;
  }

  // Single widget test covering all dialog removal cases because dbWriteQueue
  // is shared across tests in this isolate under FakeAsync.
  testWidgets(
    'showDeleteMangaDialog cleans leftover download folders and local archives',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      Future<void> settleDialogClosed() async {
        for (var i = 0; i < 200; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.text('From library').evaluate().isEmpty) break;
        }
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(host());

      // 1. Regular manga with downloaded chapter + cover.jpg + metadata.json
      //    + .cover-from-page removed from library AND downloads.
      final downloaded = await putManga(name: 'One Shot');
      await putChapter(downloaded, name: 'Chapter', downloaded: true);
      final downloadedDir = (await StorageProvider()
          .getMangaMainDirectoryForManga(downloaded))!;
      File(p.join(downloadedDir.path, 'Chapter', '001.jpg'))
        ..createSync(recursive: true)
        ..writeAsStringSync('page');
      File(p.join(downloadedDir.path, 'cover.jpg')).writeAsBytesSync([1]);
      File(p.join(downloadedDir.path, 'metadata.json')).writeAsStringSync('{}');
      File(p.join(downloadedDir.path, pageCoverMarker)).writeAsStringSync('');

      // 2. Regular manga whose chapter was already deleted earlier (no Download
      //    record in Isar), leaving behind only cover.jpg and metadata.json.
      final stale = await putManga(name: 'Already Deleted Chapter');
      await putChapter(stale, name: 'Chapter', downloaded: false);
      final staleDir = (await StorageProvider().getMangaMainDirectoryForManga(
        stale,
      ))!;
      staleDir.createSync(recursive: true);
      File(p.join(staleDir.path, 'cover.jpg')).writeAsBytesSync([1]);
      File(p.join(staleDir.path, 'metadata.json')).writeAsStringSync('{}');

      // 3. Local archive removed from library AND downloads simultaneously
      //    must delete physical files and empty folder before wiping chapters.
      final localSeriesDir = Directory(
        p.join(directory.path, 'Mangayomi', 'local', 'Local One Shot'),
      )..createSync(recursive: true);
      final localCbz = File(p.join(localSeriesDir.path, 'Chapter 1.cbz'))
        ..writeAsBytesSync([1, 2, 3]);
      File(p.join(localSeriesDir.path, '.DS_Store')).writeAsBytesSync([0]);
      final localManga = await putManga(
        name: 'Local One Shot',
        source: 'local',
        lang: '',
        isLocalArchive: true,
        link: 'local/Local One Shot',
      );
      await putChapter(
        localManga,
        name: 'Chapter 1',
        archivePath: 'local/Local One Shot/Chapter 1.cbz',
      );

      // Select all three and toggle BOTH "From library" and "Downloaded chapters".
      hostRef.read(mangasListStateProvider.notifier)
        ..update(downloaded)
        ..update(stale)
        ..update(localManga);
      hostRef.read(isLongPressedStateProvider.notifier).update(true);
      showDeleteMangaDialog(
        context: hostContext,
        ref: hostRef,
        itemType: ItemType.manga,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('From library'));
      await tester.tap(find.text('Downloaded chapters'));
      await tester.pump();
      await tester.tap(find.widgetWithText(ShioriButton, 'Remove'));
      await settleDialogClosed();

      expect(tester.takeException(), isNull);
      expect(downloadedDir.existsSync(), isFalse);
      expect(staleDir.existsSync(), isFalse);
      // Both series under AsmHentai (ALL) are gone, so the empty source dir goes too.
      expect(downloadedDir.parent.existsSync(), isFalse);
      expect(isar.mangas.getSync(downloaded.id!)!.favorite, isFalse);
      expect(isar.mangas.getSync(stale.id!)!.favorite, isFalse);
      expect(localCbz.existsSync(), isFalse);
      expect(localSeriesDir.existsSync(), isFalse);
      expect(isar.mangas.getSync(localManga.id!), isNull);

      // 4. "From library" ONLY keeps real downloaded chapters on disk, while
      //    cleaning up an orphaned metadata/cover-only folder.
      final keptDownloads = await putManga(
        name: 'Keep My Downloads',
        source: 'OtherSource',
        lang: 'en',
      );
      await putChapter(keptDownloads, name: 'Chapter 1', downloaded: true);
      final keptDir = (await StorageProvider().getMangaMainDirectoryForManga(
        keptDownloads,
      ))!;
      File(p.join(keptDir.path, 'Chapter 1', '001.jpg'))
        ..createSync(recursive: true)
        ..writeAsStringSync('page');
      File(p.join(keptDir.path, 'cover.jpg')).writeAsBytesSync([1]);
      File(p.join(keptDir.path, 'metadata.json')).writeAsStringSync('{}');

      final orphanOnly = await putManga(
        name: 'Orphan Metadata Only',
        source: 'OtherSource',
        lang: 'en',
      );
      final orphanDir = (await StorageProvider().getMangaMainDirectoryForManga(
        orphanOnly,
      ))!;
      orphanDir.createSync(recursive: true);
      File(p.join(orphanDir.path, 'cover.jpg')).writeAsBytesSync([1]);
      File(p.join(orphanDir.path, 'metadata.json')).writeAsStringSync('{}');

      hostRef.read(mangasListStateProvider.notifier)
        ..update(keptDownloads)
        ..update(orphanOnly);
      hostRef.read(isLongPressedStateProvider.notifier).update(true);
      showDeleteMangaDialog(
        context: hostContext,
        ref: hostRef,
        itemType: ItemType.manga,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('From library'));
      await tester.pump();
      await tester.tap(find.widgetWithText(ShioriButton, 'Remove'));
      await settleDialogClosed();

      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (orphanDir.existsSync() && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });

      expect(tester.takeException(), isNull);
      expect(keptDir.existsSync(), isTrue);
      expect(
        File(p.join(keptDir.path, 'Chapter 1', '001.jpg')).existsSync(),
        isTrue,
      );
      expect(orphanDir.existsSync(), isFalse);
    },
  );
}
