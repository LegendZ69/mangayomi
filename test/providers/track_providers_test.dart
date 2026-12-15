import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

/// The provider reads a tracker's account once and holds it for as long as
/// something watches it, as the tracker library's title does. What it holds
/// has to follow what its own methods write.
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
    directory = Directory.systemTemp.createTempSync('track_providers');
    isar = await Isar.open(
      [TrackPreferenceSchema],
      directory: directory.path,
      name: 'tracks_${directory.path.hashCode}',
    );
    isar.writeTxnSync(
      () => isar.trackPreferences.putSync(
        TrackPreference(syncId: 1, username: 'reader', oAuth: 'expired'),
      ),
    );
    container = ProviderContainer();
    // The tracker library is open.
    container.listen(tracksProvider(syncId: 1), (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  TrackPreference? stored() => isar.trackPreferences.getSync(1);
  TrackPreference? held() => container.read(tracksProvider(syncId: 1));
  Tracks notifier() => container.read(tracksProvider(syncId: 1).notifier);
  Future<void> written() => dbWriteQueue.run(() {});

  test('a refreshed token is not replaced by the expired one', () async {
    // What ExpiringOAuthTracker.getAccessToken does around a refresh.
    notifier().setRefreshing(true);
    await written();
    notifier().login(
      TrackPreference(syncId: 1, username: 'reader', oAuth: 'refreshed'),
    );
    await written();
    notifier().setRefreshing(false);
    await written();

    expect(stored()!.oAuth, 'refreshed');
    expect(stored()!.refreshing, isFalse);
    expect(held()!.oAuth, 'refreshed');
  });

  test('logging out leaves no account behind', () async {
    notifier().logout();
    expect(held(), isNull);
    // Nothing held, so nothing to write back over the deleted row.
    notifier().setRefreshing(false);
    await written();

    expect(stored(), isNull);
  });

  test('logging in shows the new account at once', () async {
    notifier().logout();
    notifier().login(TrackPreference(syncId: 1, username: 'other'));
    expect(held()!.username, 'other');
    await written();

    expect(stored()!.username, 'other');
  });
}
