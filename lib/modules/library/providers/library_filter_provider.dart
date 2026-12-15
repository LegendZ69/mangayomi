import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'library_filter_provider.g.dart';

/// Sorts unread counts while keeping fully-read entries at the end.
///
/// Reversing the active unread values must not promote the inactive zero
/// value above titles that still have something to read.
List<T> sortByUnreadCount<T>(
  Iterable<T> values, {
  required int Function(T value) unreadCountOf,
  bool descending = false,
}) {
  final sorted = values.toList();
  final counts = <T, int>{
    for (final value in sorted) value: unreadCountOf(value),
  };
  sorted.sort((a, b) {
    final aCount = counts[a]!;
    final bCount = counts[b]!;
    if (aCount == 0 && bCount != 0) return 1;
    if (bCount == 0 && aCount != 0) return -1;
    return descending ? bCount.compareTo(aCount) : aCount.compareTo(bCount);
  });
  return sorted;
}

/// Orders two entries for the sorts that read the entry itself: by name (0),
/// last read (1), last update (2) and date added (6).
///
/// A name or a date is null on rows that came from a sync, a backup or a local
/// folder's metadata file. The sort runs while the library builds, so a null
/// check here replaced the whole tab with an error. Names compare without
/// case, or every lower-case title is listed after the capitalised ones.
int compareLibraryManga(Manga a, Manga b, int sortType) {
  switch (sortType) {
    case 0:
      final aName = a.name ?? '';
      final bName = b.name ?? '';
      final byName = aName.toLowerCase().compareTo(bName.toLowerCase());
      return byName != 0 ? byName : aName.compareTo(bName);
    case 1:
      return (a.lastRead ?? 0).compareTo(b.lastRead ?? 0);
    case 2:
      return (a.lastUpdate ?? 0).compareTo(b.lastUpdate ?? 0);
    case 6:
      return (a.dateAdded ?? 0).compareTo(b.dateAdded ?? 0);
    default:
      return 0;
  }
}

/// Pre-fetches all downloaded chapter IDs in a single Isar query.
/// Returns a [Set<int>] for O(1) lookup instead of per-chapter queries.
@riverpod
Stream<Set<int>> downloadedChapterIds(Ref ref) {
  return downloadRepository.watchDownloaded().map(
    (list) => list.map((d) => d.id).whereType<int>().toSet(),
  );
}

/// Pre-fetches all manga IDs that have at least one tracking entry reactively.
@riverpod
Stream<Set<int>> trackedMangaIds(Ref ref) {
  return trackRepository.watchAll().map(
    (tracks) => tracks.map((t) => t.mangaId).whereType<int>().toSet(),
  );
}

