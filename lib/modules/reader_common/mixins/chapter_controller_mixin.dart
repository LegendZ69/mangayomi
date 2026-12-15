import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/repositories/history_repository.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';

/// Shared navigation and history logic used by [ReaderController],
/// [NovelReaderController], and [AnimeStreamController].
///
/// Concrete classes must satisfy the single abstract member [chapter].
/// The Riverpod-generated base class already exposes the build parameter as a
/// getter, so no extra boilerplate is needed in normal cases.
///
/// [incognitoMode] and [getIsarSetting] are concrete in the mixin but can be
/// overridden — [ReaderController] overrides [getIsarSetting] to add caching.
mixin ChapterControllerMixin {
  // ---------------------------------------------------------------------------
  // Contract – provided by the Riverpod-generated superclass
  // ---------------------------------------------------------------------------

  /// The current chapter or episode.
  Chapter get chapter;

  // ---------------------------------------------------------------------------
  // Basic helpers
  // ---------------------------------------------------------------------------

  Manga getManga() => chapter.manga.value!;

  // Declared as a getter so concrete classes can override with a `final` field
  // (which is more efficient since incognito status never changes mid-session).
  bool get incognitoMode => settingsRepository.current.incognitoMode!;

  bool get hasNextChapter {
    final (index, list, _) = _locateChapter();
    return index < list.length - 1;
  }

  bool get hasPreviousChapter => _locateChapter().$1 > 0;

  Settings getIsarSetting() => settingsRepository.current;

  String getMangaName() => getManga().name!;
  String getSourceName() => getManga().source!;
  String getChapterTitle() => chapter.name!;

  // ---------------------------------------------------------------------------
  // Chapter / episode navigation
  // ---------------------------------------------------------------------------

  (int, bool) getChapterIndex() {
    final (index, _, filtered) = _locateChapter();
    return (index, filtered);
  }

  Chapter getPrevChapter() => _chapterWithOffset(-1);
  Chapter getNextChapter() => _chapterWithOffset(1);

  /// Finds this [chapter] in either the filtered list or the raw list, and
  /// returns its index with that list. The boolean indicates whether the
  /// filtered list was used (true) or the full list (false). The list is
  /// built once per call: building it sorts the whole series, and the
  /// readers ask on every rebuild.
  (int, List<Chapter>, bool) _locateChapter() {
    final manga = getManga();

    int? findIn(List<Chapter> list) {
      for (var i = 0; i < list.length; i++) {
        if (list[i].id == chapter.id) return i;
      }
      return null;
    }

    final filtered = manga.getChapterListForReading(current: chapter);
    final index = findIn(filtered);
    if (index != null) return (index, filtered, true);
    // Fallback to raw list if chapter was filtered out.
    final all = manga.chapters.toList();
    return (findIn(all)!, all, false);
  }

  Chapter _chapterWithOffset(int offset) {
    final (index, list, _) = _locateChapter();
    final target = index + offset;
    if (target < 0 || target >= list.length) {
      throw RangeError('No chapter at offset $offset from ${chapter.id}');
    }
    return list[target];
  }

  int getChaptersLength(bool isInFilterList) => isInFilterList
      ? getManga().getChapterListForReading(current: chapter).length
      : getManga().chapters.length;

  // ---------------------------------------------------------------------------
  // History
  // ---------------------------------------------------------------------------

  /// Writes a history entry for the current chapter/episode and bumps the
  /// parent manga/anime's [lastRead] timestamp.
  ///
  /// [elapsedSeconds] accumulates watch/reading time; pass 0 to skip that
  /// field (the caller is responsible for tracking wall-clock deltas).
  ///
  /// [moveToChapter] false adds the time only, and leaves the entry on the
  /// chapter it names: a reader replaced by the next chapter's is disposed
  /// after the new one has written its own chapter there.
  Future<void> setHistoryUpdate({
    int elapsedSeconds = 0,
    bool moveToChapter = true,
  }) async {
    if (incognitoMode) return;
    // Final history saving may outlive provider disposal (it awaits two writes).
    final release = chapterRepository.retainForReading(chapter);
    try {
      final manga = getManga();

      final now = DateTime.now().millisecondsSinceEpoch;
      manga.lastRead = now;
      // Not the manga as loaded when the reader opened, written whole: that
      // would put back what a library update or a sync changed since.
      await mangaRepository.touchLastRead(manga.id!, now);

      final isEmpty = historyRepository.isEmptyForManga(manga.id);

      final History history;
      if (isEmpty) {
        history = History(
          mangaId: manga.id,
          date: DateTime.now().millisecondsSinceEpoch.toString(),
          itemType: manga.itemType,
          chapterId: chapter.id,
        )..chapter.value = chapter;
      } else {
        history = historyRepository.findFirstByMangaId(manga.id)!;
        if (moveToChapter) {
          history
            ..chapterId = chapter.id
            ..chapter.value = chapter
            ..date = DateTime.now().millisecondsSinceEpoch.toString();
        }
      }

      if (elapsedSeconds > 0) {
        history.readingTimeSeconds =
            (history.readingTimeSeconds ?? 0) + elapsedSeconds;
      }
      await historyRepository.save(history);
    } finally {
      release();
    }
  }
}
