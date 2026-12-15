import 'dart:async';
import 'dart:io';

import 'package:isar_community/isar.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/chapter_consolidation.dart';

class ChapterRepository {
  Chapter getById(int id) => isar.chapters.getSync(id)!;

  Future<Chapter?> findById(int id) => isar.chapters.get(id);

  Chapter? findByIdSync(int id) => isar.chapters.getSync(id);

  /// The chapter [id] stands for now, a library update having perhaps merged
  /// its row into another; null once it is gone.
  Chapter? findForReadingSync(int id) =>
      isar.chapters.getSync(resolveChapterAlias(isar, id));

  // Through the mangaId index: sync calls this for every update it applies,
  // and a filter would walk every chapter each time. That index orders by
  // read state first; the oldest row is taken, as the filter found it.
  Chapter? findByMangaIdAndName(int? mangaId, String? name) {
    final matches = isar.chapters
        .where()
        .mangaIdEqualToAnyIsRead(mangaId)
        .filter()
        .nameEqualTo(name)
        .findAllSync();
    if (matches.isEmpty) return null;
    return matches.reduce((a, b) => a.id! <= b.id! ? a : b);
  }

  Future<Chapter?> findByMangaIdAndNameAsync(int? mangaId, String? name) => isar
      .chapters
      .filter()
      .mangaIdEqualTo(mangaId)
      .nameEqualTo(name)
      .findFirst();

  List<Chapter> getAll() => isar.chapters.filter().idIsNotNull().findAllSync();

  List<Chapter> getChangedSince(int since) => isar.chapters
      .filter()
      .updatedAtGreaterThan(since, include: true)
      .findAllSync();

  // Through the clientId index, then the primary key: a filter would walk
  // the whole collection, and sync calls this for every row it applies.
  Chapter? getByClientId(int clientId) =>
      isar.chapters.where().clientIdEqualTo(clientId).findFirstSync() ??
      isar.chapters.getSync(clientId);

  // Starts from the series' chapters, not from the whole collection.
  Chapter? findByUrlAndMangaId(String url, int mangaId) => isar.chapters
      .where()
      .mangaIdEqualToAnyIsRead(mangaId)
      .filter()
      .urlEqualTo(url)
      .findFirstSync();

  // Async twin, for callers already inside an async writeTxn/writeTransactionAsync
  // — Isar rejects a sync findAllSync() call from inside an async transaction.
  Future<List<Chapter>> getAllAsync() =>
      isar.chapters.filter().idIsNotNull().findAll();

  Future<List<Chapter>> getAllByMangaIds(Iterable<int?> mangaIds) => isar
      .chapters
      .filter()
      .anyOf(mangaIds, (q, id) => q.mangaIdEqualTo(id))
      .findAll();

  List<Chapter?> getAllByIds(List<int> ids) => isar.chapters.getAllSync(ids);

  // Every path a local chapter was imported from, once each. archivePath has
  // no index, so this reads every chapter: it is for an explicit import,
  // never for a build. Sync, so that a caller can compare it with what is on
  // disk in one go, with no write landing in between.
  List<String> archivePaths() => isar.chapters
      .filter()
      .archivePathIsNotEmpty()
      .distinctByArchivePath()
      .archivePathProperty()
      .findAllSync()
      .nonNulls
      .toList();

  List<Chapter> getAllByMangaId(int? mangaId) => mangaId == null
      ? const []
      : isar.chapters.where().mangaIdEqualToAnyIsRead(mangaId).findAllSync();

  // Through the mangaId index: the calendar asks this for every series it
  // shows, and a filter walked the whole collection each time.
  Chapter? findLatestByMangaId(int? mangaId) => mangaId == null
      ? null
      : isar.chapters
            .where()
            .mangaIdEqualToAnyIsRead(mangaId)
            .sortByDateUploadDesc()
            .findFirstSync();

  int countByMangaId(int? mangaId) => mangaId == null
      ? 0
      : isar.chapters.where().mangaIdEqualToAnyIsRead(mangaId).countSync();

  Future<int> countByMangaIdAsync(int? mangaId) => mangaId == null
      ? Future.value(0)
      : isar.chapters.where().mangaIdEqualToAnyIsRead(mangaId).count();

  Future<int> countUnreadByMangaId(int? mangaId) => mangaId == null
      ? Future.value(0)
      : isar.chapters.where().mangaIdIsReadEqualTo(mangaId, false).count();

  Future<int> countByFavoriteItemType(ItemType itemType) => isar.chapters
      .filter()
      .manga((q) => q.favoriteEqualTo(true).itemTypeEqualTo(itemType))
      .count();

  Future<int> countReadByFavoriteItemType(ItemType itemType) => isar.chapters
      .filter()
      .manga((q) => q.favoriteEqualTo(true).itemTypeEqualTo(itemType))
      .isReadEqualTo(true)
      .count();

  int countByMangaIds(List<int> mangaIds) => isar.chapters
      .filter()
      .anyOf(mangaIds, (q, id) => q.mangaIdEqualTo(id))
      .countSync();

  // Composite-index where() lookup: every chapter for a manga, any isRead value.
  List<Chapter> getAllByMangaIdIndex(int? mangaId) =>
      isar.chapters.where().mangaIdEqualToAnyIsRead(mangaId).findAllSync();

