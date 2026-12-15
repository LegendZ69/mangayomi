import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/manga/detail/chapter_bulk_actions.dart';

void main() {
  Chapter chapter(bool isRead) =>
      Chapter(mangaId: 1, name: 'Chapter', isRead: isRead);

  test('multiple read chapters are uniformly marked unread', () {
    expect(bulkChapterTargetReadState([chapter(true), chapter(true)]), isFalse);
  });

  test('mixed selection is uniformly marked read', () {
    expect(bulkChapterTargetReadState([chapter(true), chapter(false)]), isTrue);
  });

  test('bookmarks a mixed selection instead of flipping each chapter', () {
    Chapter bookmarked(bool value) =>
        Chapter(mangaId: 1, name: 'Chapter', isBookmarked: value);
    expect(
      bulkChapterTargetBookmarkState([bookmarked(true), bookmarked(false)]),
      isTrue,
    );
    expect(
      bulkChapterTargetBookmarkState([bookmarked(true), bookmarked(true)]),
      isFalse,
    );
  });

  group('chaptersBelow', () {
    List<Chapter> list() => [
      for (var i = 3; i >= 1; i--)
        Chapter(mangaId: 1, name: 'Chapter $i')..id = i,
    ];

    test('is the tail under the selected row', () {
      final shown = list();
      expect(chaptersBelow(shown, shown[0]).map((c) => c.id), [2, 1]);
    });

    // It used to read past the end of the list.
    test('is empty under the last row', () {
      final shown = list();
      expect(chaptersBelow(shown, shown.last), isEmpty);
    });

    // A write to the series lists new Chapter objects: matched by identity,
    // the selection was not found and the whole list was marked read.
    test('finds the selected chapter by id in a rebuilt list', () {
      final selected = list()[1];
      expect(chaptersBelow(list(), selected).map((c) => c.id), [1]);
    });

    test('is empty when the selected chapter is filtered out', () {
      final shown = list()..removeAt(1);
      final selected = Chapter(mangaId: 1, name: 'Chapter 2')..id = 2;
      expect(chaptersBelow(shown, selected), isEmpty);
    });
  });

  // Sorted oldest first, the row under the selection is the lowest chapter
  // marked: trackers were told about it rather than the highest.
  test('the chapter reported to trackers is the highest one', () {
    final ascending = [
      for (var i = 11; i <= 14; i++) Chapter(mangaId: 1, name: 'Chapter $i'),
    ];
    expect(highestNumberedChapter(ascending, 'Series')?.name, 'Chapter 14');
    expect(
      highestNumberedChapter(ascending.reversed, 'Series')?.name,
      'Chapter 14',
    );
    expect(highestNumberedChapter(const [], 'Series'), isNull);
  });
}
