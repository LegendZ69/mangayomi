import 'dart:async';

import 'package:isar_community/isar.dart';
import 'package:mangayomi/repositories/changed_part_repository.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/history_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:mangayomi/repositories/update_repository.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';

class MangaRepository {
  Manga getById(int id) => isar.mangas.getSync(id)!;

  Manga? findById(int id) => isar.mangas.getSync(id);

  Future<Manga?> findByIdAsync(int id) => isar.mangas.get(id);

  Future<Manga?> findLocalArchiveByName(String? name) => isar.mangas
      .filter()
      .isLocalArchiveEqualTo(true)
      .sourceEqualTo("local")
      .nameEqualTo(name)
      .findFirst();

  /// Other favorited entries with this exact name under this item type,
  /// regardless of source. Used to warn before adding a manga that's already
  /// in the library from a different source, so the same title doesn't end
  /// up favorited twice under two separate rows.
  Future<List<Manga>> findFavoritesByItemTypeAndName(
    ItemType itemType,
    String? name,
  ) => isar.mangas
      .filter()
      .itemTypeEqualTo(itemType)
      .nameEqualTo(name)
      .favoriteEqualTo(true)
      .findAll();

  Future<bool> isEmptyByLangNameSource(
    String? lang,
    String? name,
    String? source,
  ) => isar.mangas
      .filter()
      .langEqualTo(lang)
      .nameEqualTo(name)
      .sourceEqualTo(source)
      .isEmpty();

  Future<List<Manga>> findAllByLangNameSource(
    String? lang,
    String? name,
    String? source,
  ) => isar.mangas
      .filter()
      .langEqualTo(lang)
      .nameEqualTo(name)
      .sourceEqualTo(source)
      .findAll();

  List<Manga> getAll() => isar.mangas.where().findAllSync();

  List<Manga> getChangedSince(int since) => isar.mangas
      .filter()
      .updatedAtGreaterThan(since, include: true)
      .findAllSync();

  // Indexed, as in ChapterRepository.getByClientId.
  Manga? getByClientId(int clientId) =>
      isar.mangas.where().clientIdEqualTo(clientId).findFirstSync() ??
      isar.mangas.getSync(clientId);

  // The title's natural key, as the sync engine has it: two sources may
  // give the same relative link. Through the source index, as sync calls
  // this for every title it does not know by clientId.
  Manga? findBySourceLinkAndItemType(
    String? source,
    String link,
    ItemType itemType,
  ) => isar.mangas
      .where()
      .sourceEqualTo(source)
      .filter()
      .linkEqualTo(link)
      .and()
      .itemTypeEqualTo(itemType)
      .findFirstSync();

  // Async twin, for callers already inside an async writeTxn/writeTransactionAsync
  // — Isar rejects a sync findAllSync() call from inside an async transaction.
  Future<List<Manga>> getAllAsync() => isar.mangas.where().findAll();

  Future<List<Manga>> getAllLocal() => isar.mangas
      .filter()
      .sourceEqualTo("local")
      .or()
      .linkContains("Mangayomi/local")
      .or()
      .linkContains("Mangayomi\\local")
      .findAll();

  List<Manga?> getAllByIds(List<int> ids) => isar.mangas.getAllSync(ids);

  Stream<List<int>> watchIdsByItemTypeAndSearch(
    ItemType itemType,
    String search,
  ) => isar.mangas
      .filter()
      .itemTypeEqualTo(itemType)
      .nameContains(search, caseSensitive: false)
      .idProperty()
      .watch(fireImmediately: true);

  /// What is in the database without being in the library, but for what
  /// the local tracker holds: that is kept on purpose, and is all the local
  /// tracker has to point at.
  List<Manga> getNonFavorites() {
    final tracked = trackRepository.mangaIdsBySyncId(
      TrackerProviders.local.syncId,
    );
    return isar.mangas
        .filter()
        .favoriteEqualTo(false)
        .findAllSync()
        .where((manga) => !tracked.contains(manga.id))
        .toList();
  }

