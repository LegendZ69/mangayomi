import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/category_repository.dart';
import 'package:mangayomi/services/sync/sync_entity_applier.dart';

Manga _series(String name, List<int> categories) => Manga(
  source: 'Demo',
  author: null,
  artist: null,
  genre: null,
  imageUrl: null,
  lang: 'en',
  link: '/$name',
  name: name,
  status: Status.unknown,
  description: null,
  sourceId: null,
  favorite: true,
  categories: categories,
  updatedAt: 1,
);

void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('category_repository');
    isar = await Isar.open(
      [CategorySchema, MangaSchema, ChapterSchema],
      directory: directory.path,
      name: 'category_repository_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// Reading (id 1, the one removed) and Done (id 2), with a series in
  /// Reading only, one in both and one in neither.
  Future<void> seed() => isar.writeTxn(() async {
    await isar.categorys.putAll([
      Category(
        id: 1,
        clientId: 11,
        name: 'Reading',
        forItemType: ItemType.manga,
      ),
      Category(id: 2, clientId: 12, name: 'Done', forItemType: ItemType.manga),
    ]);
    await isar.mangas.putAll([
      _series('a', [1]),
      _series('b', [1, 2]),
      _series('c', [2]),
    ]);
  });

  Map<String, List<int>?> categoriesByName() => {
    for (final m in isar.mangas.where().findAllSync()) m.name!: m.categories,
  };

  // Not stamped, the series were not synced: on the other device they kept
  // the id of a category that was no longer there.
  test('removing a category takes it out of its series, stamped', () async {
    await seed();

    await categoryRepository.remove(isar.categorys.getSync(1)!);

    expect(isar.categorys.getSync(1), isNull);
    expect(categoriesByName(), {
      'a': <int>[],
      'b': [2],
      'c': [2],
    });
    final stamped = {
      for (final m in isar.mangas.where().findAllSync())
        m.name!: m.updatedAt! > 1,
    };
    expect(stamped, {'a': true, 'b': true, 'c': false});
  });

  // A series whose only category was deleted elsewhere was in no tab.
  test('a category deleted on another device leaves no series in it', () async {
    await seed();

    await const SyncEntityApplier().apply({
      'tombstones': {
        'categories': [11],
      },
    });

    expect(isar.categorys.getSync(1), isNull);
    expect(categoriesByName(), {
      'a': <int>[],
      'b': [2],
      'c': [2],
    });
  });

  test('hiding a category is stamped, so it is synced', () async {
    await seed();

    await categoryRepository.setHidden(isar.categorys.getSync(2)!, true);

    final stored = isar.categorys.getSync(2)!;
    expect(stored.hide, isTrue);
    expect(stored.updatedAt, greaterThan(0));
  });
}
