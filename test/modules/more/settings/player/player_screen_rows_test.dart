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
import 'package:mangayomi/modules/more/settings/player/player_screen.dart';
import 'package:mangayomi/modules/more/settings/player/providers/player_state_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Settings › Player › Internal player: the speed kept between episodes and
/// how long the controls stay up.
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
    directory = Directory.systemTemp.createTempSync('player_screen_rows');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'player_rows_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()));
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<(ProviderContainer, AppLocalizations)> open(
    WidgetTester tester,
  ) async {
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
          home: const PlayerScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(PlayerScreen)),
    )!;
    return (container, l10n);
  }

  // The writes are checked outside a widget test: the settings write queue
  // is shared, and its chain would run in a finished test's fake clock.
  test('both settings outlive the screen', () async {
    final first = ProviderContainer();
    first.read(rememberPlayerSpeedStateProvider.notifier).set(true);
    first.read(playerControlsHideDelayStateProvider.notifier).set(8);
    // set() queues its write; this waits for it.
    await settingsRepository.transaction(() {});
    first.dispose();

    final next = ProviderContainer();
    addTearDown(next.dispose);
    expect(next.read(rememberPlayerSpeedStateProvider), isTrue);
    expect(next.read(playerControlsHideDelayStateProvider), 8);
    expect(settingsRepository.current.rememberPlayerSpeed, isTrue);
    expect(settingsRepository.current.playerControlsHideDelay, 8);
  });

  testWidgets('Remember speed is off, and the row turns it on', (tester) async {
    final (container, l10n) = await open(tester);
    expect(container.read(rememberPlayerSpeedStateProvider), isFalse);

    await tester.tap(find.text(l10n.remember_player_speed));
    await tester.pumpAndSettle();

    expect(container.read(rememberPlayerSpeedStateProvider), isTrue);
  });

  testWidgets('the controls stay 3 s until another delay is picked', (
    tester,
  ) async {
    final (container, l10n) = await open(tester);
    final row = find.ancestor(
      of: find.text(l10n.player_controls_hide_delay),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: row, matching: find.text(l10n.seconds_short(3))),
      findsOneWidget,
    );

    await tester.tap(find.text(l10n.player_controls_hide_delay));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.seconds_short(8)).last);
    await tester.pumpAndSettle();

    expect(container.read(playerControlsHideDelayStateProvider), 8);
    expect(
      find.descendant(of: row, matching: find.text(l10n.seconds_short(8))),
      findsOneWidget,
    );
  });
}
