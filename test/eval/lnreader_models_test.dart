import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/lnreader/m_plugin.dart';

/// What LNReader plugins return is not typed at run time: one field of
/// another type than expected failed the whole novel or listing.
void main() {
  test('a chapter takes numbers and text for one another', () {
    final chapter = ChapterItem.fromJson({
      'name': 'Chapter 12',
      'path': '/c12',
      'releaseTime': 1704412800000,
      'chapterNumber': '12',
      'page': 2,
    });

    expect(chapter.releaseTime, '1704412800000');
    expect(chapter.chapterNumber, 12);
    expect(chapter.page, '2');
    expect(ChapterItem.fromJson({'path': '/c', 'chapterNumber': 3.0}).name, '');
    expect(
      ChapterItem.fromJson({'path': '/c', 'chapterNumber': 3}).chapterNumber,
      3,
    );
    expect(
      ChapterItem.fromJson({'path': '/c', 'chapterNumber': 'NaN'})
          .chapterNumber,
      isNull,
    );
  });

  test('a novel takes a rating as text and genres as a list', () {
    final novel = SourceNovel.fromJson({
      'name': 'Novel',
      'path': '/n',
      'rating': '4.5',
      'genres': ['Action', 'Drama'],
      'author': 7,
    });

    expect(novel.rating, 4.5);
    expect(novel.genres, 'Action,Drama');
    expect(novel.author, '7');
    expect(SourceNovel.fromJson({'path': '/n', 'rating': 4}).rating, 4.0);
  });

  test('a listing item without a name is kept', () {
    expect(NovelItem.fromJson({'path': '/n'}).name, '');
  });

  test('a missing path is still an error, not "null"', () {
    expect(() => NovelItem.fromJson({'name': 'x'}), throwsA(isA<TypeError>()));
    expect(
      () => ChapterItem.fromJson({'name': 'x'}),
      throwsA(isA<TypeError>()),
    );
  });
}
