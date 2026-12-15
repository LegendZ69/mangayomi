import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/backup_password_fallback.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/backup.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:material_ui/material_ui.dart';

/// An automatic backup runs with no screen to report to. One that failed
/// said nothing anywhere, and failed the same way at every later run while
/// the user believed their library was being backed up.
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
    CrashReports.resetForTest();
    directory = Directory.systemTemp.createTempSync('auto_backup_failure');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema, BackupPasswordFallbackSchema],
      directory: directory.path,
      name: 'auto_backup_failure_${directory.path.hashCode}',
    );
    // Encryption on, and no password to be found: every backup throws.
    isar.writeTxnSync(
      () => isar.settings.putSync(Settings()..backupEncryptionEnabled = true),
    );
  });

  tearDown(() async {
    CrashReports.resetForTest();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('a failed automatic backup is recorded and shown', (
    tester,
  ) async {
    late WidgetRef widgetRef;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: BotToastInit(),
          navigatorObservers: [BotToastNavigatorObserver()],
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) {
              widgetRef = ref;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    await tester.runAsync(
      () => widgetRef.read(
        doBackUpProvider(
          list: const [],
          path: directory.path,
          context: null,
        ).future,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(CrashReports.latest?.source, 'auto_backup');
    expect(find.textContaining('Automatic backup failed'), findsOneWidget);

    BotToast.cleanAll();
    await tester.pumpAndSettle();
  });
}
