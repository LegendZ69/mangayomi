import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/isar_providers.dart';
import 'package:mangayomi/modules/library/widgets/library_app_bar.dart';
import 'package:mangayomi/modules/main_view/nav_groups.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

class _Ungrouped extends NavGroupingState {
  @override
  bool build() => false;
}

Manga librarySeries(
  int id,
  String name, {
  List<int>? categories,
  bool local = false,
}) => Manga(
  id: id,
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
  isLocalArchive: local,
);

/// [LibraryAppBar] alone, over a fixed library of [series], with no
/// database. Returns what global search was opened with.
Future<List<Object?>> pumpLibraryAppBar(
  WidgetTester tester, {
  List<Manga> series = const [],
  bool isCategory = false,
  int? categoryId,
  String? categoryName,
  bool isSearch = false,
  String text = '',
  ItemType itemType = ItemType.manga,
}) async {
  final searches = <Object?>[];
  final controller = TextEditingController(text: text);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        navGroupingProvider.overrideWith(_Ungrouped.new),
        getAllMangaStreamProvider(
          categoryId: null,
          itemType: itemType,
        ).overrideWith((ref) => Stream.value(series)),
      ],
      child: MaterialApp.router(
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => Scaffold(
                appBar: LibraryAppBar(
                  itemType: itemType,
                  isNotFiltering: true,
                  showNumbersOfItems: false,
                  numberOfItems: series.length,
                  entries: series,
                  libraryEntries: series,
                  isCategory: isCategory,
                  categoryId: categoryId,
                  categoryName: categoryName,
                  settings: Settings(),
                  isSearch: isSearch,
                  ignoreFiltersOnSearch: false,
                  textEditingController: controller,
                  onSearchToggle: () {},
                  onSearchClear: () {},
                  onIgnoreFiltersChanged: (_) {},
                  vsync: const TestVSync(),
                ),
              ),
            ),
            GoRoute(
              path: '/globalSearch',
              builder: (_, state) {
                searches.add(state.extra);
                return const Text('global search');
              },
            ),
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
  await tester.pumpAndSettle();
  return searches;
}

/// Opens the library's overflow menu.
Future<void> openLibraryMenu(WidgetTester tester) async {
  final more = MaterialLocalizations.of(
    tester.element(find.byType(LibraryAppBar)),
  ).moreButtonTooltip;
  await tester.tap(find.byTooltip(more));
  await tester.pumpAndSettle();
}
