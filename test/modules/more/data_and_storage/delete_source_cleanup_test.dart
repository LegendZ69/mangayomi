// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/delete_source.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

void main() {
  late Directory directory;
  late PathProviderPlatform previousPaths;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
    directory = Directory.systemTemp.createTempSync('delete_source_cleanup_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    isar = await StorageProvider().initDB(directory.path);
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPaths;
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test(
    'deleteSourceLibrary removes leftover metadata-only folders and empty '
    'source directory',
    () async {
      final mangaA = Manga(
        source: 'CleanupSource',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: '',
        lang: 'en',
        link: '/a',
        name: 'With Download',
        status: Status.completed,
        description: '',
        sourceId: 1,
        favorite: true,
      );
      final mangaB = Manga(
        source: 'CleanupSource',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: '',
        lang: 'en',
        link: '/b',
        name: 'Leftover Only',
        status: Status.completed,
        description: '',
        sourceId: 1,
        favorite: true,
      );
      isar.writeTxnSync(() {
        isar.mangas.putAllSync([mangaA, mangaB]);
        final chapter = Chapter(mangaId: mangaA.id, name: 'Ch 1', url: '/ch1')
          ..manga.value = mangaA;
        isar.chapters.putSync(chapter);
        chapter.manga.saveSync();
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
      });

      final dirA = (await StorageProvider().getMangaMainDirectoryForManga(
        mangaA,
      ))!;
      File(p.join(dirA.path, 'Ch 1.cbz'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
      File(p.join(dirA.path, 'cover.jpg')).writeAsBytesSync([1]);
      File(p.join(dirA.path, 'metadata.json')).writeAsStringSync('{}');

      final dirB = (await StorageProvider().getMangaMainDirectoryForManga(
        mangaB,
      ))!;
      dirB.createSync(recursive: true);
      File(p.join(dirB.path, 'cover.webp')).writeAsBytesSync([1]);
      File(p.join(dirB.path, 'metadata.json')).writeAsStringSync('{}');

      await deleteSourceLibrary(
        [mangaA, mangaB],
        LibrarySourceGroup(
          sourceId: 1,
          sourceName: 'CleanupSource',
          lang: 'en',
          itemType: ItemType.manga,
          mangaCount: 2,
        ),
      );
      await dbWriteQueue.run(() {});

      expect(dirA.existsSync(), isFalse);
      expect(dirB.existsSync(), isFalse);
      expect(dirA.parent.existsSync(), isFalse);
      expect(dirA.parent.parent.existsSync(), isTrue);
    },
  );
}
