import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/delete_source.dart';

Manga _manga(int id, String? name) => Manga(
  id: id,
  source: 'src',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: 'en',
  link: '/$id',
  name: name,
  status: Status.unknown,
  description: '',
  sourceId: 1,
  favorite: true,
);

void main() {
  test('series with the same title, case and punctuation aside, cluster in '
      'library order', () {
    final clusters = findDuplicateMangaClusters([
      _manga(1, 'One Piece'),
      _manga(2, 'Naruto'),
      _manga(3, 'one-piece!'),
      _manga(4, ''),
      _manga(5, '???'),
      _manga(6, 'NARUTO'),
      _manga(7, 'Bleach'),
      _manga(8, 'OnePiece'),
    ]);

    expect(
      [for (final c in clusters) c.mangaList.map((m) => m.id).toList()],
      [
        [1, 3, 8],
        [2, 6],
      ],
    );
  });

  test('a source of thousands of series is scanned at once', () {
    // Every pair used to be compared, normalising both titles each time:
    // tens of millions of regex passes here, which froze the app.
    final library = [
      for (var i = 0; i < 20000; i++) _manga(i, 'Series ${i % 15000}'),
    ];
    final clock = Stopwatch()..start();
    final clusters = findDuplicateMangaClusters(library);
    clock.stop();

    expect(clusters, hasLength(5000));
    expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
