import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';

/// Sort/identity keys that only bucket by season if numbering actually
/// repeats across seasons (a real reset) — otherwise chapters key by raw
/// number. Precise (not truncated) so split chapters (12, 12.1, 12.5, ...)
/// sort and dedup correctly instead of colliding at the same integer. A
/// null value means the name had no detectable number at all (e.g.
/// "Special") — distinct from a genuine chapter 0, so callers know not to
/// treat every such chapter as a duplicate of every other one.
Map<int?, double?> _chapterSortKeys(
  String mangaTitle,
  List<Chapter> chapterList,
) {
  final recognition = ChapterRecognition();
  final raw = <int?, (int, double?)>{
    for (final c in chapterList)
      c.id: recognition.rawSeasonAndNumber(mangaTitle, c.name ?? ''),
  };
  final episodeToSeasons = <double, Set<int>>{};
  for (final pair in raw.values) {
    if (pair.$2 == null) continue;
    episodeToSeasons.putIfAbsent(pair.$2!, () => {}).add(pair.$1);
  }
  final numbered = raw.values.where((pair) => pair.$2 != null).length;
  final seasonLabelled = raw.values
      .where((pair) => pair.$2 != null && pair.$1 > 0)
      .length;
  final mostlySeasonLabelled = numbered > 0 && seasonLabelled / numbered >= 0.5;
  // A single collision is more likely a stray "S1-5 Recap"-style title
  // falsely matching the season regex than a real reset — require several
  // before trusting it, since a genuine per-season reset repeats numbers
  // across many chapters, not just one.
  final collisions = episodeToSeasons.values
      .where((seasons) => seasons.length > 1)
      .length;
  final resets = collisions >= 3 || (collisions >= 1 && mostlySeasonLabelled);
  return {
    for (final entry in raw.entries)
      entry.key: switch (entry.value.$2) {
        null => null,
        final ep =>
          resets
              ? (entry.value.$1 > 0 ? entry.value.$1 * 100000 + ep : ep)
              : ep,
      },
  };
}

/// Orders two lists of numbers from a chapter name number by number, so (1, 2)
/// comes before (1, 10) and (1) before (1, 1).
int _compareNumbers(List<double> a, List<double> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    final cmp = a[i].compareTo(b[i]);
    if (cmp != 0) return cmp;
  }
  return a.length.compareTo(b.length);
}

extension MangaExtensions on Manga {
  /// Number of unread chapters, excluding chapters from scanlators the user has
  /// filtered out for this manga. Mirrors the chapter list's scanlator filter,
  /// so the library "unread" badge and the unread sort reflect what the user
  /// actually sees rather than counting duplicate chapters from hidden
  /// scanlators (#796).
  int unreadChaptersCount(Settings settings) {
    final filter = settings.filterScanlatorList
        ?.where((e) => e.mangaId == id)
        .firstOrNull
        ?.scanlators;
    if (filter == null || filter.isEmpty) {
      return chapters.where((c) => !(c.isRead ?? false)).length;
    }
    return chapters
        .where((c) => !(c.isRead ?? false) && !filter.contains(c.scanlator))
        .length;
  }

  /// Every chapter, by chapter number.
  List<Chapter> _chaptersByNumber() {
    final data = chapters.toList();
    final mangaTitle = name ?? '';
    final sortKeys = _chapterSortKeys(mangaTitle, data);
    // The parts of one chapter ("第1譚 (1)", "(2)", "(3)", "#007 前編"/"後編",
    // "第4話 ①".."④", "1.1"/"1.10") share a primary number, so break ties by
    // their part order. Otherwise they stay in storage order, and a refresh
    // that adds missing parts after an already-stored later part lists them
    // backwards.
    final recognition = ChapterRecognition();
    final partNumbers = {
      for (final c in data)
        c.id: recognition.partSortKeys(mangaTitle, c.name ?? ''),
    };
    // List.sort isn't stable, so chapters tying at the same key (notably
    // every unrecognized-number chapter, which falls back to 0) would
    // otherwise shuffle unpredictably between rebuilds. Break ties by
    // original position to keep them in a consistent, deterministic order.
    final originalIndex = {for (var i = 0; i < data.length; i++) data[i].id: i};
    data.sort((a, b) {
      final cmp = (sortKeys[a.id] ?? 0).compareTo(sortKeys[b.id] ?? 0);
      if (cmp != 0) return cmp;
      final parts = _compareNumbers(
        partNumbers[a.id] ?? const [],
        partNumbers[b.id] ?? const [],
      );
      if (parts != 0) return parts;
      return (originalIndex[a.id] ?? 0).compareTo(originalIndex[b.id] ?? 0);
    });
    return data;
  }

