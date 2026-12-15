import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/browse_screen.dart';
import 'package:mangayomi/modules/browse/extension/extension_screen.dart';
import 'package:mangayomi/modules/browse/sources/sources_screen.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:shiori/shiori.dart';

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-browse-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
    await db.writeTxn(
      () => db.sources.put(
        Source(
          id: 1,
          name: 'Demo',
          lang: 'en',
          isAdded: true,
          isActive: true,
          itemType: ItemType.manga,
        ),
      ),
    );
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test(
    'the extension update badge counts only updates the page lists',
    () async {
      Source outdated(int id, {bool nsfw = false, Repo? repo}) => Source(
        id: id,
        name: 'Novel $id',
        lang: 'en',
        isAdded: true,
        isActive: true,
        isNsfw: nsfw,
        repo: repo,
        version: '1.0.0',
        versionLast: '1.0.1',
        itemType: ItemType.novel,
      );
      final settings = db.settings.getSync(227)!;
      final repos = settings.novelExtensionsRepo;
      settings.novelExtensionsRepo = [
        Repo(
          name: 'Hidden',
          jsonUrl: 'https://example.org/index.json',
          hidden: true,
        ),
      ];
      await db.writeTxn(() async {
        await db.settings.put(settings);
        await db.sources.putAll([
          outdated(10),
          outdated(11, nsfw: true),
          // The source keeps the copy it was installed from, still visible;
          // the settings say the repository is hidden now.
          outdated(
            12,
            repo: Repo(
              name: 'Hidden',
              jsonUrl: 'https://example.org/index.json',
            ),
          ),
        ]);
      });
      addTearDown(
        () => db.writeTxn(() async {
          await db.sources.deleteAll([10, 11, 12]);
          await db.settings.put(settings..novelExtensionsRepo = repos);
        }),
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // Listened to, as the badge does: a provider nobody listens to is
      // paused and its stream never delivers.
      final count = container.listen(
        extensionUpdateCountProvider(ItemType.novel).future,
        (_, _) {},
      );

      // NSFW is off by default: only the plain one has a row to update.
      expect(await count.read(), 1);
    },
  );

  // Browsing needs no storage permission. On Android 11+ asking for it opens
  // the system's all-files screen, which a tab listener did on every tab
  // change (#740). The plugin cannot be reached from a host test, so the
  // source is checked instead.
  test('Browse never asks for the storage permission', () {
    final offenders = [
      for (final file in Directory(
        'lib/modules/browse',
      ).listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            file.readAsStringSync().contains('requestPermission('))
          file.path,
    ];
    expect(offenders, isEmpty);
  });

  testWidgets('a swipe moves from the sources to the extensions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => const BrowseScreen()),
            ],
          ),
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
    final l10n = AppLocalizations.of(
      tester.element(find.byType(BrowseScreen)),
    )!;

    // Global Search is the app bar's icon; the field that repeated it is
    // gone.
    expect(find.byTooltip(l10n.global_search), findsOneWidget);
    expect(find.byType(SourcesScreen), findsOneWidget);

    await tester.fling(find.byType(SourcesScreen), const Offset(-300, 0), 1000);
    await settle(tester);

    expect(find.byType(ExtensionScreen), findsOneWidget);
    expect(find.byType(SourcesScreen), findsNothing);
  });

  testWidgets('updates media segments live when types are hidden in settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => const BrowseScreen()),
            ],
          ),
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

    final container = ProviderScope.containerOf(
      tester.element(find.byType(BrowseScreen)),
    );

    var segmented = tester.widget<ShioriSegmentedControl<ItemType>>(
      find.byType(ShioriSegmentedControl<ItemType>),
    );
    expect(segmented.segments.map((s) => s.value).toList(), [
      ItemType.manga,
      ItemType.anime,
      ItemType.novel,
    ]);

    // Disable Manga while BrowseScreen stays mounted.
    container.read(hideItemsStateProvider.notifier).set(['/MangaLibrary']);
    await settle(tester);

    segmented = tester.widget<ShioriSegmentedControl<ItemType>>(
      find.byType(ShioriSegmentedControl<ItemType>),
    );
    expect(segmented.segments.map((s) => s.value).toList(), [
      ItemType.anime,
      ItemType.novel,
    ]);
    expect(segmented.selected, ItemType.anime);

    // Disable Novel as well -> only Anime remains, media switch hides.
    container.read(hideItemsStateProvider.notifier).set([
      '/MangaLibrary',
      '/NovelLibrary',
    ]);
    await settle(tester);

    expect(find.byType(ShioriSegmentedControl<ItemType>), findsNothing);

    // Re-enable all types -> media switch returns with all 3 types.
    container.read(hideItemsStateProvider.notifier).set([]);
    await settle(tester);

    segmented = tester.widget<ShioriSegmentedControl<ItemType>>(
      find.byType(ShioriSegmentedControl<ItemType>),
    );
    expect(segmented.segments.map((s) => s.value).toList(), [
      ItemType.manga,
      ItemType.anime,
      ItemType.novel,
    ]);
  });
  testWidgets('keeps the Extensions page under the Extensions tab when a '
      'media type before it is hidden', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => const BrowseScreen()),
            ],
          ),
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
    final l10n = AppLocalizations.of(
      tester.element(find.byType(BrowseScreen)),
    )!;
    final container = ProviderScope.containerOf(
      tester.element(find.byType(BrowseScreen)),
    );

    await tester.tap(find.text(l10n.anime));
    await settle(tester);
    await tester.tap(find.text(l10n.extensions));
    await settle(tester);
    expect(find.byType(ExtensionScreen), findsOneWidget);

    // Anime moves from the second media to the first, and its pages with it.
    container.read(hideItemsStateProvider.notifier).set(['/MangaLibrary']);
    await settle(tester);

    expect(find.byType(ExtensionScreen), findsOneWidget);
    expect(find.byType(SourcesScreen), findsNothing);

    // The setting is stored in the shared database: show Manga again.
    container.read(hideItemsStateProvider.notifier).set([]);
    await settle(tester);
  });
}
