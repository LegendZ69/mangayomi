import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/browse/browse_screen.dart';
import 'package:mangayomi/modules/browse/providers/browse_initial_tab_provider.dart';
import 'package:mangayomi/modules/library/widgets/library_body.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

void main() {
  final en = AppLocalizationsEn();

  /// [LibraryEmptyState] at '/', with stand-ins for the places it leads to.
  /// Returns the container and what global search was opened with.
  Future<(ProviderContainer, List<Object?>)> pump(
    WidgetTester tester, {
    required String searchQuery,
    required bool hasEntries,
    ItemType itemType = ItemType.manga,
  }) async {
    final searches = <Object?>[];
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => Scaffold(
                  body: LibraryEmptyState(
                    itemType: itemType,
                    searchQuery: searchQuery,
                    hasEntries: hasEntries,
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
              GoRoute(path: '/browse', builder: (_, _) => const Text('browse')),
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
    return (container, searches);
  }

  testWidgets('a search that matches nothing hands off to global search', (
    tester,
  ) async {
    final (_, searches) = await pump(
      tester,
      searchQuery: 'frieren ',
      hasEntries: true,
      itemType: ItemType.anime,
    );
    expect(find.text(en.no_result), findsOneWidget);

    await tester.tap(find.text(en.search_all_sources));
    await tester.pumpAndSettle();

    expect(find.text('global search'), findsOneWidget);
    expect(searches.single, ('frieren', ItemType.anime));
  });

  testWidgets('a search in an empty library still offers global search', (
    tester,
  ) async {
    await pump(tester, searchQuery: 'frieren', hasEntries: false);
    expect(find.text(en.no_result), findsOneWidget);
    expect(find.text(en.search_all_sources), findsOneWidget);
    expect(find.text(en.browse), findsNothing);
  });

  testWidgets('filters alone leave a plain "No result"', (tester) async {
    await pump(tester, searchQuery: '', hasEntries: true);
    expect(find.text(en.no_result), findsOneWidget);
    expect(find.byType(ShioriButton), findsNothing);
    expect(find.text(en.search_all_sources), findsNothing);
  });

  testWidgets('blank search text is not a query to hand off', (tester) async {
    await pump(tester, searchQuery: '   ', hasEntries: true);
    expect(find.text(en.no_result), findsOneWidget);
    expect(find.text(en.search_all_sources), findsNothing);
  });

  testWidgets('an empty library leads to the sources of its media', (
    tester,
  ) async {
    final (container, searches) = await pump(
      tester,
      searchQuery: '',
      hasEntries: false,
      itemType: ItemType.novel,
    );
    expect(find.text(en.empty_library), findsOneWidget);

    await tester.tap(find.text(en.browse));
    await tester.pumpAndSettle();

    expect(find.text('browse'), findsOneWidget);
    expect(
      container.read(browseInitialTabProvider),
      const BrowseTab(ItemType.novel, BrowseTabKind.sources),
    );
    expect(searches, isEmpty);
  });
}
