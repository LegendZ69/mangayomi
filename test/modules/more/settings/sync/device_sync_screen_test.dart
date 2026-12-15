import 'dart:async';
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
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/modules/more/settings/sync/device_sync/device_sync_screen.dart';
import 'package:mangayomi/services/sync_host/sync_host_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// A host that starts when [started] completes, with no engine, network or
/// keychain behind it.
class _SlowHost extends SyncHostController {
  final started = Completer<void>();

  @override
  SyncHostState build() => const SyncHostState();

  @override
  Future<void> start() async {
    state = state.copyWith(busy: true);
    await started.future;
    state = state.copyWith(running: true, busy: false, port: 4000);
  }

  @override
  Future<void> loadDevices() async {}
}

/// Settings › Syncing › Device sync: turning hosting on is saved even when
/// the screen is left while the host starts.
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
    directory = Directory.systemTemp.createTempSync('device_sync_screen');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema, SyncPreferenceSchema],
      directory: directory.path,
      name: 'device_sync_screen_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() {
      isar.settings.putSync(Settings());
      isar.syncPreferences.putSync(SyncPreference(syncId: 1));
    });
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('hosting turned on, then the screen left while it starts', (
    tester,
  ) async {
    late _SlowHost host;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncHostControllerProvider.overrideWith(() => host = _SlowHost()),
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
          home: const Scaffold(body: Text('syncing')),
        ),
      ),
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const DeviceSyncScreen()),
    );
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(DeviceSyncScreen)),
    )!;

    await tester.tap(find.text(l10n.device_sync_host));
    await tester.pump();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(DeviceSyncScreen), findsNothing);

    host.started.complete();
    await tester.pumpAndSettle();

    final prefs = isar.syncPreferences.getSync(1)!;
    expect(prefs.hostEnabled, isTrue);
    expect(prefs.server, SyncPreference.thisDeviceHost);
    expect(prefs.syncOn, isTrue);
  });
}
