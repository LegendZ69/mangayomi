import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/mass_migration/models/mass_migration_models.dart';

/// Multi-language extensions install one source per language under the same
/// name: each must be its own migration group.
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400: step out of it for the
    // one download of the Isar core.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('mass_migration_models');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema, SourceSchema],
      directory: directory.path,
      name: 'groups_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Manga favourite(String name, {required int sourceId, required String lang}) =>
      Manga(
        source: 'MangaDex',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: '',
        lang: lang,
        link: '/$name',
        name: name,
        status: Status.unknown,
        description: '',
        sourceId: sourceId,
        favorite: true,
      );

  test('same-name sources in different languages are separate groups', () {
    final en = Source(name: 'MangaDex', lang: 'en')
      ..id = 1
      ..itemType = ItemType.manga
      ..isAdded = true
      ..sourceCode = 'code';
    final fr = Source(name: 'MangaDex', lang: 'fr')
      ..id = 2
      ..itemType = ItemType.manga
      ..isAdded = true
      ..sourceCode = 'code';
    isar.writeTxnSync(() => isar.sources.putAllSync([en, fr]));

    // "Aa" sorts first and is French: the old grouping labelled everything fr.
    final groups = buildMassMigrationSourceGroups(
      itemType: ItemType.manga,
      selectedMangas: [
        favourite('Berserk', sourceId: 1, lang: 'en'),
        favourite('Aa', sourceId: 2, lang: 'fr'),
        favourite('Claymore', sourceId: 1, lang: 'en'),
      ],
    );

    expect(
      groups.map(
        (g) => (
          g.sourceId,
          g.lang,
          g.source?.id,
          g.items.map((m) => m.name).join(','),
        ),
      ),
      [(1, 'en', 1, 'Berserk,Claymore'), (2, 'fr', 2, 'Aa')],
    );

    // Moving the English series may still target the French source.
    final destinations = buildMassMigrationDestinationSources(
      sourceGroup: groups.first,
      showNSFW: true,
    );
    expect(destinations.map((s) => s.id), [2]);
  });
}
