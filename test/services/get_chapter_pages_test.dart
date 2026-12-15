// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/chapter_cache.dart';
import 'package:mangayomi/services/get_chapter_pages.dart';
import 'package:mangayomi/services/source_not_installed.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FixturePaths extends PathProviderPlatform {
  _FixturePaths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

void main() {
  late Directory directory;
  late Isar db;
  late PathProviderPlatform previousPaths;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = previous;
    }
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('chapter-pages-');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FixturePaths(directory.path);
    ChapterCache().customCacheDir = Directory(p.join(directory.path, 'cache'));
    db = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        SettingsSchema,
        SourceSchema,
        DownloadSchema,
      ],
      directory: directory.path,
      name: 'chapter_pages',
    );
    app.isar = db;
    db.writeTxnSync(() {
      db.settings.putSync(Settings());
      final manga = Manga(
        id: 1,
        name: 'Fixture',
        sourceId: 1,
        source: 'Fixture',
        lang: 'en',
        link: '/work',
        author: '',
        artist: '',
        genre: [],
        imageUrl: '',
        status: Status.ongoing,
        description: '',
      );
      db.mangas.putSync(manga);
      final chapter = Chapter(
        id: 10,
        mangaId: 1,
        name: 'Chapter 1',
        url: '/chapter/1',
      )..manga.value = manga;
      db.chapters.putSync(chapter);
      chapter.manga.saveSync();
    });
  });

  tearDown(() async {
    await dbWriteQueue.run(() {});
    await db.close(deleteFromDisk: true);
    await directory.delete(recursive: true);
    ChapterCache().customCacheDir = null;
    PathProviderPlatform.instance = previousPaths;
  });

  test('a chapter whose extension is not installed says so', () async {
    final container = ProviderContainer(retry: (_, _) => null);
    addTearDown(container.dispose);
    final chapter = db.chapters.getSync(10)!..manga.loadSync();
    final provider = getChapterPagesProvider(chapter: chapter);

    await expectLater(
      container.read(provider.future),
      throwsA(
        isA<SourceNotInstalledException>().having(
          (e) => e.sourceName,
          'sourceName',
          'Fixture',
        ),
      ),
    );
  });
}
