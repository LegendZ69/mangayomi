import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/services/local_source_page.dart';

Manga _manga(int n) => Manga(
  source: 'local',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: '',
  link: '/local/$n',
  name: 'Series $n',
  status: Status.ongoing,
  description: '',
  sourceId: null,
);

/// The source home asks for the next page while one is said to exist, so the
/// last page has to say it is the last.
void main() {
  Future<List<Manga>> Function(int, int) library(int size) =>
      (offset, limit) async => [
        for (var i = offset; i < size && i < offset + limit; i++) _manga(i),
      ];

  test('a short page is the last one', () async {
    final page = await localSourcePage(library(30), 1);

    expect(page.list, hasLength(30));
    expect(page.hasNextPage, isFalse);
  });

  test('a full page may have another after it', () async {
    final first = await localSourcePage(library(80), 1);
    final second = await localSourcePage(library(80), 2);

    expect(first.list, hasLength(50));
    expect(first.hasNextPage, isTrue);
    expect(second.list.first.name, 'Series 50');
    expect(second.hasNextPage, isFalse);
  });

  test('an empty page past the end is the last one', () async {
    final page = await localSourcePage(library(50), 2);

    expect(page.list, isEmpty);
    expect(page.hasNextPage, isFalse);
  });
}
