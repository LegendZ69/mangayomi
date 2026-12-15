import 'dart:async';
import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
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
import 'package:mangayomi/modules/browse/global_search/global_search_screen.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/get_popular.dart';
import 'package:mangayomi/services/search.dart';
import 'package:mangayomi/utils/headers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

// A 1x1 PNG: a cover the card has to size itself, whatever its own shape.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    // The test binding answers every request with a 400; step out of it for
    // the one download Isar needs.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
    dir = await Directory.systemTemp.createTemp('mangayomi-global-search-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Source source(int id, {bool isActive = true}) => Source(
    id: id,
    name: 'Source $id',
    lang: 'en',
    isAdded: true,
    isActive: isActive,
    itemType: ItemType.manga,
  );

  void putSources(List<Source> sources) => db.writeTxnSync(() {
    db.sources.clearSync();
    db.sources.putAllSync(sources);
  });

  late List<String> popularCalls;
  late List<String> searchCalls;

  setUp(() {
    popularCalls = [];
    searchCalls = [];
  });

  Future<void> pump(
    WidgetTester tester, {
    String? search,
    Future<MPages?> Function(Source source)? popular,
    Future<MPages?> Function(Source source, String query)? find,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          getPopularProvider.overrideWith((ref, args) {
            popularCalls.add(args.source.name!);
            return popular?.call(args.source) ?? Future.value(MPages(list: []));
          }),
          searchProvider.overrideWith((ref, args) {
            searchCalls.add('${args.query}#${args.source.name}');
            return find?.call(args.source, args.query) ??
                Future.value(MPages(list: []));
          }),
          headersProvider.overrideWith((ref, args) => {}),
        ],
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: GlobalSearchScreen(search: search, itemType: ItemType.manga),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> submit(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextFormField), query);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a new query does not keep the old one\'s sources with no '
      'results', (tester) async {
    putSources([source(1)]);
    final pending = Completer<MPages?>();
    await pump(tester, find: (_, _) => pending.future);
    // Popular found nothing for it.
    expect(find.text('1 source with no results'), findsOneWidget);

    // Still searching: it has not found nothing yet.
    await submit(tester, 'x');
    expect(searchCalls, ['x#Source 1']);
    expect(find.text('1 source with no results'), findsNothing);
  });

  testWidgets('a new search is not preceded by throwaway requests for the '
      'previous or empty query', (tester) async {
    putSources([source(1), source(2), source(3), source(4)]);
    await pump(tester);
    expect(popularCalls, hasLength(4));

    await submit(tester, 'a');
    await submit(tester, 'b');

    expect(popularCalls, hasLength(4), reason: 'Popular re-run in between');
    expect(searchCalls.where((c) => c.startsWith('a#')), hasLength(4));
    expect(searchCalls.where((c) => c.startsWith('b#')), hasLength(4));
  });

  testWidgets('clearing a preset search shows Popular, not the preset again', (
    tester,
  ) async {
    putSources([source(1)]);
    await pump(tester, search: 'preset');
    expect(searchCalls, ['preset#Source 1']);
    expect(popularCalls, isEmpty);

    await tester.tap(find.byIcon(Symbols.clear_rounded));
    await tester.pump();
    await tester.pump();

    expect(popularCalls, ['Source 1']);
    expect(searchCalls, ['preset#Source 1']);
  });

  testWidgets('a source whose language is switched off is not searched', (
    tester,
  ) async {
    putSources([source(1, isActive: false)]);
    await pump(tester);

    expect(popularCalls, isEmpty);
    expect(
      find.text(
        'Every source you have for this is in a language that is switched off.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('entries without a name count as nothing to show', (
    tester,
  ) async {
    putSources([source(1)]);
    await pump(
      tester,
      popular: (_) async => MPages(list: [MManga(name: null, link: '/a')]),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('1 source with no results'), findsOneWidget);
  });

  group('a result card', () {
    late Manga local;

    setUp(() {
      local = Manga(
        source: 'Local',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: null,
        lang: '',
        link: '/local',
        name: 'Same Title',
        status: Status.unknown,
        description: '',
        sourceId: null,
        favorite: true,
        customCoverImage: _png,
      );
      db.writeTxnSync(() {
        db.mangas.clearSync();
        db.mangas.putSync(local);
      });
    });

    Future<void> pumpCard(WidgetTester tester) => tester.pumpWidget(
      ProviderScope(
        overrides: [headersProvider.overrideWith((ref, args) => {})],
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                height: 340,
                // New widgets each pump, as a parent rebuild makes them.
                child: MangaGlobalImageCard(
                  manga: MManga(name: 'Same Title', link: '/x'),
                  source: source(1),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
    }

    testWidgets('draws a library cover at the card\'s size', (tester) async {
      await pumpCard(tester);
      await settle(tester);

      final cover = find.byWidgetPredicate(
        (w) => w is Image && w.image is MemoryImage,
      );
      expect(cover, findsOneWidget);
      expect(tester.getSize(cover), const Size(150, 220));
    });

    testWidgets('keeps one library watcher across rebuilds', (tester) async {
      await pumpCard(tester);
      await settle(tester);
      Stream<List<Manga>>? stream() => tester
          .widget<StreamBuilder<List<Manga>>>(
            find.byType(StreamBuilder<List<Manga>>),
          )
          .stream;
      final first = stream();

      await pumpCard(tester);
      await tester.pump();

      expect(identical(stream(), first), isTrue);
    });
  });
}
