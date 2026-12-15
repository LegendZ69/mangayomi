import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/more/settings/appearance/custom_navigation_settings.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Settings › Appearance › Reorder navigation: a destination lands where it
/// was dropped, moved up or down.
void main() {
  late Directory directory;

  const order = [
    '/MangaLibrary',
    '/AnimeLibrary',
    '/NovelLibrary',
    '/updates',
    '/history',
    '/browse',
    '/more',
    '/trackerLibrary',
  ];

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
    directory = Directory.systemTemp.createTempSync('custom_navigation');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'custom_navigation_${directory.path.hashCode}',
    );
    isar.writeTxnSync(
      () => isar.settings.putSync(Settings()..navigationOrder = order),
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// Opens the screen and drops the row at [from] at [to], as the list
  /// reports it: [to] already counts the row lifted out of [from].
  Future<List<String>> reorder(WidgetTester tester, int from, int to) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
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
          home: const CustomNavigationSettings(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(navigationOrderStateProvider), order);

    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(from, to);
    await tester.pumpAndSettle();
    return container.read(navigationOrderStateProvider);
  }

  testWidgets('a destination moved one place down swaps with the next', (
    tester,
  ) async {
    expect(await reorder(tester, 0, 1), [
      '/AnimeLibrary',
      '/MangaLibrary',
      ...order.skip(2),
    ]);
  });

  testWidgets('a destination moved to the bottom is last', (tester) async {
    expect(await reorder(tester, 0, order.length - 1), [
      ...order.skip(1),
      '/MangaLibrary',
    ]);
  });

  testWidgets('a destination moved up lands where it was dropped', (
    tester,
  ) async {
    expect(await reorder(tester, 3, 0), [
      '/updates',
      '/MangaLibrary',
      '/AnimeLibrary',
      '/NovelLibrary',
      ...order.skip(4),
    ]);
  });
}
