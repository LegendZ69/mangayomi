import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/manga/detail/widgets/migrate_screen.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/search.dart';

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-migrate-screen-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('addTrackedTitleToLibrary', () {
    final source = Source(id: 7, name: 'Tracked', lang: 'en');

    setUp(() async {
      await db.writeTxn(() => db.mangas.clear());
    });

    Future<List<Manga>> rows() =>
        db.mangas.filter().sourceEqualTo('Tracked').findAll();

    // A search result rarely carries an author and some carry no genres: the
    // row was saved with nulls and its detail page failed on them.
    test('fills what the result lacks from the detail', () async {
      final id = await addTrackedTitleToLibrary(
        result: MManga(name: ' Title ', link: '/t', imageUrl: 'cover'),
        preview: MManga(
          name: 'Title',
          author: 'Author',
          genre: ['Drama'],
          status: Status.completed,
        ),
        source: source,
        itemType: ItemType.manga,
        categories: [3],
      );
      final manga = (await db.mangas.get(id))!;
      expect(manga.name, 'Title');
      expect(manga.author, 'Author');
      expect(manga.artist, '');
      expect(manga.description, '');
      expect(manga.genre, ['Drama']);
      expect(manga.status, Status.completed);
      expect(manga.favorite, isTrue);
      expect(manga.categories, [3]);
      expect(manga.sourceId, 7);
    });

    test('nothing is null when neither has the fields', () async {
      final id = await addTrackedTitleToLibrary(
        result: MManga(name: 'Bare', link: '/b'),
        preview: MManga(),
        source: source,
        itemType: ItemType.manga,
        categories: [],
      );
      final manga = (await db.mangas.get(id))!;
      expect(manga.author, isNotNull);
      expect(manga.artist, isNotNull);
      expect(manga.description, isNotNull);
      expect(manga.genre, isNotNull);
    });

    // Two OKs, or a title first opened from Browse, gave two rows; Browse
    // and the global search matched the older one and showed the title as
    // not in the library.
    test('reuses the row the title already has', () async {
      final browsed = Manga(
        source: 'Tracked',
        author: 'Author',
        artist: '',
        genre: const [],
        imageUrl: null,
        lang: 'en',
        link: '/t',
        name: 'Title',
        status: Status.ongoing,
        description: '',
        sourceId: 7,
      );
      await db.writeTxn(() => db.mangas.put(browsed));

      for (var i = 0; i < 2; i++) {
        final id = await addTrackedTitleToLibrary(
          result: MManga(name: 'Title', link: '/t'),
          preview: MManga(name: 'Title'),
          source: source,
          itemType: ItemType.manga,
          categories: [1],
        );
        expect(id, browsed.id);
      }
      final all = await rows();
      expect(all, hasLength(1));
      expect(all.single.favorite, isTrue);
      expect(all.single.categories, [1]);
      expect(all.single.author, 'Author');
    });
  });

  group('MigrationScreen', () {
    final queries = <String>[];

    setUp(() async {
      queries.clear();
      await db.writeTxn(() async {
        await db.sources.clear();
        await db.sources.putAll([
          Source(id: 11, name: 'Plain', lang: 'en', isAdded: true),
          Source(id: 12, name: 'Hidden', lang: 'en', isAdded: true)
            ..isNsfw = true,
        ]);
      });
    });

    Future<void> openScreen(WidgetTester tester, Manga manga) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            showNSFWStateProvider.overrideWith(_HideNsfw.new),
            onlyIncludePinnedSourceStateProvider.overrideWith(_AllSources.new),
            searchProvider.overrideWith((ref, args) async {
              queries.add(args.query);
              return MPages(list: []);
            }),
          ],
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MigrationScreen(manga: manga),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    Manga series({String? author}) => Manga(
      source: 'Old',
      author: author,
      artist: '',
      genre: const [],
      imageUrl: null,
      lang: 'en',
      link: '/old',
      name: 'Title',
      status: Status.ongoing,
      description: '',
      sourceId: null,
    );

    // Browse and the global search hide them while the setting is off.
    testWidgets('leaves hidden NSFW sources out', (tester) async {
      await openScreen(tester, series(author: 'Author'));
      expect(find.text('Plain'), findsOneWidget);
      expect(find.text('Hidden'), findsNothing);
    });

    // Restored, or added from a tracker, a series can have no author yet:
    // the screen opened on a blank page under its prefilled title.
    testWidgets('searches a series that has no author', (tester) async {
      await openScreen(tester, series());
      expect(find.text('Plain'), findsOneWidget);
      expect(queries, ['Title']);
    });

    // The blank frame between two queries fell back to the series' own
    // title, whose rows took the fetch slots and searched it again.
    testWidgets('a new query does not search the title again', (tester) async {
      await openScreen(tester, series(author: 'Author'));
      final titleSearches = queries.length;
      for (final query in ['foo', 'bar']) {
        await tester.enterText(find.byType(TextFormField), query);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        await tester.pump();
      }
      expect(queries.where((q) => q == 'Title'), hasLength(titleSearches));
      expect(queries.skip(titleSearches).toSet(), {'foo', 'bar'});
    });
  });
}

class _HideNsfw extends ShowNSFWState {
  @override
  bool build() => false;
}

class _AllSources extends OnlyIncludePinnedSourceState {
  @override
  bool build() => false;
}