  /// Filtered chapters respecting the user's active filters (unread,
  /// bookmarked, downloaded, scanlator). Sorted by chapter number ascending.
  /// Base list — no user-chosen sort, no deduplication.
  List<Chapter> getFilteredChapters([Settings? settingsOverride]) =>
      _filteredChapters(settingsOverride ?? settingsRepository.current);

  /// [getFilteredChapters], keeping the chapter [keepId] whatever the
  /// filters say.
  List<Chapter> _filteredChapters(Settings settings, {int? keepId}) {
    bool kept(Chapter c) => keepId != null && c.id == keepId;
    final filterUnread =
        ((settings.chapterFilterUnreadList ?? const [])
                    .where((e) => e.mangaId == id)
                    .firstOrNull ??
                ChapterFilterUnread(mangaId: id, type: 0))
            .type!;

    final filterBookmarked =
        ((settings.chapterFilterBookmarkedList ?? const [])
                    .where((e) => e.mangaId == id)
                    .firstOrNull ??
                ChapterFilterBookmarked(mangaId: id, type: 0))
            .type!;

    final filterDownloaded =
        ((settings.chapterFilterDownloadedList ?? const [])
                    .where((e) => e.mangaId == id)
                    .firstOrNull ??
                ChapterFilterDownloaded(mangaId: id, type: 0))
            .type!;

    final scanlators = settings.filterScanlatorList ?? [];
    final filter = scanlators.where((e) => e.mangaId == id);
    final filterScanlator = filter.firstOrNull?.scanlators ?? [];

    final data = _chaptersByNumber();

    final chapterIds = data.map((c) => c.id).whereType<int>().toList();
    final downloadedIds = (filterDownloaded == 0 || chapterIds.isEmpty)
        ? const <int>{}
        : downloadRepository.getDownloadedIdsAmong(chapterIds).toSet();

    return data
        .where(
          (e) =>
              kept(e) ||
              (filterUnread == 1
                  ? e.isRead == false
                  : filterUnread == 2
                  ? e.isRead == true
                  : true),
        )
        .where(
          (e) =>
              kept(e) ||
              (filterBookmarked == 1
                  ? e.isBookmarked == true
                  : filterBookmarked == 2
                  ? e.isBookmarked == false
                  : true),
        )
        .where((e) {
          if (filterDownloaded == 0 || kept(e)) return true;
          final dl = downloadedIds.contains(e.id);
          return filterDownloaded == 1 ? dl : !dl;
        })
        .where((e) => kept(e) || !filterScanlator.contains(e.scanlator))
        .toList();
  }

  /// Filtered chapters for display in the chapter list UI: same filters as
  /// [getFilteredChapters] with the user's chosen sort order and direction applied.
  List<Chapter> getSortedFilteredChapters() {
    final settings = settingsRepository.current;

    final sortChapterEntry =
        (settings.sortChapterList ?? const [])
            .where((e) => e.mangaId == id)
            .firstOrNull ??
        SortChapter(mangaId: id, index: 1);
    final sortIndex = sortChapterEntry.index!;
    final reverse = sortChapterEntry.reverse!;

    // Build on getFilteredChapters so filter logic lives in one place.
    List<Chapter> list = getFilteredChapters(settings);

    // Same stability concern as getFilteredChapters: every sort breaks
    // remaining ties by list's current (chapter-number) order.
    final originalIndex = {for (var i = 0; i < list.length; i++) list[i].id: i};
    int byPosition(Chapter a, Chapter b) =>
        (originalIndex[a.id] ?? 0).compareTo(originalIndex[b.id] ?? 0);

    switch (sortIndex) {
      case 0: // by scanlator, then chapter number
        final sortKeys = _chapterSortKeys(name ?? '', chapters.toList());
        list.sort((a, b) {
          final s = (a.scanlator ?? '').compareTo(b.scanlator ?? '');
          if (s != 0) return s;
          final cmp = (sortKeys[a.id] ?? 0).compareTo(sortKeys[b.id] ?? 0);
          if (cmp != 0) return cmp;
          return byPosition(a, b);
        });
        break;
      case 2: // by upload date
        // Chapters released together (or a source without dates) keep their
        // number order. A missing date counts as 0 rather than equal to
        // everything, which made the comparison inconsistent.
        list.sort((a, b) {
          final cmp = (int.tryParse(a.dateUpload ?? '') ?? 0).compareTo(
            int.tryParse(b.dateUpload ?? '') ?? 0,
          );
          if (cmp != 0) return cmp;
          return byPosition(a, b);
        });
        break;
      case 3: // by name
        list.sort((a, b) {
          final cmp = (a.name ?? '').compareTo(b.name ?? '');
          if (cmp != 0) return cmp;
          return byPosition(a, b);
        });
        break;
      case 1:
      default:
        // getFilteredChapters already sorted by chapter number; nothing to do.
        break;
    }

    return reverse ? list : list.reversed.toList();
  }

