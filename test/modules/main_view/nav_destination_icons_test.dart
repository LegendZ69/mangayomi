import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/main_view/widgets/nav_destination_builders.dart';
import 'package:mangayomi/modules/onboarding/widgets/onboarding_nav_preview.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

class _Tooltips extends ShowNavDoubleTapTooltipState {
  @override
  bool build() => true;
}

Widget _app(Widget Function(BuildContext, WidgetRef) builder) => ProviderScope(
  overrides: [showNavDoubleTapTooltipStateProvider.overrideWith(_Tooltips.new)],
  child: MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    theme: buildShioriTheme(
      brightness: Brightness.dark,
      colors: FlexColor.schemesList[2].dark,
      tintSurfaces: false,
      blendLevel: 10,
      density: ShioriDensity.phone,
    ),
    home: Scaffold(body: Consumer(builder: (c, ref, _) => builder(c, ref))),
  ),
);

/// The icon a destination draws, past the double-tap hint's tooltip.
Icon _icon(Widget widget) =>
    (widget is Tooltip ? widget.child! : widget) as Icon;

void main() {
  const libraries = ['/MangaLibrary', '/AnimeLibrary', '/NovelLibrary'];

  // DESIGN.md: `fill: 1` marks the selected state. Anime was the one
  // destination whose selected icon stayed outlined.
  testWidgets('every library draws a filled icon when selected', (
    tester,
  ) async {
    final builders = NavDestinationBuilders();
    late List<NavigationRailDestination> rail;
    late List<Widget> bar;
    await tester.pumpWidget(
      _app((context, ref) {
        rail = builders.buildNavigationWidgetsDesktop(ref, libraries, context);
        bar = builders.buildNavigationWidgetsMobile(ref, libraries, context);
        return const SizedBox.shrink();
      }),
    );

    for (final destination in rail) {
      expect(_icon(destination.selectedIcon).fill, 1);
      expect(_icon(destination.icon).fill, isNull);
    }
    for (final destination in bar.cast<NavigationDestination>()) {
      expect(_icon(destination.selectedIcon!).fill, 1);
      expect(_icon(destination.icon).fill, isNull);
    }
  });

  testWidgets('the first-run preview draws the icons of the real bar', (
    tester,
  ) async {
    final builders = NavDestinationBuilders();
    late List<NavigationRailDestination> rail;
    await tester.pumpWidget(
      _app((context, ref) {
        rail = builders.buildNavigationWidgetsDesktop(ref, libraries, context);
        return OnboardingNavPreview(
          libraries: const [ItemType.manga, ItemType.anime, ItemType.novel],
          merged: false,
        );
      }),
    );

    for (final destination in rail) {
      expect(find.byIcon(_icon(destination.icon).icon!), findsOneWidget);
    }
  });
}
