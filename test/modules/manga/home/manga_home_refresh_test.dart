import 'dart:async';
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/core/navigation/app_navigator.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/library/providers/file_scanner.dart';
import 'package:mangayomi/modules/main_view/app_shortcuts.dart';
import 'package:mangayomi/modules/manga/home/manga_home_screen.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/get_popular.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shiori/shiori.dart';

import '../../library/local_scan_fixture.dart';

MPages _page(String name) => MPages(
  list: [MManga(name: name, link: '/$name')],
  hasNextPage: true,
);

void main() {
  setUpAll(initIsarCoreForTest);

  late Directory dir;
  late Isar db;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  group('stubbed source refresh', () {
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('mangayomi-source-page-');
      db = await StorageProvider().initDB(dir.path);
      app.isar = db;
    });

    tearDown(() async {
      await db.close(deleteFromDisk: true);
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    testWidgets('a next page that lands after a refresh is dropped', (
    tester,
  ) async {
    // The local source: its refresh reads the folders, which is stubbed,
    // and it has no extension to run for its filters.
    final source = Source(name: 'local', lang: '', itemType: ItemType.manga);
    // Page 1 as first shown, page 1 again after the refresh, and page 2,
    // each landing when the test says.
    final firstPages = [Completer<MPages?>(), Completer<MPages?>()];
    var firstPageCalls = 0;
    final nextPage = Completer<MPages?>();
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        scanLocalLibraryProvider.overrideWith((ref) async {}),
        getPopularProvider(
          source: source,
          page: 1,
        ).overrideWith((ref) => firstPages[firstPageCalls++].future),
        getPopularProvider(
          source: source,
          page: 2,
        ).overrideWith((ref) => nextPage.future),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: BotToastInit(),
          theme: buildShioriTheme(
            brightness: Brightness.light,
            colors: FlexColor.schemesList[2].light,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.desktop,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: MangaHomeScreen(source: source),
        ),
      ),
    );
    firstPages[0].complete(_page('Old first'));
    await settle(tester);
    expect(find.text('Old first'), findsWidgets);

    // The next page is asked for, and the list refreshed before it lands.
    await tester.tap(find.text('Load more'));
    await settle(tester);
    container.read(appShortcutProvider.notifier).fire(AppShortcut.refresh);
    await settle(tester);
    expect(firstPageCalls, 2);

    // The old page 2 lands first, then the new page 1.
    nextPage.complete(_page('Old second'));
    await settle(tester);
    firstPages[1].complete(_page('New first'));
    await settle(tester);

    expect(find.text('New first'), findsWidgets);
    expect(find.text('Old second'), findsNothing);
    expect(find.text('Old first'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });

  testWidgets('an entry without a name is left out of the source page', (
    tester,
  ) async {
    final source = Source(name: 'local', lang: '', itemType: ItemType.manga);
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        scanLocalLibraryProvider.overrideWith((ref) async {}),
        getPopularProvider(source: source, page: 1).overrideWith(
          (ref) async => MPages(
            list: [
              MManga(link: '/nameless'),
              MManga(name: 'Named', link: '/named'),
            ],
            hasNextPage: false,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: BotToastInit(),
          theme: buildShioriTheme(
            brightness: Brightness.light,
            colors: FlexColor.schemesList[2].light,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.desktop,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: MangaHomeScreen(source: source),
        ),
      ),
    );
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Named'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });
  });

  testWidgets(
    'rescanning Local source prunes deleted browse-only manga and refreshes '
    'after Details -> Remove for deleted library favorites',
    (tester) async {
      late LocalScanFixture scan;
      await tester.runAsync(() async {
        scan = await LocalScanFixture.open(fullDatabase: true);
        await scan.file('Kept/Chapter 1/001.png', png);
        await scan.file('GoneBrowse/Chapter 1/001.png', png);
        await scan.file('GoneFavorite/Chapter 1/001.png', png);
        await scan.run();
        final fav = scan.manga('local/GoneFavorite');
        app.isar.writeTxnSync(() => app.isar.mangas.putSync(fav..favorite = true));
      });
      final source = Source(name: 'local', lang: '', itemType: ItemType.manga);
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scan.container,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            builder: BotToastInit(),
            navigatorObservers: [BotToastNavigatorObserver()],
            theme: buildShioriTheme(
              brightness: Brightness.light,
              colors: FlexColor.schemesList[2].light,
              tintSurfaces: false,
              blendLevel: 10,
              density: ShioriDensity.desktop,
            ),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: MangaHomeScreen(source: source),
          ),
        ),
      );
      await settle(tester);

      expect(find.text('Kept'), findsWidgets);
      expect(find.text('GoneBrowse'), findsWidgets);
      expect(find.text('GoneFavorite'), findsWidgets);

      // Delete both on disk, then tap the Local source Rescan button.
      await tester.runAsync(() async {
        await Directory(
          p.join(scan.localPath, 'GoneBrowse'),
        ).delete(recursive: true);
        await Directory(
          p.join(scan.localPath, 'GoneFavorite'),
        ).delete(recursive: true);
      });

      await tester.tap(find.byTooltip('Rescan all local folders now'));
      for (var i = 0; i < 40 && find.text('GoneBrowse').evaluate().isNotEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      await settle(tester);

      // Browse-only deleted manga is gone immediately; favorite stays until
      // confirmed in Details -> Remove.
      expect(find.text('Kept'), findsWidgets);
      expect(find.text('GoneBrowse'), findsNothing);
      expect(find.text('GoneFavorite'), findsWidgets);
      expect(find.text('Details'), findsOneWidget);

      // Remove the deleted favorite via Details -> Remove -> confirm.
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ShioriButton, 'Remove'));
      for (
        var i = 0;
        i < 40 && app.isar.mangas.filter().nameEqualTo('GoneFavorite').countSync() > 0;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      await tester.pumpAndSettle();

      // Close the scan report sheet and verify Local source refreshed behind it.
      navigatorKey.currentState!.pop();
      await settle(tester);

      expect(find.text('Kept'), findsWidgets);
      expect(find.text('GoneFavorite'), findsNothing);

      // Removing the last remaining local manga refreshes directly to empty.
      await tester.runAsync(
        () => mangaRepository.wipeMangas([scan.manga('local/Kept')]),
      );
      await settle(tester);

      expect(find.text('Kept'), findsNothing);
      expect(find.text('No result'), findsOneWidget);

      BotToast.cleanAll();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
      await settle(tester);
    },
  );
}