/// Filters and sorts a list of [Manga] based on library filter/sort settings.
@riverpod
List<Manga> filteredLibraryManga(
  Ref ref, {
  required List<Manga> data,
  required int downloadFilterType,
  required int unreadFilterType,
  required int startedFilterType,
  required int bookmarkedFilterType,
  required int completedFilterType,
  required int trackingFilterType,
  required int sortType,
  required bool downloadedOnly,
  required String searchQuery,
  required bool ignoreFiltersOnSearch,
  required List<String> sourceIds,
  required Settings settings,
}) {
  final downloadedIds =
      ref.watch(downloadedChapterIdsProvider).asData?.value ?? const <int>{};
  final trackedIds =
      ref.watch(trackedMangaIdsProvider).asData?.value ?? const <int>{};

  List<Manga> mangas;

  // Skip all filters, just do search
  if (searchQuery.isNotEmpty && ignoreFiltersOnSearch) {
    mangas = data
        .where((element) => _matchesSearchQuery(element, searchQuery))
        .toList();
  } else {
    mangas = data.where((element) {
      // Filter by download — uses Set lookup instead of per-chapter Isar query.
      // A local entry's chapters are files on the device. It has no Download
      // rows and still counts as downloaded: without that, Downloaded only
      // emptied the local library. A torrent is streamed, so it does not.
      final isLocal =
          (element.isLocalArchive ?? false) && element.source != 'torrent';
      if (downloadFilterType == 1 || downloadedOnly) {
        final hasDownloaded =
            isLocal ||
            element.chapters.any(
              (chap) => chap.id != null && downloadedIds.contains(chap.id),
            );
        if (!hasDownloaded) return false;
      } else if (downloadFilterType == 2) {
        final allNotDownloaded =
            !isLocal &&
            element.chapters.every(
              (chap) => chap.id == null || !downloadedIds.contains(chap.id),
            );
        if (!allNotDownloaded) return false;
      }

      // Filter by unread: something is left to read (1) or nothing is (2).
      if (unreadFilterType != 0) {
        final hasUnread = element.chapters.any(
          (chap) => !(chap.isRead ?? false),
        );
        if (hasUnread != (unreadFilterType == 1)) return false;
      }

      // Filter by started: something has been read (1) or nothing has (2).
      // Its own test: it used to share the unread one, so Started listed
      // entries that were never opened, and each filter overrode the other.
      if (startedFilterType != 0) {
        final hasRead = element.chapters.any((chap) => chap.isRead ?? false);
        if (hasRead != (startedFilterType == 1)) return false;
      }

      // Filter by bookmarked
      if (bookmarkedFilterType == 1) {
        final hasBookmarked = element.chapters.any(
          (chap) => chap.isBookmarked!,
        );
        if (!hasBookmarked) return false;
      } else if (bookmarkedFilterType == 2) {
        final allNotBookmarked = element.chapters.every(
          (chap) => !chap.isBookmarked!,
        );
        if (!allNotBookmarked) return false;
      }

      // Filter by completed status
      if (completedFilterType == 1) {
        if (element.status != Status.completed) return false;
      } else if (completedFilterType == 2) {
        if (element.status == Status.completed) return false;
      }

      // Filter by tracking
      if (trackingFilterType == 1) {
        if (element.id == null || !trackedIds.contains(element.id)) {
          return false;
        }
      } else if (trackingFilterType == 2) {
        if (element.id != null && trackedIds.contains(element.id)) {
          return false;
        }
      }

      // Filter by source
      if (sourceIds.isNotEmpty) {
        if (element.source == null || !sourceIds.contains(element.source)) {
          return false;
        }
      }

      // Search filter
      if (searchQuery.isNotEmpty) {
        if (!_matchesSearchQuery(element, searchQuery)) return false;
      }

      return true;
    }).toList();
  }

  // Sort
  if (mangas.isNotEmpty) {
    if (sortType == 3) {
      final unreadCounts = <int, int>{};
      for (final manga in mangas) {
        if (manga.id != null) {
          // Scanlator-aware unread count (respects the per-manga filter).
          unreadCounts[manga.id!] = manga.unreadChaptersCount(settings);
        }
      }
      mangas = sortByUnreadCount(
        mangas,
        unreadCountOf: (manga) =>
            manga.id != null ? (unreadCounts[manga.id] ?? 0) : 0,
      );
    } else if (sortType == 4) {
      final totalCounts = <int, int>{};
      for (final manga in mangas) {
        if (manga.id != null) {
          totalCounts[manga.id!] = manga.chapters.length;
        }
      }
      mangas.sort((a, b) {
        final aVal = a.id != null ? (totalCounts[a.id] ?? 0) : 0;
        final bVal = b.id != null ? (totalCounts[b.id] ?? 0) : 0;
        return aVal.compareTo(bVal);
      });
    } else if (sortType == 5) {
      final lastUpload = {
        for (final manga in mangas)
          manga.id: manga.chapters.lastOrNull?.dateUpload ?? "",
      };
      mangas.sort(
        (a, b) => (lastUpload[a.id] ?? "").compareTo(lastUpload[b.id] ?? ""),
      );
    } else {
      mangas.sort((a, b) => compareLibraryManga(a, b, sortType));
    }
  }

  return mangas;
}

bool _matchesSearchQuery(Manga manga, String query) {
  final keywords = query
      .toLowerCase()
      .split(',')
      .map((k) => k.trim())
      .where((k) => k.isNotEmpty);

  return keywords.any(
    (keyword) =>
        (manga.name?.toLowerCase().contains(keyword) ?? false) ||
        (manga.source?.toLowerCase().contains(keyword) ?? false) ||
        (manga.genre?.any((g) => g.toLowerCase().contains(keyword)) ?? false),
  );
}
