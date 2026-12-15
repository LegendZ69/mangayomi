import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

/// The chapter list reads its sort and filters back from settings, so each
/// control stores its choice before its state says so, and edits the stored
/// lists as they are when the write runs.
void main() {
  late Directory dir;
  late Isar db;
  late ProviderContainer container;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mangayomi-chapter-filter-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
    container = ProviderContainer.test();
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<Manga> seedSeries(List<String> scanlators) async {
    final manga = Manga(
      source: 'Demo',
      author: 'Author',
      artist: '',
      genre: const [],
      imageUrl: null,
      lang: 'en',
      link: '/series',
      name: 'Series',
      status: Status.ongoing,
      description: '',
      sourceId: null,
      favorite: true,
    );
    await db.writeTxn(() async {
      await db.mangas.put(manga);
      for (final (i, group) in scanlators.indexed) {
        final chapter = Chapter(
          mangaId: manga.id,
          name: 'Chapter ${i + 1}',
          scanlator: group,
        );
        await db.chapters.put(chapter);
        chapter.manga.value = manga;
        await chapter.manga.save();
      }
    });
    return (await db.mangas.get(manga.id!))!;
  }

  test('hiding a group on a series never filtered before', () async {
    final manga = await seedSeries(['A', 'B']);
    expect(settingsRepository.current.filterScanlatorList, isNull);
    final scanlators = scanlatorsFilterStateProvider(manga);
    final filtered = chapterFilterResultStateProvider(manga: manga);
    container.listen(scanlators, (_, _) {});
    container.listen(filtered, (_, _) {});
    expect(container.read(scanlators).$1, ['A', 'B']);

    // Used to read the filter back before the queued write, find none and
    // throw, leaving the list unfiltered.
    await container.read(scanlators.notifier).set(['A']);
    expect(container.read(scanlators).$2, ['A']);
    expect(container.read(filtered), isFalse);
    expect(settingsRepository.current.filterScanlatorList!.single.scanlators, [
      'A',
    ]);

    // ...and the next change read back the one before it.
    await container.read(scanlators.notifier).set([]);
    expect(container.read(scanlators).$2, isEmpty);
    expect(container.read(filtered), isTrue);
  });

  test('a sort picked before any series has one stored', () async {
    expect(settingsRepository.current.sortChapterList, isNull);
    final sort = sortChapterStateProvider(mangaId: 1);
    container.listen(sort, (_, _) {});

    await container.read(sort.notifier).set(2);

    expect(container.read(sort).index, 2);
    final stored = settingsRepository.current.sortChapterList!.single;
    expect((stored.mangaId, stored.index), (1, 2));
  });

  test(
    'two filters changed while the write queue is busy both stick',
    () async {
      final unread = chapterFilterUnreadStateProvider(mangaId: 1);
      final bookmarked = chapterFilterBookmarkedStateProvider(mangaId: 1);
      container.listen(unread, (_, _) {});
      container.listen(bookmarked, (_, _) {});
      // Holds the writes back, as a library update does.
      final busy = Completer<void>();
      unawaited(dbWriteQueue.run(() => busy.future));

      final changes = Future.wait([
        container.read(unread.notifier).update(),
        container.read(bookmarked.notifier).update(),
      ]);
      await Future<void>.delayed(Duration.zero);
      // Not ahead of what the chapter list will read from settings.
      expect(container.read(unread), 0);

      busy.complete();
      await changes;
      expect(container.read(unread), 1);
      expect(container.read(bookmarked), 1);
      // Each write used to put back a copy of the settings taken when it was
      // queued, without the change queued ahead of it.
      final settings = settingsRepository.current;
      expect(settings.chapterFilterUnreadList!.single.type, 1);
      expect(settings.chapterFilterBookmarkedList!.single.type, 1);
    },
  );
}
