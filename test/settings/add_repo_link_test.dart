import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';

void main() {
  /// What Settings resolves each address to: a folder address and a .pb
  /// store are repositories, an HTML page is not.
  Future<Repo?> resolve(String url) async => switch (url) {
    'https://store.example/sources' => Repo(
      name: 'Store',
      jsonUrl: 'https://store.example/sources/index.min.json',
    ),
    'https://pb.example/repo.pb' => Repo(
      name: 'Pb',
      jsonUrl: 'https://pb.example/repo.pb',
    ),
    _ => null,
  };

  test(
    'a store Settings takes is added under the address it resolved to',
    () async {
      final toAdd = await reposToAddFromLink(
        urls: {
          ItemType.manga: ['https://store.example/sources'],
          ItemType.anime: ['https://pb.example/repo.pb'],
        },
        current: (_) => [],
        resolve: resolve,
      );

      expect(
        toAdd![ItemType.manga]!.single.jsonUrl,
        'https://store.example/sources/index.min.json',
      );
      expect(toAdd[ItemType.anime]!.single.name, 'Pb');
    },
  );

  test('one address that is not a repository adds none of them', () async {
    final toAdd = await reposToAddFromLink(
      urls: {
        ItemType.manga: [
          'https://store.example/sources',
          'https://example.com/page.html',
        ],
      },
      current: (_) => [],
      resolve: resolve,
    );

    expect(toAdd, isNull);
  });

  test('a repository already there is left out', () async {
    final toAdd = await reposToAddFromLink(
      urls: {
        ItemType.manga: ['https://store.example/sources'],
      },
      current: (_) => [
        Repo(jsonUrl: 'https://store.example/sources/index.min.json/'),
      ],
      resolve: resolve,
    );

    expect(toAdd![ItemType.manga], isNull);
  });
}
