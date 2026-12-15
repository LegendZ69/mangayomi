import 'package:flutter_test/flutter_test.dart';

import 'fixture_service.dart';

void main() {
  FixtureMihonService serviceFor({
    Object? genre,
    List<Map<String, dynamic>> chapters = const [],
  }) {
    final service = FixtureMihonService(
      (body) => body['method'] == 'getDetailsManga'
          ? {'title': 'Fixture', 'url': '/work', 'status': 1, 'genre': genre}
          : chapters,
    );
    addTearDown(service.client.close);
    return service;
  }

  group('chapter upload date', () {
    // The server fills date_upload with 0 when the extension gives none, and
    // 0 is what Mihon itself uses for "unknown". It was stored as "0" and
    // every such chapter was dated 1 January 1970.
    test(
      '0 means no date, so the chapter is dated when it was fetched',
      () async {
        final service = serviceFor(
          chapters: [
            {'name': 'Chapter 1', 'url': '/c/1', 'date_upload': 0},
            {'name': 'Chapter 2', 'url': '/c/2', 'date_upload': -1},
            {'name': 'Chapter 3', 'url': '/c/3'},
          ],
        );

        final before = DateTime.now().millisecondsSinceEpoch;
        final chapters = await service.getChapterList('/work');
        final after = DateTime.now().millisecondsSinceEpoch;

        for (final chapter in chapters) {
          final date = int.parse(chapter.dateUpload!);
          expect(date, inInclusiveRange(before, after), reason: chapter.name);
        }
        // One fetch, one date: undated chapters must not sort apart.
        expect(chapters.map((c) => c.dateUpload).toSet(), hasLength(1));
      },
    );

    test('a real date is kept as it is', () async {
      final service = serviceFor(
        chapters: [
          {'name': 'Chapter 1', 'url': '/c/1', 'date_upload': 1700000000000},
        ],
      );

      final chapters = await service.getChapterList('/work');

      expect(chapters.single.dateUpload, '1700000000000');
    });
  });

  group('genres', () {
    for (final entry in <String, (Object?, List<String>)>{
      // An extension with no genres joins nothing and sends "".
      'none': ('', []),
      'blank': ('  ', []),
      'missing': (null, []),
      'a trailing comma': ('Action, Drama, ', ['Action', 'Drama']),
      'the usual list': ('Action, Slice of Life', ['Action', 'Slice of Life']),
    }.entries) {
      test('${entry.key} gives no blank genre', () async {
        final service = serviceFor(genre: entry.value.$1);

        final manga = await service.getDetail('/work');

        expect(manga.genre, entry.value.$2);
      });
    }
  });
}
