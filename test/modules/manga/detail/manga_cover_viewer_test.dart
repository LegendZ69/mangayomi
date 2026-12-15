import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/manga/detail/widgets/manga_cover_viewer.dart';
import 'package:path/path.dart' as p;

void main() {
  group('coverFileName', () {
    const dir = '/pictures';

    // The title went into the path as it was: a slash named a missing folder,
    // a colon or question mark is refused on Windows, and the save threw.
    test('keeps separators and reserved characters out of the name', () {
      for (final title in ['Fate/stay night', r'A\B', 'Re:Zero?', 'a*b"<c>|']) {
        final name = coverFileName(title);
        expect(name, isNot(matches(RegExp(r'[\\/:*?"<>|]'))), reason: title);
        expect(p.dirname(p.join(dir, name)), dir, reason: title);
      }
      expect(coverFileName('Fate/stay night'), 'Fate_stay night.png');
    });

    test('stays inside the folder', () {
      for (final title in ['../../x', '..', '.', '  ', '', null]) {
        final path = p.normalize(p.join(dir, coverFileName(title)));
        expect(p.isWithin(dir, path), isTrue, reason: '$title -> $path');
        expect(p.basename(path), isNot('.png'), reason: '$title');
      }
      expect(coverFileName(null), 'cover.png');
      expect(coverFileName('..'), 'cover.png');
    });

    test('fits the 255-byte limit on a name', () {
      for (final title in ['a' * 300, 'é' * 300, '漫画' * 200, '😀' * 100]) {
        final name = coverFileName(title);
        expect(utf8.encode(name).length, lessThanOrEqualTo(255));
        expect(name, endsWith('.png'));
        // A cut through a code point would not survive the round trip.
        expect(utf8.decode(utf8.encode(name)), name);
      }
    });
  });

  group('applyTrackerCover', () {
    Manga manga() => Manga(
      source: 'Demo',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: 'https://example.org/source.jpg',
      lang: 'en',
      link: '/series',
      name: 'Series',
      status: Status.ongoing,
      description: '',
      sourceId: null,
      customCoverImage: [1, 2, 3],
      customCoverFromTracker: 'https://example.org/old.jpg',
    );

    // Trackers report a missing poster as ''. Stored, it replaced the cover
    // with nothing, and the custom image was dropped with it.
    test('an entry without a cover leaves the series as it was', () {
      for (final url in [null, '', '  ']) {
        final m = manga();
        expect(applyTrackerCover(m, url), isFalse);
        expect(m.customCoverImage, [1, 2, 3]);
        expect(m.customCoverFromTracker, 'https://example.org/old.jpg');
      }
    });

    test('an entry with a cover replaces the custom one', () {
      final m = manga();
      expect(applyTrackerCover(m, 'https://example.org/new.jpg'), isTrue);
      expect(m.customCoverImage, isNull);
      expect(m.customCoverFromTracker, 'https://example.org/new.jpg');
    });
  });
}
