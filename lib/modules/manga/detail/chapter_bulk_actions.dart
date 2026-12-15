import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';

/// Chooses one uniform state for the bulk read/unread action.
///
/// If every selected chapter is read, the action marks all of them unread.
/// Otherwise it marks all selected chapters read.
bool bulkChapterTargetReadState(Iterable<Chapter> chapters) {
  final selected = chapters.toList(growable: false);
  return selected.isEmpty ||
      !selected.every((chapter) => chapter.isRead == true);
}

/// Chooses one uniform state for the bulk bookmark action, by the rule of
/// [bulkChapterTargetReadState]: if every selected chapter is bookmarked, the
/// action removes the bookmarks. Otherwise it bookmarks all of them, rather
/// than flipping each one and leaving a mixed selection inverted.
bool bulkChapterTargetBookmarkState(Iterable<Chapter> chapters) {
  final selected = chapters.toList(growable: false);
  return selected.isEmpty ||
      !selected.every((chapter) => chapter.isBookmarked == true);
}

/// The chapters listed below [selected] in [shown], which "Mark below as
/// read" marks. Empty when [selected] is the last row or no longer listed (a
/// quick filter tapped after selecting). Matched by id: a write to the series
/// lists fresh Chapter objects while the selection holds the old ones.
List<Chapter> chaptersBelow(List<Chapter> shown, Chapter selected) {
  final index = shown.indexWhere((chapter) => chapter.id == selected.id);
  if (index < 0) return const [];
  return shown.sublist(index + 1);
}

/// The chapter with the highest number among [chapters], the one to report
/// to trackers: the list may be sorted either way, so its first or last row
/// says nothing.
Chapter? highestNumberedChapter(Iterable<Chapter> chapters, String mangaTitle) {
  final recognition = ChapterRecognition();
  Chapter? highest;
  var highestNum = -1;
  for (final chapter in chapters) {
    final num = recognition.parseEpisodeNumber(mangaTitle, chapter.name ?? '');
    if (num > highestNum) {
      highestNum = num;
      highest = chapter;
    }
  }
  return highest;
}