  List<Manga> getByItemTypeNames(Iterable<ItemType?> itemTypes) => isar.mangas
      .filter()
      .anyOf(
        itemTypes,
        (q, element) =>
            element == null ? q.idIsNull() : q.itemTypeEqualTo(element),
      )
      .findAllSync();

  List<Manga> getLocalArchive() =>
      isar.mangas.filter().isLocalArchiveEqualTo(true).findAllSync();

  List<Manga> getBySourceLocalOrArchive() => isar.mangas
      .filter()
      .sourceEqualTo("local")
      .or()
      .sourceEqualTo("archive")
      .findAllSync();

  Future<List<Manga>> getLocalByItemTypeSortedByDateAdded(
    ItemType itemType,
    int offset,
    int limit,
  ) => isar.mangas
      .filter()
      .itemTypeEqualTo(itemType)
      .group(
        (q) => q
            .sourceEqualTo("local")
            .or()
            .linkContains("Mangayomi/local")
            .or()
            .linkContains("Mangayomi\\local"),
      )
      .sortByDateAddedDesc()
      .offset(offset)
      .limit(limit)
      .findAll();

  Future<List<Manga>> getLocalByItemTypeSortedByName(
    ItemType itemType,
    int offset,
    int limit,
  ) => isar.mangas
      .filter()
      .itemTypeEqualTo(itemType)
      .group(
        (q) => q
            .sourceEqualTo("local")
            .or()
            .linkContains("Mangayomi/local")
            .or()
            .linkContains("Mangayomi\\local"),
      )
      .sortByName()
      .offset(offset)
      .limit(limit)
      .findAll();

  Future<List<Manga>> searchLocalByItemType(
    ItemType itemType,
    String query,
    int offset,
    int limit,
  ) => isar.mangas
      .filter()
      .itemTypeEqualTo(itemType)
      .group(
        (q) => q
            .sourceEqualTo("local")
            .or()
            .linkContains("Mangayomi/local")
            .or()
            .linkContains("Mangayomi\\local"),
      )
      .nameContains(query, caseSensitive: false)
      .offset(offset)
      .limit(limit)
      .findAll();

  List<Manga> getFavorites() =>
      isar.mangas.where().favoriteEqualToAnyItemType(true).findAllSync();

  int countFavorites() =>
      isar.mangas.where().favoriteEqualToAnyItemType(true).countSync();

  List<Manga> getByItemType(ItemType itemType) =>
      isar.mangas.filter().itemTypeEqualTo(itemType).findAllSync();

  Future<int> countFavoritesByItemType(ItemType itemType) =>
      isar.mangas.where().favoriteItemTypeEqualTo(true, itemType).count();

  Future<List<int>> getCompletedFavoriteIds(ItemType itemType) => isar.mangas
      .where()
      .favoriteItemTypeEqualTo(true, itemType)
      .filter()
      .statusEqualTo(Status.completed)
      .idProperty()
      .findAll();

  Future<List<Manga>> getFavoritesNonLocalArchiveByItemType(
    ItemType itemType,
  ) => isar.mangas
      .where()
      .favoriteItemTypeEqualTo(true, itemType)
      .filter()
      .isLocalArchiveEqualTo(false)
      .findAll();

  List<Manga> getFavoritesNonLocalArchive() => isar.mangas
      .where()
      .favoriteEqualToAnyItemType(true)
      .filter()
      .isLocalArchiveEqualTo(false)
      .findAllSync();

  List<Manga> getFavoritesByItemTypeIdNotNull(ItemType itemType) =>
      getFavoritesByItemType(itemType);

  List<Manga> getFavoritesByItemType(ItemType itemType) =>
      isar.mangas.where().favoriteItemTypeEqualTo(true, itemType).findAllSync();

  Stream<List<Manga>> watchCalendarFavorites(ItemType itemType) => isar.mangas
      .where()
      .favoriteItemTypeEqualTo(true, itemType)
      .filter()
      .anyOf([
        Status.ongoing,
        Status.unknown,
        Status.publishingFinished,
      ], (q, status) => q.statusEqualTo(status))
      .smartUpdateDaysIsNotNull()
      .smartUpdateDaysGreaterThan(0)
      .watch(fireImmediately: true);

