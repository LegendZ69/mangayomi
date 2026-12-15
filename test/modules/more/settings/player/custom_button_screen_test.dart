import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/more/settings/player/custom_button_screen.dart';
import 'package:mangayomi/modules/more/settings/player/providers/custom_buttons_provider.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Settings › Player › Custom buttons: a button lands where it was dropped,
/// moved up or down.
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400; step out of it for the
    // one download Isar needs.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('custom_buttons');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema, CustomButtonSchema],
      directory: directory.path,
      name: 'custom_buttons_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// Stores buttons titled [titles] at [positions], opens the screen on
  /// them, drops the row at [from] at [to] as the list reports it ([to]
  /// already counts the row lifted out of [from]) and returns the titles in
  /// their saved order.
  Future<List<String?>> reorder(
    WidgetTester tester,
    List<String> titles,
    List<int> positions,
    int from,
    int to,
  ) async {
    isar.writeTxnSync(
      () => isar.customButtons.putAllSync([
        for (var i = 0; i < titles.length; i++)
          CustomButton(title: titles[i], codePress: '', pos: positions[i]),
      ]),
    );
    List<CustomButton> stored() =>
        isar.customButtons.where().sortByPos().findAllSync();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // The list as the screen gets it, without Isar's watcher.
          getCustomButtonsStreamProvider.overrideWith(
            (ref) => Stream.value(stored()),
          ),
        ],
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.light,
            colors: FlexColor.schemesList[2].light,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const CustomButtonScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final onReorderItem = tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!;
    // On the real clock: Isar's write answers through a native port.
    await tester.runAsync(() async {
      onReorderItem(from, to);
      // Queued behind the reorder's write: it has landed once this runs.
      await dbWriteQueue.run(() {});
    });
    return stored().map((b) => b.title).toList();
  }

  testWidgets('a button moved one place down swaps with the next', (
    tester,
  ) async {
    expect(await reorder(tester, ['A', 'B', 'C'], [0, 1, 2], 0, 1), [
      'B',
      'A',
      'C',
    ]);
  });

  testWidgets('a button moved to the bottom is last', (tester) async {
    expect(await reorder(tester, ['A', 'B', 'C'], [0, 1, 2], 0, 2), [
      'B',
      'C',
      'A',
    ]);
  });

  testWidgets('a button moved up lands where it was dropped', (tester) async {
    expect(await reorder(tester, ['A', 'B', 'C'], [0, 1, 2], 2, 0), [
      'C',
      'A',
      'B',
    ]);
  });

  testWidgets('a button sharing its position with another still moves', (
    tester,
  ) async {
    // A deleted, then D added at count() == 2, the place C already had.
    expect(await reorder(tester, ['B', 'C', 'D'], [1, 2, 2], 2, 1), [
      'B',
      'D',
      'C',
    ]);
  });
}
