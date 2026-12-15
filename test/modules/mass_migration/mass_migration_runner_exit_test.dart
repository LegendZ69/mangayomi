import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/mass_migration/mass_migration_runner_screen.dart';
import 'package:mangayomi/modules/mass_migration/models/mass_migration_models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Exit closes the flow and nothing below it, whichever page it started from.
void main() {
  Future<void> exitFlow(
    WidgetTester tester, {
    required bool fromSelection,
  }) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: navigatorKey,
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
          home: const Text('Home'),
        ),
      ),
    );
    final navigator = navigatorKey.currentState!;
    Route<void> page(String text, {String? name}) => MaterialPageRoute(
      settings: RouteSettings(name: name),
      builder: (_) => Scaffold(body: Text(text)),
    );

    navigator.push(page('Started here'));
    // The source selection, as go_router names its page.
    if (fromSelection) navigator.push(page('Selection', name: 'massMigration'));
    navigator.push(page('Preview'));
    navigator.push(page('Destination'));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => MassMigrationRunnerScreen(
          // Nothing to match: straight to the review.
          sourceGroup: const MassMigrationSourceGroup(
            sourceName: 'Old',
            itemType: ItemType.manga,
            items: [],
          ),
          destinationSource: Source(name: 'Online', lang: 'en'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Finish review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exit mass migration'));
    await tester.pumpAndSettle();

    expect(find.text('Started here'), findsOneWidget);
  }

  testWidgets('from the source selection', (tester) async {
    await exitFlow(tester, fromSelection: true);
  });

  testWidgets('from a missing source in Data and storage', (tester) async {
    await exitFlow(tester, fromSelection: false);
  });
}
