import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/providers/sync_providers.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

/// Every sync preference is a field of one row, and each setter changes its
/// field on the row the provider holds and saves the whole row. What the last
/// write holds is what survives.
void main() {
  late Directory directory;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400, and the core's own
    // download is the one request that has to be real.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('sync_providers');
    isar = await Isar.open(
      [SyncPreferenceSchema],
      directory: directory.path,
      name: 'sync_${directory.path.hashCode}',
    );
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  void seed(SyncPreference preference) => isar.writeTxnSync(
    () => isar.syncPreferences.putSync(preference..syncId = 1),
  );
  SyncPreference stored() => isar.syncPreferences.getSync(1)!;
  Synching notifier() => container.read(synchingProvider(syncId: 1).notifier);
  // The setters are not awaited where they are called; a no-op queued after
  // their writes is done once those are.
  Future<void> written() => dbWriteQueue.run(() {});

  test('turning sync off and zeroing its frequency keeps both', () async {
    // What the "Sync on" switch and a declined upload after a restore do.
    seed(SyncPreference(syncOn: true, autoSyncFrequency: 300));

    notifier().setSyncOn(false);
    notifier().setAutoSyncFrequency(0);
    await written();

    expect(stored().syncOn, isFalse);
    expect(stored().autoSyncFrequency, 0);
    expect(container.read(synchingProvider(syncId: 1)).syncOn, isFalse);
  });

  test(
    'sync turned on after pairing is still on after the first sync',
    () async {
      seed(SyncPreference());

      await notifier().useHost('https://192.168.1.2:8443', 'fingerprint');
      notifier().setSyncOn(true);
      // The sync that pairing starts reads the preference before the write
      // above has run, and records its result at the end.
      expect(container.read(synchingProvider(syncId: 1)).syncOn, isTrue);
      await notifier().setSynced(since: 1, lastSync: 2);
      await written();

      expect(stored().syncOn, isTrue);
      expect(stored().since, 1);
      expect(stored().hostFingerprint, 'fingerprint');
    },
  );

  test('a setter called on its own reaches the row and the provider', () async {
    seed(SyncPreference(authToken: 'token', server: 'https://a'));

    notifier().setServer('https://b');
    notifier().setSince(5);
    notifier().setLastSync(6);
    notifier().logout();
    await written();
    // _commit invalidates after its awaited write: let that continuation run.
    await pumpEventQueue();

    final row = stored();
    expect(
      (row.server, row.since, row.lastSync, row.authToken),
      ('https://b', 5, 6, null),
    );
    final held = container.read(synchingProvider(syncId: 1));
    expect(
      (held.server, held.since, held.lastSync, held.authToken),
      ('https://b', 5, 6, null),
    );
  });

  test('logging in to a server after a host starts over', () async {
    seed(
      SyncPreference(
        server: 'https://192.168.1.2:8443',
        hostFingerprint: 'fingerprint',
        since: 9,
        lastSync: 9,
        syncOn: true,
      ),
    );

    notifier().login('https://server', 'reader@example.org', 'token');
    await written();

    final row = stored();
    expect(
      (row.server, row.email, row.authToken),
      ('https://server', 'reader@example.org', 'token'),
    );
    expect((row.hostFingerprint, row.since, row.lastSync), (null, 0, null));
    expect(row.syncOn, isTrue);
  });
}
