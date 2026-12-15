import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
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
import 'package:mangayomi/modules/main_view/app_shortcuts.dart';
import 'package:mangayomi/modules/manga/home/manga_home_screen.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/get_popular.dart';
import 'package:material_ui/material_ui.dart';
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

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mangayomi-source-pages-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  // The local source: it has no extension to run for its filters.
  final source = Source(name: 'local', lang: '', itemType: ItemType.manga);

  Future<ProviderContainer> pumpSourcePage(
    WidgetTester tester, {
    required Future<MPages?> Function() nextPage,
    MangaHomeScreen? screen,
  }) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        getPopularProvider(
          source: source,
          page: 1,
        ).overrideWith((ref) async => _page('First')),
        getPopularProvider(
          source: source,
          page: 2,
        ).overrideWith((ref) => nextPage()),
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
          home: screen ?? MangaHomeScreen(source: source),
        ),
      ),
    );
    await settle(tester);
    return container;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    // The error toast's own timer.
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);
  }

  testWidgets('a next page that fails gives "Load more" back for a retry', (
    tester,
  ) async {
    var calls = 0;
    final container = await pumpSourcePage(
      tester,
      nextPage: () async {
        calls++;
        if (calls == 1) throw const SocketException('offline');
        return _page('Second');
      },
    );
    expect(find.text('First'), findsWidgets);

    await tester.tap(find.text('Load more'));
    await settle(tester);
    expect(calls, 1);
    // Not left spinning: the button is back to ask again.
    expect(find.text('Load more'), findsOneWidget);

    container.invalidate(getPopularProvider(source: source, page: 2));
    await tester.tap(find.text('Load more'));
    await settle(tester);
    expect(calls, 2);
    expect(find.text('Second'), findsWidgets);

    await leave(tester);
  });

  testWidgets('with the search field open and empty, the next page of the '
      'list on show still loads', (tester) async {
    var calls = 0;
    final container = await pumpSourcePage(
      tester,
      nextPage: () async {
        calls++;
        return _page('Second');
      },
    );
    container.read(appShortcutProvider.notifier).fire(AppShortcut.find);
    await settle(tester);
    expect(find.text('First'), findsWidgets);

    await tester.tap(find.text('Load more'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(calls, 1);
    expect(find.text('Second'), findsWidgets);

    await leave(tester);
  });

  testWidgets('a blank query from global search opens on Popular', (
    tester,
  ) async {
    await pumpSourcePage(
      tester,
      nextPage: () async => _page('Second'),
      screen: MangaHomeScreen(source: source, query: '   '),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('First'), findsWidgets);

    await leave(tester);
  });
}
