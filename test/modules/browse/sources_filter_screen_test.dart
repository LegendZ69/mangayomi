import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/sources/sources_filter_screen.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Mihon and Aidoku indexes keep language codes as they are (pt-BR, zh-Hans),
/// and the filter compared their lower-cased form with the raw one.
void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    // The test binding answers every request with a 400; step out of it for
    // the one download Isar needs.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
    dir = await Directory.systemTemp.createTemp('mangayomi-sources-filter-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
    db.writeTxnSync(
      () => db.sources.putSync(
        Source(
          id: 1,
          name: 'MD',
          lang: 'pt-BR',
          sourceCode: 'x',
          isAdded: true,
          isActive: true,
          itemType: ItemType.manga,
        ),
      ),
    );
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  testWidgets('a language with upper-case letters lists its sources and '
      'can be switched off', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const SourcesFilterScreen(itemType: ItemType.manga),
        ),
      ),
    );
    await settle(tester);

    expect(find.widgetWithText(CheckboxListTile, 'MD'), findsOneWidget);
    expect(
      tester.widget<ShioriSwitchRow>(find.byType(ShioriSwitchRow)).value,
      isTrue,
    );

    await tester.tap(find.byType(ShioriSwitchRow));
    await settle(tester);

    expect(db.sources.getSync(1)!.isActive, isFalse);
  });
}
