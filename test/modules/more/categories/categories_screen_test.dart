import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/main_view/providers/tv_mode_provider.dart';
import 'package:mangayomi/modules/more/categories/categories_screen.dart';
import 'package:mangayomi/modules/more/categories/providers/isar_providers.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';

/// Keeps the hidden types in memory: the real notifier reads the settings.
class _FakeHideItems extends HideItemsState {
  _FakeHideItems(this.hidden);

  final List<String> hidden;

  @override
  List<String> build() => hidden;
}

class _FakeAnimeOnlyTvMode extends AnimeOnlyTvMode {
  @override
  bool build() => true;
}

void main() {
  testWidgets(
    'the anime-only TV layout manages anime categories with the anime '
    'library hidden from the nav',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            hideItemsStateProvider.overrideWith(
              () => _FakeHideItems(['/AnimeLibrary']),
            ),
            animeOnlyTvModeProvider.overrideWith(_FakeAnimeOnlyTvMode.new),
            getMangaCategorieStreamProvider(itemType: ItemType.anime)
                .overrideWith((ref) => Stream.value(const <Category>[])),
          ],
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const CategoriesScreen(data: (false, 1)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(
        tester.element(find.byType(CategoriesScreen)),
      )!;
      expect(find.byType(CategoriesTab), findsOneWidget);
      expect(
        tester.widget<CategoriesTab>(find.byType(CategoriesTab)).itemType,
        ItemType.anime,
      );
      expect(find.text(l10n.empty_placeholder), findsNothing);
      expect(find.text(l10n.add_category), findsOneWidget);
    },
  );
}
