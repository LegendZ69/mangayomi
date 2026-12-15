import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/repositories/chapter_consolidation.dart';
import 'package:path/path.dart' as p;

void main() {
  final root = p.join(p.separator, 'downloads', 'Series');
  String entry(String name) => p.join(root, name);

  Chapter chapter(int id, String name, {String scanlator = ''}) =>
      Chapter(id: id, mangaId: 1, name: name, scanlator: scanlator);

  // The download folder of a long series is indexed once by file name; each
  // chapter must still find exactly what the folder/CBZ lookup would.
  test('each chapter gets the entries named after it', () {
    final chapters = [
      chapter(1, 'Chapter 1'),
      chapter(2, 'Chapter 2', scanlator: 'Team'),
      chapter(3, 'Chapter: 3'),
      chapter(4, 'Not downloaded'),
    ];
    final entries = [
      entry('Chapter 1.cbz'),
      entry('Chapter 1'),
      entry('Team_Chapter 2'),
      entry('Chapter 2.cbz'),
      entry('Chapter  3.cbz'),
      entry('Chapter_ 3'),
      entry('Chapter 10.cbz'),
      entry('cover.jpg'),
    ];

    final stored = storedEntriesByChapter(chapters, entries);

    expect(stored[1], {entry('Chapter 1.cbz'), entry('Chapter 1')});
    expect(stored[2], {entry('Team_Chapter 2'), entry('Chapter 2.cbz')});
    expect(stored[3], {entry('Chapter  3.cbz'), entry('Chapter_ 3')});
    expect(stored[4], isEmpty);
  });

  test('the same name in two download folders gives both', () {
    final other = p.join(p.separator, 'local', 'Series', 'Chapter 1.cbz');
    final stored = storedEntriesByChapter(
      [chapter(1, 'Chapter 1')],
      [entry('Chapter 1.cbz'), other],
    );
    expect(stored[1], {entry('Chapter 1.cbz'), other});
  });
}
