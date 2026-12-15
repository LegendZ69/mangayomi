import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/auto_backup.dart';

/// MainScreen reads checkAndBackupProvider every five minutes. The provider
/// used to stay alive after its first run, so every later read returned that
/// run's cached result and a backup that came due later was never made.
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
    directory = Directory.systemTemp.createTempSync('auto_backup');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'auto_backup_${directory.path.hashCode}',
    );
    // Every six hours, next one not due yet: the check returns early.
    isar.writeTxnSync(
      () => isar.settings.putSync(
        Settings()
          ..backupFrequency = 1
          ..startDatebackup = DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
      ),
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('each read of the backup check runs it again', () async {
    var runs = 0;
    final container = ProviderContainer(
      observers: [_CreationCounter(() => runs++)],
    );
    addTearDown(container.dispose);

    for (var tick = 1; tick <= 3; tick++) {
      await container.read(checkAndBackupProvider.future);
      // Disposal of a provider nobody listens to is scheduled, not immediate.
      await Future<void>.delayed(Duration.zero);
      expect(container.exists(checkAndBackupProvider), isFalse);
      expect(runs, tick);
    }
  });
}

final class _CreationCounter extends ProviderObserver {
  _CreationCounter(this.onCheckCreated);

  final void Function() onCheckCreated;

  @override
  void didAddProvider(ProviderObserverContext context, Object? value) {
    if (context.provider == checkAndBackupProvider) onCheckCreated();
  }
}