  /// Filtered chapters ready for sequential reading: same filters as
  /// [getFilteredChapters] but with each chapter number read from one
  /// scanlator only, so the reader advances to the next story chapter rather
  /// than another scanlator's copy of the same one. Chapters with no
  /// detectable number (key is null — e.g. "Special") are never collapsed:
  /// there is no reliable way to tell them apart, so treating them all as
  /// duplicates would silently drop real chapters instead of just scanlator
  /// copies.
  ///
  /// A copy is the same number from another scanlator. Chapters of one
  /// scanlator that share a number are the parts of that chapter ("第1譚
  /// 自動描画(1)", "(2)", "(3)"; "Chapter 10 - Part 1", "Part 2"), and all of
  /// them stay. Collapsing every chapter that shared a number skipped all
  /// but the first part.
  ///
  /// The reader's skip settings decide what goes: filtered chapters, other
  /// copies of a chapter, and, with [current] given (the chapter being read,
  /// which always stays), read chapters. Among copies of a chapter, the ones
  /// from [current]'s scanlator are kept.
  List<Chapter> getChapterListForReading({Chapter? current}) {
    final settings = settingsRepository.current;
    // The chapter being read stays even when a filter hides it, so the
    // reader can find it here instead of falling back to the raw list.
    var list = (settings.skipFilteredChapters ?? true)
        ? _filteredChapters(settings, keepId: current?.id)
        : _chaptersByNumber();
    if (current != null && (settings.skipReadChapters ?? false)) {
      list = [
        for (final c in list)
          if (c.isRead != true || c.id == current.id) c,
      ];
    }
    if (!(settings.skipDuplicateChapters ?? true)) return list;
    // Keys from the whole series, as for the sort: whether numbering restarts
    // per season is decided on every chapter, not on what the filters left.
    final sortKeys = _chapterSortKeys(name ?? '', chapters.toList());
    // A missing scanlator and an empty one are the same release.
    String scanlatorOf(Chapter c) => c.scanlator ?? '';
    // The scanlator kept for each chapter number: the first copy's, unless
    // another copy is [current] or from its scanlator.
    final kept = <double, Chapter>{};
    int rank(Chapter c) => c.id == current?.id
        ? 2
        : current != null && scanlatorOf(c) == scanlatorOf(current)
        ? 1
        : 0;
    for (final c in list) {
      final key = sortKeys[c.id];
      if (key == null) continue;
      final previous = kept[key];
      if (previous == null || rank(c) > rank(previous)) kept[key] = c;
    }
    // The list is in number order, so the copies of a number sit together
    // and dropping the other scanlators' leaves each number in its place.
    return [
      for (final c in list)
        if (sortKeys[c.id] == null ||
            scanlatorOf(c) == scanlatorOf(kept[sortKeys[c.id]]!))
          c,
    ];
  }

  /// Number of currently-filtered chapters whose name has no detectable
  /// chapter/episode number at all — surfaced to the user since it means
  /// automatic sort/dedup can't place them reliably.
  int unrecognizedChapterNumberCount() {
    final list = getFilteredChapters();
    final sortKeys = _chapterSortKeys(name ?? '', list);
    return list.where((c) => sortKeys[c.id] == null).length;
  }

  /// Count of whole numbers missing from the recognized chapter sequence —
  /// e.g. chapters 1, 2, 4, 5 present means 1 (chapter 3) is missing. Decimal
  /// extras (12.5) are floored into their whole chapter, since they aren't
  /// part of the main numbering. Season-bucketed keys are unbucketed back to
  /// their raw episode number first, since gaps only make sense within one
  /// season's own numbering, not across a season * 100000 jump.
  int missingChapterCount() {
    final list = getFilteredChapters();
    final mangaTitle = name ?? '';
    final recognition = ChapterRecognition();
    final numbers = <int>{};
    for (final c in list) {
      final (_, ep) = recognition.rawSeasonAndNumber(mangaTitle, c.name ?? '');
      if (ep != null) numbers.add(ep.floor());
    }
    if (numbers.length < 2) return 0;
    final lowest = numbers.reduce((a, b) => a < b ? a : b);
    final highest = numbers.reduce((a, b) => a > b ? a : b);
    return (highest - lowest + 1) - numbers.length;
  }
}