  Stream<List<Chapter>> watchByMangaId(int mangaId) => isar.chapters
      .filter()
      .manga((q) => q.idEqualTo(mangaId))
      .watch(fireImmediately: true);

  // Stamps updatedAt for callers that just want to persist a mutated Chapter
  // they already hold, without setting the timestamp themselves.
  Future<void> save(Chapter chapter) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      chapter.updatedAt = DateTime.now().millisecondsSinceEpoch;
      isar.chapters.putSync(chapter);
    });
  });

  /// Bookmarks chapter [id] (or not) on the row as stored, not on a copy
  /// held elsewhere: such a copy written whole would also put back the
  /// progress it was loaded with.
  Future<void> setBookmarked(int id, bool value) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      final stored = isar.chapters.getSync(id);
      if (stored == null) return;
      stored
        ..isBookmarked = value
        ..updatedAt = DateTime.now().millisecondsSinceEpoch;
      isar.chapters.putSync(stored);
    });
  });

  /// Puts [chapter], a reader's or player's own copy held for the whole
  /// session, with the bookmark as stored now: it is set on the row
  /// meanwhile (the reader's chapter list, a sync), and the copy's own
  /// would undo it. Inside a write transaction.
  void putProgressSync(Chapter chapter) {
    final stored = isar.chapters.getSync(chapter.id!);
    if (stored != null) chapter.isBookmarked = stored.isBookmarked;
    isar.chapters.putSync(chapter);
  }

  /// [putProgressSync] in a transaction of its own, stamping updatedAt as
  /// [save] does.
  Future<void> saveProgress(Chapter chapter) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      chapter.updatedAt = DateTime.now().millisecondsSinceEpoch;
      putProgressSync(chapter);
    });
  });

  Future<void> putAll(List<Chapter> chapters) => dbWriteQueue.run(
    () => isar.writeTxnSync(() => isar.chapters.putAllSync(chapters)),
  );

  // Same transaction as putAll, plus the parent Manga (e.g. bumping its
  // updatedAt/read state alongside a batch of chapter changes).
  Future<void> putAllWithManga(List<Chapter> chapters, Manga manga) =>
      dbWriteQueue.run(() {
        isar.writeTxnSync(() {
          isar.chapters.putAllSync(chapters);
          isar.mangas.putSync(manga);
        });
      });

  Future<void> deleteAll(List<int> ids) =>
      dbWriteQueue.run(() => isar.writeTxn(() => isar.chapters.deleteAll(ids)));

  // Sync primitives below are for callers already inside a write transaction
  // opened by transaction()/writeTransaction() — they don't queue on their own.

  void deleteSync(int id) => isar.chapters.deleteSync(id);

  int putSync(Chapter chapter) => isar.chapters.putSync(chapter);

  void putAllSync(List<Chapter> chapters) => isar.chapters.putAllSync(chapters);

  void clearSync() {
    clearChapterAliases(isar);
    isar.chapters.clearSync();
  }

  Chapter resolveForReading(Chapter chapter) {
    final current = isar.chapters.getSync(
      resolveChapterAlias(isar, chapter.id!),
    );
    return current != null && current.mangaId == chapter.mangaId
        ? current
        : chapter;
  }

  void Function() retainForReading(Chapter chapter) =>
      retainReadingChapter(isar, chapter.id!);

  void publishAliases(Map<int, Chapter> canonical) =>
      publishChapterAliases(isar, canonical);

  Future<int> putAsync(Chapter chapter) => isar.chapters.put(chapter);

  Future<bool> deleteAsync(int id) => isar.chapters.delete(id);

  Future<void> putAllAsync(List<Chapter> chapters) =>
      isar.chapters.putAll(chapters);

  Future<void> deleteAllAsync(List<int> ids) => isar.chapters.deleteAll(ids);

  // Part of the caller's existing catalog transaction; never opens another one.
  Future<ChapterConsolidation> consolidateDuplicatesAsync(
    List<Chapter> chapters, {
    required String mangaName,
    required int now,
    required bool Function(int) isScheduled,
    Future<List<Directory>> Function(Chapter, {Settings? settings})?
    resolveDirectories,
    Set<String> liveUrls = const {},
    Set<String> ambiguousLabels = const {},
  }) => consolidateChapterDuplicates(
    isar,
    chapters,
    mangaName: mangaName,
    now: now,
    isScheduled: isScheduled,
    resolveDirectories: resolveDirectories,
    liveUrls: liveUrls,
    ambiguousLabels: ambiguousLabels,
  );

  // Escape hatch for chapter-rooted transactions too specific to name
  // (linking a fresh batch to their manga, page-index + sibling-chapter
  // combined writes, etc.) — still queued through dbWriteQueue, just without
  // inventing a one-call-site method for each shape.
  Future<T> transaction<T>(FutureOr<T> Function() body) =>
      dbWriteQueue.run(body);

  // Same, but opens the write transaction too, so callers never touch isar.
  Future<T> writeTransaction<T>(T Function() body) =>
      dbWriteQueue.run(() => isar.writeTxnSync(body));

  Future<T> writeTransactionAsync<T>(Future<T> Function() body) =>
      dbWriteQueue.run(() => isar.writeTxn(body));
}

final chapterRepository = ChapterRepository();
