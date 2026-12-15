import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/library/widgets/library_settings_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// The sheet's controls all write to the one Settings row, and the sheet is
/// built once with the row as it was when it opened. Some controls read the
/// row afresh and change their own field; the others go through notifiers
/// keyed by the sheet's copy, which used to write that copy back whole. See
/// settings_clobber_test.dart for the pattern: a held copy written over what
/// was saved since.
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('library_settings_sheet');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'library_settings_sheet_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()));
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Settings stored() => isar.settings.getSync(227)!;

  testWidgets('a control that writes the row it holds keeps what was saved '
      'since the sheet opened', (tester) async {
    // Tall enough for the Display tab to show every row.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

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
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                // The sheet keeps the row it is opened with.
                onPressed: () => showLibrarySettingsSheet(
                  context: context,
                  vsync: const TestVSync(),
                  settings: stored(),
                  itemType: ItemType.manga,
                  entries: const [],
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    final languageBadge = stored().libraryShowLanguage ?? false;
    expect(stored().showContinueShelf, isNot(false));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Display'));
    await tester.pumpAndSettle();

    // Reads the row afresh and saves its own field.
    await tester.tap(find.text('Show the Continue row'));
    await tester.pump();
    expect(stored().showContinueShelf, isFalse);

    // Used to write back the whole row the sheet was opened with.
    await tester.tap(find.text('Language'));
    await tester.pump();

    expect(stored().libraryShowLanguage, !languageBadge);
    expect(
      stored().showContinueShelf,
      isFalse,
      reason: 'written over by the copy the sheet was opened with',
    );
  });
}
