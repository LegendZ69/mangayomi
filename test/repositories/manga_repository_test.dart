import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';

void main() {
  late Directory directory;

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
    directory = Directory.systemTemp.createTempSync('manga_repository');
    isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        ChangedPartSchema,
        DownloadSchema,
        HistorySchema,
        SettingsSchema,
        SourceSchema,
        SyncPreferenceSchema,
        TrackSchema,
        UpdateSchema,
      ],
      directory: directory.path,
      name: 'manga_repository_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('save queues behind an active async Isar write', () async {
    final transactionStarted = Completer<void>();
    final releaseTransaction = Completer<void>();
    final activeTransaction = isar.writeTxn(() async {
      transactionStarted.complete();
      await releaseTransaction.future;
    });
    await transactionStarted.future;

    final manga = Manga(
      source: 'test',
      author: 'author',
      artist: 'artist',
      genre: const [],
      imageUrl: '',
      lang: 'en',
      link: '/test',
      name: 'Test',
      status: Status.unknown,
      description: '',
      sourceId: 1,
    )..favorite = true;

    final save = mangaRepository.save(manga);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    releaseTransaction.complete();
    await activeTransaction;
    await save;

    expect(manga.id, isNotNull);
    expect(isar.mangas.getSync(manga.id!)?.favorite, true);
  });

  Manga series(String name, {int? clientId}) => Manga(
    source: 'test',
    author: '',
    artist: '',
    genre: const [],
    imageUrl: '',
    lang: 'en',
    link: '/$name',
    name: name,
    status: Status.unknown,
    description: '',
    sourceId: 1,
    clientId: clientId,
  )..favorite = true;

  Chapter chapterOf(
    Manga manga,
    String url, {
    int? clientId,
    bool isRead = false,
    bool isBookmarked = false,
    String lastPageRead = '',
  }) {
    final chapter = Chapter(
      mangaId: manga.id,
      name: url,
      url: url,
      clientId: clientId,
      isRead: isRead,
      isBookmarked: isBookmarked,
      lastPageRead: lastPageRead,
    )..manga.value = manga;
    isar.chapters.putSync(chapter);
    chapter.manga.saveSync();
    return chapter;
  }

  History historyOf(
    Manga manga,
    Chapter chapter,
    String date,
    int seconds, {
    int? clientId,
  }) {
    final history = History(
      clientId: clientId,
      mangaId: manga.id,
      chapterId: chapter.id,
      itemType: ItemType.manga,
      date: date,
      readingTimeSeconds: seconds,
    )..chapter.value = chapter;
    isar.historys.putSync(history);
    history.chapter.saveSync();
    return history;
  }

  void syncOn() =>
      isar.syncPreferences.putSync(SyncPreference(syncId: 1, syncOn: true));

  Set<(ActionType, int?)> recorded() => {
    for (final part in isar.changedParts.where().findAllSync())
      (part.actionType, part.clientId),
  };

  // Sync applies every pulled row through these: they must find a row by its
  // clientId, or by its local id for a row that never had one.
  test('getByClientId finds by clientId first, then by local id', () {
    late Manga first, second;
    late Chapter chapter;
    isar.writeTxnSync(() {
      first = series('First', clientId: 900);
      isar.mangas.putSync(first);
      // Its clientId is the local id of the first series.
      second = series('Second', clientId: first.id);
      isar.mangas.putSync(second);
      chapter = chapterOf(second, '/c1', clientId: 700);
    });

    expect(mangaRepository.getByClientId(900)?.id, first.id);
    expect(mangaRepository.getByClientId(first.id!)?.id, second.id);
    expect(mangaRepository.getByClientId(second.id!)?.id, second.id);
    expect(mangaRepository.getByClientId(123456), isNull);

    expect(chapterRepository.getByClientId(700)?.id, chapter.id);
    expect(chapterRepository.getByClientId(chapter.id!)?.id, chapter.id);
    expect(chapterRepository.getByClientId(123456), isNull);
    expect(
      chapterRepository.findByUrlAndMangaId('/c1', second.id!)?.id,
      chapter.id,
    );
    expect(chapterRepository.findByUrlAndMangaId('/c1', first.id!), isNull);
  });

  // Isar gives freed ids out again: a series opened later must not start
  // with the filters and resume pages of a removed one.
  test('wiping a series drops its per-series settings', () async {
    late Manga gone, kept;
    late Chapter goneChapter, keptChapter;
    isar.writeTxnSync(() {
      gone = series('Gone');
      kept = series('Kept');
      isar.mangas.putAllSync([gone, kept]);
      goneChapter = chapterOf(gone, '/g1');
      keptChapter = chapterOf(kept, '/k1');
      isar.settings.putSync(
        Settings()
          ..sortChapterList = [
            SortChapter(mangaId: gone.id),
            SortChapter(mangaId: kept.id),
          ]
          ..chapterFilterDownloadedList = [
            ChapterFilterDownloaded(mangaId: gone.id, type: 1),
            ChapterFilterDownloaded(mangaId: kept.id, type: 1),
          ]
          ..chapterPageIndexList = [
            ChapterPageIndex(chapterId: goneChapter.id, index: 4),
            ChapterPageIndex(chapterId: keptChapter.id, index: 2),
          ]
          ..updatedAt = 5,
      );
    });

    await mangaRepository.wipeMangas([gone]);

    final settings = isar.settings.getSync(227)!;
    expect(settings.sortChapterList!.map((e) => e.mangaId), [kept.id]);
    expect(settings.chapterFilterDownloadedList!.map((e) => e.mangaId), [
      kept.id,
    ]);
    expect(settings.chapterPageIndexList!.map((e) => e.chapterId), [
      keptChapter.id,
    ]);
    // Housekeeping of this device's ids, not a settings change to sync.
    expect(settings.updatedAt, 5);
  });

  test('deleting a source library is recorded for sync', () async {
    late Manga manga, tracked;
    late Chapter chapter;
    isar.writeTxnSync(() {
      syncOn();
      manga = series('Dead source', clientId: 11);
      tracked = series('Tracked', clientId: 21);
      isar.mangas.putAllSync([manga, tracked]);
      chapter = chapterOf(manga, '/d1', clientId: 12);
      historyOf(manga, chapter, '1', 0, clientId: 13);
      chapterOf(tracked, '/t1', clientId: 22);
      isar.tracks.putSync(
        Track(mangaId: tracked.id, syncId: 2, status: TrackStatus.reading),
      );
    });

    await mangaRepository.deleteLibrarySourceGroup([manga, tracked]);

    // Not the tracked series: the host would drop its tracks with it, and
    // the next pull would delete them here too.
    expect(recorded(), {
      (ActionType.removeItem, 11),
      (ActionType.removeChapter, 12),
      (ActionType.removeHistory, 13),
    });
    expect(isar.mangas.countSync(), 0);
    // Kept, as the confirmation says.
    expect(isar.tracks.countSync(), 1);
  });

  // The host drops all of a removed series, history included, on every
  // device: kept history means the removal stays on this device.
  test('deleting a source library but keeping history is not synced', () async {
    late Manga manga;
    isar.writeTxnSync(() {
      syncOn();
      manga = series('Dead source', clientId: 11);
      isar.mangas.putSync(manga);
      historyOf(manga, chapterOf(manga, '/d1', clientId: 12), '1', 0);
    });

    await mangaRepository.deleteLibrarySourceGroup([manga], keepHistory: true);

    expect(recorded(), isEmpty);
    expect(isar.historys.countSync(), 1);
  });

  test('merging keeps one history row, bookmarks and resume pages', () async {
    late Manga primary, other;
    late Chapter shared, dropped, moved;
    isar.writeTxnSync(() {
      syncOn();
      primary = series('Primary', clientId: 1);
      other = series('Other', clientId: 2);
      isar.mangas.putAllSync([primary, other]);
      shared = chapterOf(primary, '/same');
      dropped = chapterOf(
        other,
        '/same',
        clientId: 22,
        isBookmarked: true,
        lastPageRead: '7',
      );
      moved = chapterOf(other, '/only-other');
      historyOf(primary, shared, '100', 30);
      historyOf(other, dropped, '200', 45);
      isar.settings.putSync(
        Settings()
          ..chapterPageIndexList = [
            ChapterPageIndex(chapterId: dropped.id, index: 6),
          ],
      );
    });

    await mangaRepository.mergeGroup(primary, [other]);

    final histories = isar.historys.where().findAllSync();
    expect(histories, hasLength(1));
    expect(histories.single.mangaId, primary.id);
    expect(histories.single.date, '200');
    expect(histories.single.chapterId, shared.id);
    expect(histories.single.readingTimeSeconds, 75);

    final kept = isar.chapters.getSync(shared.id!)!;
    expect(kept.isBookmarked, true);
    expect(kept.lastPageRead, '7');
    expect(isar.chapters.getSync(dropped.id!), isNull);
    expect(
      isar.settings
          .getSync(227)!
          .chapterPageIndexList!
          .map((e) => (e.chapterId, e.index)),
      [(shared.id, 6)],
    );

    // Moved rows are stamped so their new parent is uploaded; the series
    // merged away is not recorded, or the host would drop what moved.
    expect(isar.chapters.getSync(moved.id!)!.updatedAt, greaterThan(0));
    expect(recorded(), contains((ActionType.removeChapter, 22)));
    expect(recorded().map((e) => e.$1), isNot(contains(ActionType.removeItem)));
  });
}
