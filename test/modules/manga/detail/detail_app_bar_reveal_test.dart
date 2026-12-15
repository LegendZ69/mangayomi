import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/providers/library_filter_provider.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/manga/detail/widgets/detail_app_bar.dart';
import 'package:mangayomi/modules/more/categories/providers/isar_providers.dart';
import 'package:mangayomi/utils/riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

final _offset = StateProvider(() => 0.0);

Manga _manga({required bool local}) => Manga(
  source: local ? 'local' : 'Source',
  sourceId: null,
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: local ? '' : 'en',
  link: '',
  name: 'Series',
  status: Status.ongoing,
  description: '',
  itemType: ItemType.manga,
  favorite: false,
  isLocalArchive: local,
)..id = 1;

/// The detail page's bar for [manga], with [overflow] collecting the
/// actions its menu runs.
Widget _bar(Manga manga, {required bool canReveal, List<int>? overflow}) =>
    ProviderScope(
      overrides: [
        chapterFilterResultStateProvider(manga: manga).overrideWithValue(true),
        getMangaCategorieStreamProvider(itemType: ItemType.manga)
            .overrideWith((ref) => Stream.value(const <Category>[])),
        downloadedChapterIdsProvider.overrideWith(
          (ref) => Stream.value(const <int>{}),
        ),
      ],
      child: MaterialApp(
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
        home: Scaffold(
          appBar: DetailAppBar(
            manga: manga,
            itemType: ItemType.manga,
            isLocalArchive: manga.isLocalArchive ?? false,
            chapters: const [],
            offsetProvider: _offset,
            onDownload: (_, _) async {},
            onShowFilterMenu: () {},
            onOverflowAction: (value) async => overflow?.add(value),
            canReveal: canReveal,
          ),
        ),
      ),
    );

Future<void> _openMenu(WidgetTester tester) async {
  await tester.pump();
  await tester.tap(find.byIcon(Symbols.more_vert_rounded));
  await tester.pumpAndSettle();
}

final _reveal = find.byIcon(Symbols.folder_open_rounded);

void main() {
  testWidgets('a local series can be shown in the file manager', (
    tester,
  ) async {
    final overflow = <int>[];
    await tester.pumpWidget(
      _bar(_manga(local: true), canReveal: true, overflow: overflow),
    );
    await _openMenu(tester);
    expect(_reveal, findsOneWidget);

    await tester.tap(_reveal);
    await tester.pumpAndSettle();
    expect(overflow, [8]);
  });

  testWidgets('not where there is no file manager', (tester) async {
    await tester.pumpWidget(_bar(_manga(local: true), canReveal: false));
    await _openMenu(tester);
    expect(find.text('Export metadata'), findsOneWidget);
    expect(_reveal, findsNothing);
  });

  testWidgets('not a remote series with nothing downloaded', (tester) async {
    // A downloaded chapter is read from the series' loaded chapter link,
    // which only a series stored in the database has.
    await tester.pumpWidget(_bar(_manga(local: false), canReveal: true));
    await _openMenu(tester);
    expect(find.text('Copy link'), findsOneWidget);
    expect(_reveal, findsNothing);
  });
}
