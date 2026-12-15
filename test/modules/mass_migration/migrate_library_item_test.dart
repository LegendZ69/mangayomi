import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/mass_migration/services/mass_migration_service.dart';
import 'package:material_ui/material_ui.dart';

/// A local series moved to an online source becomes an online series: still
/// flagged as local, its pages were never asked of the source, it was never
/// refreshed and it offered no downloads.
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400: step out of it for the
    // one download of the Isar core.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('migrate_library_item');
    isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        HistorySchema,
        UpdateSchema,
        SyncPreferenceSchema,
      ],
      directory: directory.path,
      name: 'migrate_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('a local series migrated to a source is no longer local', (
    tester,
  ) async {
    late WidgetRef hostRef;
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, ref, _) {
            hostRef = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final local = Manga(
      source: 'local',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: '',
      lang: '',
      link: 'Local/Berserk',
      name: 'Berserk',
      status: Status.unknown,
      description: '',
      sourceId: null,
      favorite: true,
      isLocalArchive: true,
    );
    final chapter = Chapter(
      mangaId: null,
      name: 'Chapter 1',
      archivePath: 'Local/Berserk/Chapter 1.cbz',
      isRead: true,
    );
    isar.writeTxnSync(() {
      isar.mangas.putSync(local);
      chapter
        ..mangaId = local.id
        ..manga.value = local;
      isar.chapters.putSync(chapter);
      chapter.manga.saveSync();
    });
    local.chapters.loadSync();

    final destination = Source(name: 'Online', lang: 'en')
      ..id = 7
      ..baseUrl = 'https://example.org'
      ..itemType = ItemType.manga;
    await tester.runAsync(
      () => migrateLibraryItem(
        ref: hostRef,
        oldManga: local,
        selectedManga: MManga(name: 'Berserk', link: '/berserk'),
        preview: MManga(
          name: 'Berserk',
          link: '/berserk',
          chapters: [MChapter(name: 'Chapter 1', url: '/berserk/1')],
        ),
        destinationSource: destination,
      ),
    );

    final migrated = isar.mangas.getSync(local.id!)!;
    expect(migrated.sourceId, 7);
    expect(migrated.isLocalArchive, isFalse);
    // The reading progress came along to the source's chapter.
    final chapters = isar.chapters
        .filter()
        .mangaIdEqualTo(local.id)
        .findAllSync();
    expect(chapters.map((c) => (c.url, c.isRead)), [('/berserk/1', true)]);
  });

  testWidgets('what changed while the matches were found is migrated too', (
    tester,
  ) async {
    late WidgetRef hostRef;
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, ref, _) {
            hostRef = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final manga = Manga(
      source: 'Old',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: '',
      lang: 'en',
      link: '/old/berserk',
      name: 'Berserk',
      status: Status.unknown,
      description: '',
      sourceId: 3,
      favorite: true,
    );
    Chapter chapter(String name, String url) =>
        Chapter(mangaId: null, name: name, url: url);
    void attach(Chapter c) {
      c
        ..mangaId = manga.id
        ..manga.value = manga;
      isar.chapters.putSync(c);
      c.manga.saveSync();
    }

    isar.writeTxnSync(() {
      isar.mangas.putSync(manga);
      attach(chapter('Chapter 1', '/old/1'));
    });
    // As the review screens leave it: its chapters read once, then cached.
    expect(manga.chapters.length, 1);

    // Meanwhile a library update adds a chapter, and the item is categorised.
    isar.writeTxnSync(() {
      attach(chapter('Chapter 2', '/old/2')..isRead = true);
      isar.mangas.putSync(isar.mangas.getSync(manga.id!)!..categories = [5]);
    });

    final destination = Source(name: 'Online', lang: 'en')
      ..id = 7
      ..baseUrl = 'https://example.org'
      ..itemType = ItemType.manga;
    await tester.runAsync(
      () => migrateLibraryItem(
        ref: hostRef,
        oldManga: manga,
        selectedManga: MManga(name: 'Berserk', link: '/berserk'),
        preview: MManga(
          name: 'Berserk',
          link: '/berserk',
          chapters: [
            MChapter(name: 'Chapter 2', url: '/berserk/2'),
            MChapter(name: 'Chapter 1', url: '/berserk/1'),
          ],
        ),
        destinationSource: destination,
      ),
    );

    final migrated = isar.mangas.getSync(manga.id!)!;
    expect(migrated.categories, [5]);
    final chapters = isar.chapters
        .filter()
        .mangaIdEqualTo(manga.id)
        .sortByUrl()
        .findAllSync();
    expect(chapters.map((c) => (c.url, c.isRead)), [
      ('/berserk/1', false),
      ('/berserk/2', true),
    ]);
  });
}
