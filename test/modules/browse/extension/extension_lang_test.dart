import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/extension/extension_lang.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:shiori/shiori.dart';

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-ext-lang-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  testWidgets('one row per language, whatever the case of its code', (
    tester,
  ) async {
    db.writeTxnSync(
      () => db.sources.putAllSync([
        // A Mihon repository's code and a native one's for one language.
        Source(id: 1, name: 'Mihon', lang: 'pt-BR', itemType: ItemType.manga),
        Source(id: 2, name: 'Native', lang: 'pt-br', itemType: ItemType.manga),
        // A third-party index's entry with none.
        Source(id: 3, name: 'Bare', itemType: ItemType.manga)..lang = null,
      ]),
    );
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
          home: const ExtensionsLang(itemType: ItemType.manga),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }

    expect(tester.takeException(), isNull);
    expect(find.byType(ShioriSwitchRow), findsNWidgets(2));
  });
}
