import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/eval/model/m_pages.dart';

void main() {
  test('a page without hasNextPage is the last one', () {
    expect(MPages.fromJson({'list': []}).hasNextPage, isFalse);
    expect(
      MPages.fromJson({'list': [], 'hasNextPage': true}).hasNextPage,
      isTrue,
    );
  });

  test('a numeric dateUpload is kept as its digits', () {
    final chapter = MChapter.fromJson({
      'name': 'c',
      'url': '/c',
      'dateUpload': 1700000000000,
    });
    expect(chapter.dateUpload, '1700000000000');
  });
}
