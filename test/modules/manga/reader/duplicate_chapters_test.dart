import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/manga/reader/providers/reader_controller_provider.dart';

/// "Mark duplicate chapter numbers as read": which other chapters finishing
/// one marks read.
void main() {
  var nextId = 1;
  Chapter chapter(String name, {String scanlator = '', bool read = false}) =>
      Chapter(
        id: nextId++,
        mangaId: 1,
        name: name,
        scanlator: scanlator,
        isRead: read,
      );

  List<String?> duplicates(Chapter finished, List<Chapter> all) => [
    for (final c in unreadDuplicatesOf('One Piece', finished, all))
      '${c.name} ${c.scanlator}'.trim(),
  ];

  test('the same chapter from another scanlator is a duplicate', () {
    final finished = chapter('Chapter 12', scanlator: 'A');
    final all = [finished, chapter('Chapter 12', scanlator: 'B')];
    expect(duplicates(finished, all), ['Chapter 12 B']);
  });

  test('12.1 and 12.5 are not duplicates of 12', () {
    // They share the truncated sort key, which is what marked them read.
    final finished = chapter('Chapter 12');
    final all = [finished, chapter('Chapter 12.1'), chapter('Chapter 12.5')];
    expect(duplicates(finished, all), isEmpty);
  });

  test('chapters without a number are not duplicates of each other', () {
    final finished = chapter('Prologue');
    final all = [
      finished,
      chapter('Special'),
      chapter('Epilogue'),
      chapter('Chapter 0'),
    ];
    expect(duplicates(finished, all), isEmpty);
  });

  test('a chapter already read is left alone', () {
    final finished = chapter('Chapter 3', scanlator: 'A');
    final all = [finished, chapter('Chapter 3', scanlator: 'B', read: true)];
    expect(duplicates(finished, all), isEmpty);
  });

  test('split parts and 1.1/1.10 are not duplicates of each other', () {
    final part1 = chapter('#007 階下の物音 前編');
    final part2 = chapter('#007 階下の物音 後編');
    expect(duplicates(part1, [part1, part2]), isEmpty);

    final c11 = chapter('Chapter 1.1');
    final c110 = chapter('Chapter 1.10');
    expect(duplicates(c11, [c11, c110]), isEmpty);

    // Differently-named parts from the same scanlator are never duplicates
    // even if their parsed chapter number matches.
    final subA = chapter('#007 太郎の視点');
    final subB = chapter('#007 花子の視点');
    expect(duplicates(subA, [subA, subB]), isEmpty);
  });
}
