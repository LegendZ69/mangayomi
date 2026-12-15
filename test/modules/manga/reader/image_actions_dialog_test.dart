import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/widgets/image_actions_dialog.dart';
import 'package:path/path.dart' as p;

void main() {
  group('readerPageFileName', () {
    const dir = '/pictures';

    test('fits the 255-byte limit on a name, page number kept', () {
      // A long series and chapter title threw "File name too long".
      for (final title in ['a' * 300, 'é' * 300, '漫画' * 200, '😀' * 100]) {
        final name = readerPageFileName(title, 'Vol. 3 Chapter 25', 12);
        // Room for the extension.
        expect(utf8.encode(name).length, lessThanOrEqualTo(200));
        expect(name, endsWith(' - 12'));
        // A cut through a code point would not survive the round trip.
        expect(utf8.decode(utf8.encode(name)), name);
      }
    });

    test('keeps the chapters of a series not in ASCII apart', () {
      // Every such character became `_`, and the second save replaced the
      // first.
      expect(
        readerPageFileName('葬送のフリーレン', '第一話', 3),
        isNot(readerPageFileName('葬送のフリーレン', '第二話', 3)),
      );
      expect(readerPageFileName('葬送のフリーレン', '第一話', 3), '葬送のフリーレン 第一話 - 3');
    });

    test('keeps separators and line breaks out of the name', () {
      final name = readerPageFileName('Fate/stay night', 'Ch: 1\n?', 0);
      expect(name, isNot(matches(RegExp(r'[\\/:*?"<>|\n]'))));
      expect(p.dirname(p.join(dir, name)), dir);
    });
  });
}