  Stream<List<Manga>> watchByLangNameSource(
    String? lang,
    String? name,
    String? source,
  ) => isar.mangas
      .filter()
      .langEqualTo(lang)
      .nameEqualTo(name)
      .sourceEqualTo(source)
      .watch(fireImmediately: true);

  Stream<List<Manga>> watchBySourceAndLang(String? source, String? lang) => isar
      .mangas
      .filter()
      .sourceEqualTo(source)
      .langEqualTo(lang)
      .watch(fireImmediately: true);

  Stream<List<Manga>> watchLocalByItemType(ItemType itemType) => isar.mangas
      .filter()
      .itemTypeEqualTo(itemType)
      .group(
        (q) => q
            .sourceEqualTo("local")
            .or()
            .linkContains("Mangayomi/local")
            .or()
            .linkContains("Mangayomi\\local"),
      )
      .watch(fireImmediately: true);

  Stream<List<Manga>> watchFavoritesByItemTypeAndName(
    ItemType itemType,
    String? name,
  ) => isar.mangas
      .filter()
      .itemTypeEqualTo(itemType)
      .nameEqualTo(name)
      .favoriteEqualTo(true)
      .watch(fireImmediately: true);

  Stream<Manga?> watchById(int id) =>
      isar.mangas.watchObject(id, fireImmediately: true);

  // Same query isar_providers.dart already runs; relocated, not changed.
  Stream<List<Manga>> watchFavorites(ItemType itemType, {int? categoryId}) {
    final base = isar.mangas.where().favoriteItemTypeEqualTo(true, itemType);
    return categoryId == null
        ? base.watch(fireImmediately: true)
        : base
              .filter()
              .categoriesIsNotEmpty()
              .categoriesElementEqualTo(categoryId)
              .watch(fireImmediately: true);
  }

  // Same query isar_providers.dart already runs; relocated, not changed.
  Stream<List<Manga>> watchFavoritesWithoutCategories(ItemType itemType) {
    return isar.mangas
        .where()
        .favoriteItemTypeEqualTo(true, itemType)
        .filter()
        .group((q) => q.categoriesIsEmpty().or().categoriesIsNull())
        .watch(fireImmediately: true);
  }

