import 'dart:async';
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/library_screen.dart';
import 'package:mangayomi/modules/library/providers/isar_providers.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/widgets/library_body.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

Manga _manga(String name, {List<int>? categories}) => Manga(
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

void main() {
  group('libraryCategoryEntriesProvider', () {
    test('hands the same list back until the library changes', () async {
      final library = StreamController<List<Manga>>();
      addTearDown(library.close);
      final container = ProviderContainer(
        overrides: [
          getAllMangaStreamProvider(
            categoryId: null,
            itemType: ItemType.manga,
          ).overrideWith((ref) => library.stream),
        ],
      );
      addTearDown(container.dispose);
      const tab = (
        itemType: ItemType.manga,
        categoryId: 1,
        withoutCategories: false,
      );
      final sub = container.listen(
        libraryCategoryEntriesProvider(tab),
        (_, _) {},
      );
      addTearDown(sub.close);

      library.add([
        _manga('In one', categories: [1])..id = 1,
        _manga('Elsewhere', categories: [2])..id = 2,
      ]);
      await Future<void>.delayed(Duration.zero);
      final first = container.read(libraryCategoryEntriesProvider(tab)).value;
      expect(first!.map((m) => m.name), ['In one']);
      // The family key of the filter and sort: a new list would run them
      // again.
      expect(
        container.read(libraryCategoryEntriesProvider(tab)).value,
        same(first),
      );

      library.add([
        _manga('In one', categories: [1])..id = 1,
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(libraryCategoryEntriesProvider(tab)).value,
        isNot(same(first)),
      );
    });
  });

  group('selection', () {
    late Directory dir;
    late Isar db;

    setUpAll(() async {
      // The test binding answers every request with a 400; step out of it
      // for the one download Isar needs.
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await Isar.initializeIsarCore(download: true);
      } finally {
        HttpOverrides.global = overrides;
      }
    });

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('mangayomi-selection-');
      db = await StorageProvider().initDB(dir.path);
      app.isar = db;
    });

    tearDown(() async {
      await db.close(deleteFromDisk: true);
      if (await dir.exists()) await dir.delete(recursive: true);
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

    /// The library searched for "Alpha" among three series, with
    /// [selected] selected.
    Future<(ProviderContainer, Map<String, int>)> pumpSearched(
      WidgetTester tester, {
      required List<String> selected,
      List<String> downloaded = const [],
    }) async {
      final entries = [_manga('Alpha'), _manga('Beta'), _manga('Gamma')];
      await tester.runAsync(() => db.writeTxn(() => db.mangas.putAll(entries)));
      // One finished download for each series named in [downloaded].
      for (final manga in entries.where((m) => downloaded.contains(m.name))) {
        await tester.runAsync(
          () => db.writeTxn(() async {
            final chapter = Chapter(mangaId: manga.id, name: 'Chapter 1')
              ..manga.value = manga;
            await db.chapters.put(chapter);
            await chapter.manga.save();
            await db.downloads.put(
              Download(
                id: chapter.id,
                succeeded: 1,
                failed: 0,
                total: 1,
                isDownload: true,
                isStartDownload: true,
              ),
            );
          }),
        );
      }
      final ids = {for (final m in entries) m.name!: m.id!};
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(retry: (_, _) => null);
      addTearDown(container.dispose);
      addTearDown(() => unmount(tester));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: GoRouter(
              routes: [
                GoRoute(
                  path: '/',
                  builder: (_, _) => const LibraryScreen(
                    itemType: ItemType.manga,
                    search: LibrarySearch('Alpha'),
                  ),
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
      for (final name in selected) {
        container
            .read(mangasListStateProvider.notifier)
            .selectAll(entries.firstWhere((m) => m.name == name));
      }
      container.read(isLongPressedStateProvider.notifier).update(true);
      await settle(tester);
      return (container, ids);
    }

    testWidgets('Select all picks what the search shows, nothing hidden', (
      tester,
    ) async {
      final (container, ids) = await pumpSearched(tester, selected: ['Alpha']);
      expect(find.text('Beta'), findsNothing);

      await tester.tap(find.byTooltip('Select all'));
      await settle(tester);

      expect(container.read(mangasListStateProvider), {ids['Alpha']});
    });

    testWidgets('Invert toggles what is shown and ends an empty selection', (
      tester,
    ) async {
      final (container, ids) = await pumpSearched(
        tester,
        // Beta was selected before the search hid it.
        selected: ['Alpha', 'Beta'],
      );
      final l10n = AppLocalizations.of(tester.element(find.text('Alpha')))!;

      await tester.tap(find.byTooltip(l10n.invert_selection));
      await settle(tester);
      // Gamma, hidden, is not picked up; Beta, hidden, stays as it was.
      expect(container.read(mangasListStateProvider), {ids['Beta']});
      expect(container.read(isLongPressedStateProvider), isTrue);

      container.read(mangasListStateProvider.notifier).clear();
      container
          .read(mangasListStateProvider.notifier)
          .selectAll(_manga('Alpha')..id = ids['Alpha']);
      await settle(tester);
      await tester.tap(find.byTooltip(l10n.invert_selection));
      await settle(tester);
      expect(container.read(mangasListStateProvider), isEmpty);
      expect(container.read(isLongPressedStateProvider), isFalse);
    });

    // The test host is a desktop, where the file manager button is offered.
    final reveal = find.byIcon(Symbols.folder_open_rounded);

    testWidgets('no file manager button for a series with nothing on disk', (
      tester,
    ) async {
      await pumpSearched(tester, selected: ['Alpha']);
      expect(find.byTooltip('Select all'), findsOneWidget);
      // A remote series that was never downloaded has no folder to show.
      expect(reveal, findsNothing);
    });

    testWidgets('a series with a downloaded chapter can be shown', (
      tester,
    ) async {
      await pumpSearched(tester, selected: ['Alpha'], downloaded: ['Alpha']);
      expect(reveal, findsOneWidget);
    });

    testWidgets('nor for two series, even downloaded', (tester) async {
      await pumpSearched(
        tester,
        selected: ['Alpha', 'Beta'],
        downloaded: ['Alpha', 'Beta'],
      );
      expect(find.byTooltip('Select all'), findsOneWidget);
      expect(reveal, findsNothing);
    });
  });
}
