import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/library/providers/local_scan_report.dart';
import 'package:mangayomi/modules/more/settings/downloads/downloads_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

import '../../../library/local_scan_fixture.dart';

void main() {
  setUpAll(initIsarCoreForTest);

  group('Settings > Downloads > Local folders', () {
    const skip = LocalScanSkip(
      path: '/local/Papers',
      reason: LocalScanSkipReason.noSupportedContent,
    );

    testWidgets('the rescan row in Settings shows a scan under way, then what '
        'it came to', (tester) async {
      await tester.runAsync(() => LocalScanFixture.open(fullDatabase: true));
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
            home: const DownloadsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const rescan = 'Rescan all local folders now';
      await tester.scrollUntilVisible(
        find.text('Structure of a local folder'),
        300,
      );
      final row = find.widgetWithText(ShioriSettingRow, rescan);
      expect(tester.widget<ShioriSettingRow>(row).subtitle, isNull);
      expect(tester.widget<ShioriSettingRow>(row).onTap, isNotNull);

      // Whoever starts a scan, the row says it is running and waits.
      final status = ProviderScope.containerOf(
        tester.element(find.byType(DownloadsScreen)),
      ).read(localScanStateProvider.notifier);
      status.started();
      await tester.pump();
      expect(
        find.descendant(of: row, matching: find.byType(ShioriLoading)),
        findsOne,
      );
      expect(tester.widget<ShioriSettingRow>(row).onTap, isNull);

      status.finished(
        LocalScanReport(
          finishedAt: DateTime(2026, 1, 2, 12, 3),
          seriesSeen: 41,
          skipped: const [skip, skip],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ShioriLoading), findsNothing);
      expect(
        tester.widget<ShioriSettingRow>(row).subtitle,
        allOf(startsWith('Last scan 12:03'), endsWith('41 series · 2 skipped')),
      );
      expect(tester.widget<ShioriSettingRow>(row).onTap, isNotNull);

      // New series stay out of the library unless asked for.
      expect(
        tester
            .widget<ShioriSwitchRow>(
              find.widgetWithText(
                ShioriSwitchRow,
                'Add new local series to the library',
              ),
            )
            .value,
        isFalse,
      );

      // The help names the two one-shot shapes beside the nested ones.
      await tester.tap(find.text('Structure of a local folder'));
      await tester.pumpAndSettle();
      for (final name in ['MangaName', 'GalleryName', 'OneShot.cbz']) {
        expect(find.textContaining(name, findRichText: true), findsOne);
      }
    });
  });
}