  // Local archives get fully wiped (via wipeManga); everything else just unfavorites.
  Future<void> removeFromLibrary(Manga manga) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      if (manga.isLocalArchive ?? false) {
        _wipeAll([manga]);
      } else {
        manga.favorite = false;
        manga.updatedAt = DateTime.now().millisecondsSinceEpoch;
        isar.mangas.putSync(manga);
      }
    });
  });

  Future<void> putAll(List<Manga> mangas) =>
      dbWriteQueue.run(() => isar.writeTxn(() => isar.mangas.putAll(mangas)));

  // Stamps updatedAt for callers that just want to persist a mutated Manga
  // they already hold, without setting the timestamp themselves.
  Future<void> save(Manga manga) => dbWriteQueue.run(
    () => isar.writeTxn(() async {
      manga.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await isar.mangas.put(manga);
    }),
  );

  /// Sets when manga [id] was last read to [now], on the row as stored: a
  /// reader's copy is the one loaded when it opened, and written whole it
  /// would put back what a library update or a sync changed since.
  Future<void> touchLastRead(int id, int now) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      final stored = isar.mangas.getSync(id);
      if (stored == null) return;
      stored
        ..lastRead = now
        ..updatedAt = now;
      isar.mangas.putSync(stored);
    });
  });

  // Plain put, no updatedAt stamping — for callers that already set it (or
  // deliberately don't) and need the generated id back.
  Future<int> put(Manga manga) => dbWriteQueue.run(() {
    late final int id;
    isar.writeTxnSync(() {
      id = isar.mangas.putSync(manga);
    });
    return id;
  });

  Future<void> delete(int id) =>
      dbWriteQueue.run(() => isar.writeTxn(() => isar.mangas.delete(id)));

  // Sync primitive below is for callers already inside a write transaction
  // opened by transaction()/writeTransaction() — it doesn't queue on its own.
  int putSync(Manga manga) => isar.mangas.putSync(manga);

  void deleteSync(int id) => isar.mangas.deleteSync(id);

  void putAllSync(List<Manga> mangas) => isar.mangas.putAllSync(mangas);

  void clearSync() => isar.mangas.clearSync();

  Future<int> putAsync(Manga manga) => isar.mangas.put(manga);

  Future<bool> deleteAsync(int id) => isar.mangas.delete(id);

  // Escape hatch for manga-rooted transactions too specific to name (diffing
  // a source refresh against existing chapters, importing a new manga with
  // its first batch of chapters, etc.) — still queued through dbWriteQueue,
  // just without inventing a one-call-site method for each shape.
  Future<T> transaction<T>(FutureOr<T> Function() body) =>
      dbWriteQueue.run(body);

  // Same, but opens the write transaction too, so callers never touch isar.
  Future<T> writeTransaction<T>(T Function() body) =>
      dbWriteQueue.run(() => isar.writeTxnSync(body));

  // Async variant, for bodies that need to await other async isar calls
  // inside the same transaction.
  Future<T> writeTransactionAsync<T>(
    Future<T> Function() body, {
    void Function()? afterCommit,
  }) => dbWriteQueue.run(() async {
    final result = await isar.writeTxn(body);
    // Publish ID redirects before another queued write can enqueue a stale ID.
    afterCommit?.call();
    return result;
  });

  // Queued, transacted wipeManga for callers with a batch of mangas and no
  // other work to fold into the same transaction.
  Future<void> wipeMangas(List<Manga> mangas) => dbWriteQueue.run(() {
    isar.writeTxnSync(() => _wipeAll(mangas));
  });

  // Chapters belonging to [manga], whether linked through its Isar backlink
  // or referenced by mangaId alone.
  List<Chapter> _chaptersOf(Manga manga) {
    final byId = <int, Chapter>{};
    if (manga.chapters.isAttached) {
      for (final chapter in manga.chapters) {
        if (chapter.id != null) byId[chapter.id!] = chapter;
      }
    }
    if (manga.id != null) {
      for (final chapter in chapterRepository.getAllByMangaId(manga.id)) {
        if (chapter.id != null) byId[chapter.id!] = chapter;
      }
    }
    return byId.values.toList();
  }

  // wipeManga for each, then their per-series settings in one write of the
  // settings row instead of one per series.
  void _wipeAll(List<Manga> mangas) {
    final chapterIds = <int>{};
    for (final manga in mangas) {
      chapterIds.addAll(_chaptersOf(manga).map((c) => c.id!));
      wipeManga(manga);
    }
    _dropSeriesSettings({for (final m in mangas) m.id!}, chapterIds);
  }

  // Deletes every Isar record tied to a manga: history, updates, downloads,
  // chapters, and the manga itself. Notifies the sync outbox so the removal
  // propagates. Must run inside an already-open write transaction.
  void wipeManga(Manga manga) {
    final histories = isar.historys
        .where()
        .mangaIdEqualTo(manga.id)
        .findAllSync();
    for (var history in histories) {
      isar.historys.deleteSync(history.id!);
      changedPartRepository.recordIfSyncOn(
        ActionType.removeHistory,
        history.id,
        "{}",
        false,
        clientId: history.clientId,
      );
    }

    final updates = isar.updates.where().mangaIdEqualTo(manga.id).findAllSync();
    for (var update in updates) {
      isar.updates.deleteSync(update.id!);
      changedPartRepository.recordIfSyncOn(
        ActionType.removeUpdate,
        update.id,
        "{}",
        false,
        clientId: update.clientId,
      );
    }

    for (var chapter in _chaptersOf(manga)) {
      isar.downloads.deleteSync(chapter.id!);
      isar.chapters.deleteSync(chapter.id!);
      changedPartRepository.recordIfSyncOn(
        ActionType.removeChapter,
        chapter.id,
        "{}",
        false,
        clientId: chapter.clientId,
      );
    }
    isar.mangas.deleteSync(manga.id!);
    changedPartRepository.recordIfSyncOn(
      ActionType.removeItem,
      manga.id,
      "{}",
      false,
      clientId: manga.clientId,
    );
  }

  // Bulk-drops every manga in mangaList along with their chapters, and
  // (unless kept) history/downloads too, then optionally removes the source
  // itself. Downloaded files are deleted by the caller first, since that's
  // disk I/O rather than a DB write. Tracks are kept, as the confirmation
  // says.
  //
  // Notifies the sync outbox as wipeManga does, or the other devices keep
  // the series and bring it back here. Not when history is kept, nor for a
  // tracked series: the host drops everything of a removed series, history
  // and tracks included, on every device, this one too.
  Future<void> deleteLibrarySourceGroup(
    List<Manga> mangaList, {
    int? removeSourceId,
    bool keepHistory = false,
    bool keepDownloads = false,
  }) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      final propagate = !keepHistory;
      final allChapterIds = <int>{};
      for (final manga in mangaList) {
        final chapters = chapterRepository.getAllByMangaId(manga.id);
        final chapterIds = chapters.map((c) => c.id!).toList();
        allChapterIds.addAll(chapterIds);
        if (chapterIds.isNotEmpty) {
          if (!keepDownloads) isar.downloads.deleteAllSync(chapterIds);
          isar.chapters.deleteAllSync(chapterIds);
        }
        // Nor for a series with tracking links: the host would drop them with
        // it, and the next pull would delete them here too.
        if (!propagate ||
            trackRepository.getAllByMangaId(manga.id).isNotEmpty) {
          continue;
        }
        for (final chapter in chapters) {
          _recordRemoval(
            ActionType.removeChapter,
            chapter.id,
            chapter.clientId,
          );
        }
        for (final history in historyRepository.getAllByMangaId(manga.id)) {
          _recordRemoval(
            ActionType.removeHistory,
            history.id,
            history.clientId,
          );
        }
        for (final update in updateRepository.getAllByMangaId(manga.id)) {
          _recordRemoval(ActionType.removeUpdate, update.id, update.clientId);
        }
        _recordRemoval(ActionType.removeItem, manga.id, manga.clientId);
      }
      final mangaIds = mangaList.map((m) => m.id!).toList();
      if (mangaIds.isNotEmpty) {
        if (!keepHistory) {
          isar.historys
              .filter()
              .anyOf(mangaIds, (q, id) => q.mangaIdEqualTo(id))
              .deleteAllSync();
        }
        isar.updates
            .filter()
            .anyOf(mangaIds, (q, id) => q.mangaIdEqualTo(id))
            .deleteAllSync();
        isar.mangas.deleteAllSync(mangaIds);
      }
      _dropSeriesSettings(mangaIds.toSet(), allChapterIds);
      if (removeSourceId != null) {
        isar.sources.deleteSync(removeSourceId);
      }
    });
  });

  // Folds each of `others` into `primary`: chapters/history/updates/tracks
  // that don't already exist on primary (matched by chapter url, then track
  // syncId) are reassigned to it, duplicates are dropped in favour of
  // primary's copy (keeping read state if only the dropped copy had it), and
  // each of `others` is deleted once its rows are gone.
  //
  // What moves is stamped, so that the other devices move it too, and what
  // is dropped is recorded in the sync outbox. The merged-away series
  // themselves are not: the host would drop with them every row still
  // under them, and the moved rows may only reach it in a later request.
  Future<void> mergeGroup(Manga primary, List<Manga> others) =>
      dbWriteQueue.run(() {
        isar.writeTxnSync(() {
          final now = DateTime.now().millisecondsSinceEpoch;
          final primaryByUrl = <String, Chapter>{
            for (final c in chapterRepository.getAllByMangaId(primary.id))
              ?_chapterDedupKey(c): c,
          };
          final droppedChapterIds = <int>{};
          // Dropped chapter id -> the kept one its read state went to, so
          // the reader's resume page goes along.
          final movedPages = <int, int>{};

          for (final other in others) {
            final otherId = other.id!;
            final otherChapters = chapterRepository.getAllByMangaId(otherId);

            final remap = <int, Chapter>{};
            final chaptersToDelete = <Chapter>[];
            final chaptersToUpdate = <Chapter>{};

            for (final chapter in otherChapters) {
              final key = _chapterDedupKey(chapter);
              final existing = key != null ? primaryByUrl[key] : null;
              if (existing != null) {
                final otherHasState =
                    (chapter.isRead ?? false) ||
                    (chapter.lastPageRead ?? '').isNotEmpty;
                final existingHasState =
                    (existing.isRead ?? false) ||
                    (existing.lastPageRead ?? '').isNotEmpty;
                if (otherHasState && !existingHasState) {
                  existing.isRead = chapter.isRead;
                  existing.lastPageRead = chapter.lastPageRead;
                  chaptersToUpdate.add(existing);
                  movedPages[chapter.id!] = existing.id!;
                }
                if ((chapter.isBookmarked ?? false) &&
                    !(existing.isBookmarked ?? false)) {
                  existing.isBookmarked = true;
                  chaptersToUpdate.add(existing);
                }
                remap[chapter.id!] = existing;
                chaptersToDelete.add(chapter);
              } else {
                chapter.mangaId = primary.id;
                chapter.manga.value = primary;
                chapter.updatedAt = now;
                isar.chapters.putSync(chapter);
                chapter.manga.saveSync();
                if (key != null) primaryByUrl[key] = chapter;
                remap[chapter.id!] = chapter;
              }
            }
            if (chaptersToUpdate.isNotEmpty) {
              for (final chapter in chaptersToUpdate) {
                chapter.updatedAt = now;
              }
              isar.chapters.putAllSync(chaptersToUpdate.toList());
            }

            final historyEntries = historyRepository.getAllByMangaId(otherId);
            for (final h in historyEntries) {
              final kept = h.chapterId != null ? remap[h.chapterId] : null;
              if (kept == null) {
                isar.historys.deleteSync(h.id!);
                _recordRemoval(ActionType.removeHistory, h.id, h.clientId);
                continue;
              }
              h.mangaId = primary.id;
              h.chapterId = kept.id;
              h.chapter.value = kept;
              h.updatedAt = now;
              isar.historys.putSync(h);
              h.chapter.saveSync();
            }

            final updateEntries = updateRepository.getAllByMangaId(otherId);
            for (final u in updateEntries) {
              u.chapter.loadSync();
              final oldChapter = u.chapter.value;
              final kept = oldChapter != null ? remap[oldChapter.id] : null;
              if (kept == null) {
                isar.updates.deleteSync(u.id!);
                _recordRemoval(ActionType.removeUpdate, u.id, u.clientId);
                continue;
              }
              u.mangaId = primary.id;
              u.chapter.value = kept;
              u.updatedAt = now;
              isar.updates.putSync(u);
              u.chapter.saveSync();
            }

            final primarySyncIds = trackRepository
                .getAllByMangaId(primary.id)
                .map((t) => t.syncId)
                .toSet();
            for (final t in trackRepository.getAllByMangaId(otherId)) {
              if (t.syncId != null && primarySyncIds.contains(t.syncId)) {
                isar.tracks.deleteSync(t.id!);
                _recordRemoval(ActionType.removeTrack, t.id, t.clientId);
              } else {
                t.mangaId = primary.id;
                t.updatedAt = now;
                isar.tracks.putSync(t);
                primarySyncIds.add(t.syncId);
              }
            }

            if (chaptersToDelete.isNotEmpty) {
              final ids = [for (final c in chaptersToDelete) c.id!];
              isar.downloads.deleteAllSync(ids);
              isar.chapters.deleteAllSync(ids);
              droppedChapterIds.addAll(ids);
              for (final c in chaptersToDelete) {
                _recordRemoval(ActionType.removeChapter, c.id, c.clientId);
              }
            }
            isar.mangas.deleteSync(otherId);
          }

          _keepOneHistory(primary.id!, now);
          _dropSeriesSettings(
            {for (final other in others) other.id!},
            droppedChapterIds,
            movedPages: movedPages,
          );
        });
      });

  // History is one row per series (the reader updates the first it finds),
  // but a merge brings the rows of every merged series along: keeps the
  // newest, with the reading time of all of them.
  void _keepOneHistory(int mangaId, int now) {
    final histories = historyRepository.getAllByMangaId(mangaId);
    if (histories.length < 2) return;
    int dateOf(History h) => int.tryParse(h.date ?? '') ?? 0;
    final newest = histories.reduce((a, b) => dateOf(b) > dateOf(a) ? b : a);
    var seconds = 0;
    for (final h in histories) {
      seconds += h.readingTimeSeconds ?? 0;
      if (identical(h, newest)) continue;
      isar.historys.deleteSync(h.id!);
      _recordRemoval(ActionType.removeHistory, h.id, h.clientId);
    }
    newest
      ..readingTimeSeconds = seconds
      ..updatedAt = now;
    isar.historys.putSync(newest);
  }

  void _recordRemoval(ActionType action, int? isarId, int? clientId) =>
      changedPartRepository.recordIfSyncOn(
        action,
        isarId,
        "{}",
        false,
        clientId: clientId,
      );

  // Per-series settings are keyed by local ids, and Isar gives the highest
  // freed ids out again once the database is reopened: left behind, a series
  // opened later would start with the sort, filters and reader modes of a
  // removed one ('downloaded only' leaving it no chapter to show), and a
  // chapter with the resume page of another. Not stamped: these ids mean
  // nothing on another device, so this is no settings change to win a sync
  // with. Must run inside an already-open write transaction.
  void _dropSeriesSettings(
    Set<int> mangaIds,
    Set<int> chapterIds, {
    Map<int, int> movedPages = const {},
  }) {
    if (mangaIds.isEmpty && chapterIds.isEmpty) return;
    final s = settingsRepository.currentOrNull;
    if (s == null) return;
    var changed = false;
    List<T>? kept<T>(List<T>? list, bool Function(T) drop) {
      if (list == null || !list.any(drop)) return list;
      changed = true;
      return [
        for (final e in list)
          if (!drop(e)) e,
      ];
    }

    bool ofManga(int? id) => mangaIds.contains(id);
    final pages = s.chapterPageIndexList;
    if (pages != null &&
        pages.any((i) => movedPages.containsKey(i.chapterId))) {
      final receiving = {for (final i in pages) ?movedPages[i.chapterId]};
      s.chapterPageIndexList = [
        for (final i in pages)
          if (movedPages[i.chapterId] case final target?)
            ChapterPageIndex(chapterId: target, index: i.index)
          else if (!receiving.contains(i.chapterId))
            i,
      ];
      changed = true;
    }
    s
      ..sortChapterList = kept(s.sortChapterList, (e) => ofManga(e.mangaId))
      ..chapterFilterDownloadedList = kept(
        s.chapterFilterDownloadedList,
        (e) => ofManga(e.mangaId),
      )
      ..chapterFilterUnreadList = kept(
        s.chapterFilterUnreadList,
        (e) => ofManga(e.mangaId),
      )
      ..chapterFilterBookmarkedList = kept(
        s.chapterFilterBookmarkedList,
        (e) => ofManga(e.mangaId),
      )
      ..filterScanlatorList = kept(
        s.filterScanlatorList,
        (e) => ofManga(e.mangaId),
      )
      ..personalReaderModeList = kept(
        s.personalReaderModeList,
        (e) => ofManga(e.mangaId),
      )
      ..personalPageModeList = kept(
        s.personalPageModeList,
        (e) => ofManga(e.mangaId),
      )
      ..autoScrollPages = kept(s.autoScrollPages, (e) => ofManga(e.mangaId))
      ..chapterNumberDisplayMangaIds = kept(
        s.chapterNumberDisplayMangaIds,
        ofManga,
      )
      ..chapterPageIndexList = kept(
        s.chapterPageIndexList,
        (e) => chapterIds.contains(e.chapterId),
      );
    if (changed) settingsRepository.putSync(s);
  }
}

String? _chapterDedupKey(Chapter c) =>
    (c.url ?? '').isNotEmpty ? c.url!.getUrlWithoutDomain : null;

final mangaRepository = MangaRepository();
