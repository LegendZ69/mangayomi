import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/widgets/continue_shelf.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

class _Shown extends ContinueShelfState {
  @override
  bool build() => true;
}

// A cover of its own, so the shelf needs no source's headers to draw it.
final _manga = Manga(
  source: 's',
  sourceId: null,
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: 'en',
  link: '',
  name: 'Series 7',
  status: Status.ongoing,
  description: '',
  itemType: ItemType.manga,
  favorite: true,
  customCoverImage: const [0],
)..id = 7;

Widget _app() {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) =>
            const Scaffold(body: ContinueShelf(itemType: ItemType.manga)),
      ),
      GoRoute(
        path: '/manga-reader/detail',
        builder: (_, state) => Text('detail of ${state.extra}'),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      continueShelfProvider.overrideWith(_Shown.new),
      continueEntriesProvider(ItemType.manga).overrideWithValue([
        ContinueEntry(
          manga: _manga,
          chapter: Chapter(mangaId: 7, name: 'Chapter 3')..id = 30,
          progress: 0.5,
        ),
      ]),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: buildShioriTheme(
        brightness: Brightness.dark,
        colors: FlexColor.schemesList[2].dark,
        tintSurfaces: false,
        blendLevel: 10,
        density: ShioriDensity.desktop,
      ),
    ),
  );
}

void main() {
  testWidgets('a long press on a cover opens the series', (tester) async {
    await tester.pumpWidget(_app());
    await tester.longPress(find.byType(ShioriCover));
    await tester.pumpAndSettle();
    expect(find.text('detail of 7'), findsOneWidget);
  });

  testWidgets('a right click on a cover opens the series too', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.byType(ShioriCover), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('detail of 7'), findsOneWidget);
  });
}
