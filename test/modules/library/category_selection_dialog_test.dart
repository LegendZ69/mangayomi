import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/widgets/category_selection_dialog.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_filter_list_tile_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

Manga _manga(String name, List<int> categories) => Manga(
  source: 'src',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: 'en',
  link: '/$name',
  name: name,
  status: Status.unknown,
  description: '',
  sourceId: 1,
  favorite: true,
  categories: categories,
);

void main() {
  group('applyCategoryToggles', () {
    test('a ticked category is added to each entry, the others kept', () {
      expect(applyCategoryToggles([1], {3: true}), [1, 3]);
      expect(applyCategoryToggles([2], {3: true}), [2, 3]);
      expect(applyCategoryToggles(null, {3: true}), [3]);
      // Already in it: not twice.
      expect(applyCategoryToggles([3], {3: true}), [3]);
    });

    test('an unticked category is removed, a hidden one kept', () {
      expect(applyCategoryToggles([1, 9], {1: false}), [9]);
      expect(applyCategoryToggles([2, 9], {1: false}), [2, 9]);
      // Duplicates left by an earlier version go with it.
      expect(applyCategoryToggles([1, 1, 9], {1: false}), [9]);
    });

    test('nothing toggled changes nothing', () {
      expect(applyCategoryToggles([1, 9], {}), [1, 9]);
    });
  });

  group('bulk dialog', () {
    late Directory directory;

    setUpAll(() async {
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
      directory = Directory.systemTemp.createTempSync('category_dialog');
      isar = await Isar.open(
        [MangaSchema, ChapterSchema, CategorySchema],
        directory: directory.path,
        name: 'category_dialog_${directory.path.hashCode}',
      );
    });

    tearDown(() async {
      await isar.close(deleteFromDisk: true);
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });

    // Isar's answers arrive on real time, outside the test's fake clock.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
    }

    int tick(WidgetTester tester, String label) => tester
        .widget<ListTileChapterFilter>(
          find.widgetWithText(ListTileChapterFilter, label),
        )
        .type;

    testWidgets('writes only what was toggled, to each entry its own list', (
      tester,
    ) async {
      final cats = [
        Category(name: 'Reading', forItemType: ItemType.manga, pos: 0),
        Category(name: 'Completed', forItemType: ItemType.manga, pos: 1),
        Category(name: 'Favourites', forItemType: ItemType.manga, pos: 2),
        Category(
          name: 'Private',
          forItemType: ItemType.manga,
          pos: 3,
          hide: true,
        ),
      ];
      isar.writeTxnSync(() => isar.categorys.putAllSync(cats));
      final [reading, completed, favourites, private] = [
        for (final c in cats) c.id!,
      ];
      final a = _manga('A', [reading, private]);
      final b = _manga('B', [completed]);
      isar.writeTxnSync(() => isar.mangas.putAllSync([a, b]));

      late BuildContext hostContext;
      late WidgetRef hostRef;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildShioriTheme(
              brightness: Brightness.light,
              colors: FlexColor.schemesList[2].light,
              tintSurfaces: false,
              blendLevel: 10,
              density: ShioriDensity.phone,
            ),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) {
                hostContext = context;
                hostRef = ref;
                return const Scaffold(body: Text('library'));
              },
            ),
          ),
        ),
      );
      showCategorySelectionDialog(
        context: hostContext,
        ref: hostRef,
        itemType: ItemType.manga,
        bulkMangas: [a, b],
      );
      await settle(tester);

      // Ticked where any of the entries is.
      expect(tick(tester, 'Reading'), 1);
      expect(tick(tester, 'Completed'), 1);
      expect(tick(tester, 'Favourites'), 0);

      // One tap unticks a ticked category.
      await tester.tap(find.text('Reading'));
      await tester.pump();
      expect(tick(tester, 'Reading'), 0);
      await tester.tap(find.text('Favourites'));
      await tester.pump();

      await tester.tap(find.text('OK'));
      await settle(tester);

      // A is out of Reading and keeps its hidden category; neither picked
      // up the other's.
      expect(isar.mangas.getSync(a.id!)!.categories, [private, favourites]);
      expect(isar.mangas.getSync(b.id!)!.categories, [completed, favourites]);
    });
  });
}
