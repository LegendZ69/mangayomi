import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/modules/mass_migration/models/mass_migration_models.dart';
import 'package:mangayomi/modules/mass_migration/services/mass_migration_service.dart';
import 'package:mangayomi/services/get_detail.dart';
import 'package:mangayomi/services/search.dart';
import 'package:material_ui/material_ui.dart';

/// Many sources answer a search with no hits with their popular list: the
/// best of those is offered, but not ticked for migration.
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

  // The queries also come from the item's tracks: there are none.
  setUp(() async {
    directory = Directory.systemTemp.createTempSync('resolve_migration_item');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema, TrackSchema],
      directory: directory.path,
      name: 'resolve_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  final destination = Source(name: 'Online', lang: 'en')
    ..id = 7
    ..itemType = ItemType.manga;

  final berserk = Manga(
    source: 'Old',
    author: '',
    artist: '',
    genre: const [],
    imageUrl: '',
    lang: 'en',
    link: '/old/berserk',
    name: 'Berserk',
    status: Status.unknown,
    description: '',
    sourceId: 3,
  );

  Future<MassMigrationResolvedItem> resolve(
    WidgetTester tester, {
    required MManga candidate,
    required List<MChapter> chapters,
  }) async {
    late WidgetRef hostRef;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          searchProvider(
            source: destination,
            query: 'Berserk',
            page: 1,
            filterList: const [],
          ).overrideWith(
            (ref) async => MPages(list: [candidate], hasNextPage: false),
          ),
          getDetailProvider(
            url: candidate.link!,
            source: destination,
          ).overrideWith(
            (ref) async => MManga(
              name: candidate.name,
              link: candidate.link,
              chapters: chapters,
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            hostRef = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return (await tester.runAsync(
      () => resolveMassMigrationItem(
        ref: hostRef,
        manga: berserk,
        destinationSource: destination,
      ),
    ))!;
  }

  final oneChapter = [MChapter(name: 'Chapter 1', url: '/1')];

  testWidgets('a candidate with the title is ticked', (tester) async {
    final item = await resolve(
      tester,
      candidate: MManga(name: 'Berserk', link: '/berserk'),
      chapters: oneChapter,
    );
    expect(item.selectedCandidate?.link, '/berserk');
    expect(item.shouldMigrate, isTrue);
  });

  testWidgets('a candidate sharing nothing with the title is not ticked', (
    tester,
  ) async {
    final item = await resolve(
      tester,
      candidate: MManga(name: 'Solo Leveling', link: '/solo'),
      chapters: oneChapter,
    );
    expect(item.selectedCandidate?.link, '/solo');
    expect(item.shouldMigrate, isFalse);
  });

  testWidgets('a candidate without chapters is not ticked', (tester) async {
    final item = await resolve(
      tester,
      candidate: MManga(name: 'Berserk', link: '/berserk'),
      chapters: const [],
    );
    expect(item.shouldMigrate, isFalse);
  });
}
