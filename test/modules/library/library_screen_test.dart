import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/library_screen.dart';
import 'package:mangayomi/modules/library/providers/add_torrent.dart';
import 'package:mangayomi/modules/library/widgets/library_app_bar.dart';
import 'package:mangayomi/modules/library/widgets/library_body.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/widgets/entry_badge_chip.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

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
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mangayomi-library-screen-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Manga manga(String name, {List<int>? categories}) => Manga(
    source: 'Demo',
    author: '',
    artist: '',
    genre: const [],
    imageUrl: null,
    lang: 'en',
    link: '/$name',
    name: name,
    status: Status.ongoing,
    description: '',
    sourceId: null,
    favorite: true,
    categories: categories,
  );

  Category category(String name, int pos, {bool hide = false}) =>
      Category(name: name, forItemType: ItemType.manga, pos: pos, hide: hide);

  // Writes are made on real time and waited for: a write queued from the
  // test's fake-async zone would be stranded there.
  Future<void> write(WidgetTester tester, Future<void> Function() body) =>
      tester.runAsync(() => db.writeTxn(body));

  Future<void> useCategoryTabs(WidgetTester tester, {bool counts = false}) =>
      write(tester, () async {
        final s = (await db.settings.get(227))!
          ..libraryShowCategoryTabs = true
          ..libraryShowNumbersOfItems = counts;
        await db.settings.put(s);
      });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  // Unmounting leaves cache timers behind, and Isar results still on their
  // way into the fake-async zone would keep the database from closing.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 6));
    await settle(tester);
  }

  Future<ProviderContainer> pumpLibrary(
    WidgetTester tester, {
    LibrarySearch? search,
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: overrides,
      // As in main.dart: a provider that failed is not run again behind the
      // reader's back.
      retry: (_, _) => null,
    );
    addTearDown(container.dispose);
    // Even when the test fails: the database cannot close before.
    addTearDown(() => unmount(tester));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) =>
                    LibraryScreen(itemType: ItemType.manga, search: search),
              ),
            ],
          ),
          builder: BotToastInit(),
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await settle(tester);
    return container;
  }

  group('every category hidden', () {
    testWidgets('lists only what has no category, under the app bar', (
      tester,
    ) async {
      final hidden = category('Private', 0, hide: true);
      await write(tester, () => db.categorys.put(hidden));
      await write(
        tester,
        () => db.mangas.putAll([
          manga('Loose'),
          manga('Kept private', categories: [hidden.id!]),
        ]),
      );
      await useCategoryTabs(tester);
      await pumpLibrary(tester);

      expect(find.byType(LibraryAppBar), findsOneWidget);
      expect(find.text('Loose'), findsOneWidget);
      // A hidden category hides its entries.
      expect(find.text('Kept private'), findsNothing);
    });

    testWidgets('offers only Update library, as there is no tab to name', (
      tester,
    ) async {
      final hidden = category('Private', 0, hide: true);
      await write(tester, () => db.categorys.put(hidden));
      await write(tester, () => db.mangas.put(manga('Loose')));
      await useCategoryTabs(tester);
      await pumpLibrary(tester);

      final bar = tester.widget<LibraryAppBar>(find.byType(LibraryAppBar));
      expect(bar.categoryName, isNull);
    });

    testWidgets('keeps the app bar when nothing is left to list', (
      tester,
    ) async {
      final hidden = category('Private', 0, hide: true);
      await write(tester, () => db.categorys.put(hidden));
      await write(
        tester,
        () => db.mangas.put(manga('Kept private', categories: [hidden.id!])),
      );
      await useCategoryTabs(tester);
      await pumpLibrary(tester);

      expect(find.byType(LibraryAppBar), findsOneWidget);
      expect(find.text('Kept private'), findsNothing);
    });
  });

  group('category tabs', () {
    late List<Category> categories;

    Future<void> seedThree(WidgetTester tester) async {
      categories = [
        category('One', 0),
        category('Two', 1),
        category('Three', 2),
      ];
      await write(tester, () => db.categorys.putAll(categories));
      await write(
        tester,
        () => db.mangas.putAll([
          for (final c in categories)
            manga('In ${c.name}', categories: [c.id!]),
        ]),
      );
      await useCategoryTabs(tester);
    }

    Future<void> openTab(WidgetTester tester, String name) async {
      await tester.tap(find.text(name));
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    }

    // Past the pause after a tab change, and its write waited for on real
    // time: left to the unmount, it would be stranded in the fake-async zone
    // and hold up the next test's writes.
    Future<void> letTheSaveLand(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 3));
      await tester.runAsync(() => settingsRepository.transaction(() {}));
      await settle(tester);
    }

    testWidgets('the menu names the tab in view', (tester) async {
      await seedThree(tester);
      await pumpLibrary(tester);
      LibraryAppBar bar() =>
          tester.widget<LibraryAppBar>(find.byType(LibraryAppBar));
      expect(bar().categoryName, 'One');

      await openTab(tester, 'Two');
      expect(bar().categoryName, 'Two');
      await letTheSaveLand(tester);
    });

    testWidgets('one category and nothing else has no tab to name', (
      tester,
    ) async {
      final only = category('Only', 0);
      await write(tester, () => db.categorys.put(only));
      await write(
        tester,
        () => db.mangas.put(manga('Filed', categories: [only.id!])),
      );
      await useCategoryTabs(tester);
      await pumpLibrary(tester);

      expect(find.text('Filed'), findsOneWidget);
      final bar = tester.widget<LibraryAppBar>(find.byType(LibraryAppBar));
      expect(bar.categoryName, isNull);
    });

    testWidgets('stay on the selected category when the tabs are reordered', (
      tester,
    ) async {
      await seedThree(tester);
      await pumpLibrary(tester);
      await openTab(tester, 'Two');
      expect(find.text('In Two'), findsOneWidget);

      // Three moved before Two: same number of tabs, another order.
      await write(
        tester,
        () => db.categorys.putAll([
          categories[1]..pos = 2,
          categories[2]..pos = 1,
        ]),
      );
      await settle(tester);

      expect(find.text('In Two'), findsOneWidget);
      expect(find.text('In Three'), findsNothing);
      await letTheSaveLand(tester);
    });

    testWidgets('the selected category is saved shortly after a change', (
      tester,
    ) async {
      await seedThree(tester);
      await pumpLibrary(tester);
      await openTab(tester, 'Two');

      // Not on every swipe, but without waiting for the app to be hidden:
      // a desktop app can be quit without ever being hidden.
      int? saved() =>
          settingsRepository.currentOrNull!.libraryLastCategoryIdMangas;
      await letTheSaveLand(tester);
      expect(saved(), categories[1].id);
    });

    testWidgets('the Default count follows the search, as the others do', (
      tester,
    ) async {
      final shelf = category('Shelf', 0);
      await write(tester, () => db.categorys.put(shelf));
      await write(
        tester,
        () => db.mangas.putAll([
          manga('Alpha'),
          manga('Beta'),
          manga('Gamma'),
          manga('Alpha on the shelf', categories: [shelf.id!]),
        ]),
      );
      await useCategoryTabs(tester, counts: true);
      await pumpLibrary(tester, search: const LibrarySearch('Alpha'));

      final tabCounts = tester
          .widgetList<EntryBadgeChip>(
            find.descendant(
              of: find.byType(TabBar),
              matching: find.byType(EntryBadgeChip),
            ),
          )
          .map((chip) => chip.label)
          .toList();
      expect(tabCounts, ['1', '1']);
    });
  });

  testWidgets('starting and ending a selection keeps the grid where it was', (
    tester,
  ) async {
    await write(
      tester,
      () => db.mangas.putAll([
        for (var i = 0; i < 200; i++)
          manga('Series ${i.toString().padLeft(3, '0')}'),
      ]),
    );
    final container = await pumpLibrary(tester);

    Finder grid() => find
        .descendant(
          of: find.byType(LibraryBody),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(grid(), const Offset(0, -3000));
    await settle(tester);
    final body = tester.element(find.byType(LibraryBody));
    final offset = tester.state<ScrollableState>(grid()).position.pixels;
    expect(offset, greaterThan(0));

    for (final selecting in [true, false]) {
      container.read(isLongPressedStateProvider.notifier).update(selecting);
      await settle(tester);
      expect(tester.element(find.byType(LibraryBody)), same(body));
      expect(tester.state<ScrollableState>(grid()).position.pixels, offset);
    }
  });

  group('add torrent', () {
    tearDown(CrashReports.resetForTest);

    testWidgets('a failure is said and the dialog kept for another try', (
      tester,
    ) async {
      final urls = <String?>[];
      await pumpLibrary(
        tester,
        overrides: [
          addTorrentFromUrlOrFromFileProvider.overrideWith((ref, args) {
            urls.add(args.url);
            return Future<dynamic>.error(Exception('Torrent server is down'));
          }),
        ],
      );
      final context = tester.element(find.byType(LibraryAppBar));
      final l10n = AppLocalizations.of(context)!;
      addTorrent(context);
      await tester.pump(const Duration(seconds: 1));

      await tester.enterText(find.byType(TextField).last, ' magnet:?xt=1\n');
      await tester.pump();
      await tester.tap(find.widgetWithText(ShioriButton, l10n.add));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // The pasted link without its stray spaces.
      expect(urls, ['magnet:?xt=1']);
      expect(find.textContaining('Torrent server is down'), findsOneWidget);
      expect(find.text(l10n.add_torrent), findsOneWidget);
      expect(
        tester
            .widget<ShioriButton>(find.widgetWithText(ShioriButton, l10n.add))
            .onPressed,
        isNotNull,
      );

      // Tried again: run again, not the failure handed back.
      await tester.tap(find.widgetWithText(ShioriButton, l10n.add));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(urls, hasLength(2));

      await tester.tap(find.widgetWithText(ShioriButton, l10n.cancel));
      await tester.pump(const Duration(seconds: 1));
      // The error toasts time out.
      await tester.pump(const Duration(seconds: 7));
    });
  });
}
