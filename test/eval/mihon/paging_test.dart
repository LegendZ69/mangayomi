import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';

import 'fixture_service.dart';

/// Popular and Latest posted `page + 1`. Every caller already counts pages
/// from 1 and the server hands the number to the extension unchanged, so the
/// first page of both listings was never shown. Search had the same mistake
/// and was fixed on its own; these two were left behind.
void main() {
  const emptyPage = {'mangas': [], 'animes': [], 'hasNextPage': false};

  for (final itemType in [ItemType.manga, ItemType.anime]) {
    final name = itemType == ItemType.anime ? 'Anime' : 'Manga';

    test('popular $name asks the server for the page it was asked', () async {
      final service = FixtureMihonService((_) => emptyPage, itemType: itemType);
      addTearDown(service.client.close);

      await service.getPopular(1);
      await service.getPopular(2);

      expect(service.requests.map((r) => r['method']), [
        'getPopular$name',
        'getPopular$name',
      ]);
      expect(service.requests.map((r) => r['page']), [1, 2]);
    });

    test('latest $name asks the server for the page it was asked', () async {
      final service = FixtureMihonService((_) => emptyPage, itemType: itemType);
      addTearDown(service.client.close);

      await service.getLatestUpdates(1);
      await service.getLatestUpdates(2);

      expect(service.requests.map((r) => r['method']), [
        'getLatest$name',
        'getLatest$name',
      ]);
      expect(service.requests.map((r) => r['page']), [1, 2]);
    });
  }

  test('search keeps asking for the page it was asked', () async {
    final service = FixtureMihonService((_) => emptyPage);
    addTearDown(service.client.close);

    await service.search('query', 1, []);
    await service.search('query', 3, []);

    expect(service.requests.map((r) => r['page']), [1, 3]);
  });
}
