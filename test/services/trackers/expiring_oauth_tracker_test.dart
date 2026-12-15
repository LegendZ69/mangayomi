import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/oauth.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/trackers/expiring_oauth_tracker.dart';
import 'package:mangayomi/services/trackers/myanimelist.dart';

/// A tracker whose refresh fails the way the network does.
class _Tracker with ExpiringOAuthTracker {
  _Tracker(this.widgetRef, {this.refreshError, this.saveError});

  @override
  final int syncId = 1;
  @override
  final dynamic widgetRef;
  final Object? refreshError;
  final Object? saveError;

  @override
  String get trackerName => 'Tracker';

  @override
  Future<OAuth?> refreshOAuth(OAuth expired) async {
    if (refreshError != null) throw refreshError!;
    return OAuth(accessToken: 'new', expiresIn: 0);
  }

  @override
  Future<void> saveRefreshedOAuth(OAuth oAuth) async {
    if (saveError != null) throw saveError!;
  }

  Future<String> token() => getAccessToken();
}

/// MyAnimeList, with its refreshed-token save in reach of the test.
class _MyAnimeList extends MyAnimeList {
  Future<void> save(OAuth oAuth) => saveRefreshedOAuth(oAuth);
}

/// A token refresh that fails has to leave the tracker usable: the flag it
/// sets while it runs kept every later call on the expired token, and the
/// tracker library showed the account as signed out, for the rest of the
/// session.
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
    directory = Directory.systemTemp.createTempSync('expiring_oauth');
    isar = await Isar.open(
      [TrackPreferenceSchema],
      directory: directory.path,
      name: 'expiring_${directory.path.hashCode}',
    );
    isar.writeTxnSync(
      () => isar.trackPreferences.putSync(
        TrackPreference(
          syncId: 1,
          username: 'reader',
          displayName: 'Reader',
          oAuth: jsonEncode(
            OAuth(
              accessToken: 'expired',
              refreshToken: 'refresh',
              expiresIn: 0,
            ).toJson(),
          ),
        ),
      ),
    );
    container = ProviderContainer(
      overrides: [myAnimeListProvider.overrideWith2((_) => _MyAnimeList())],
    );
    container.listen(tracksProvider(syncId: 1), (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  TrackPreference? stored() => isar.trackPreferences.getSync(1);
  Future<void> written() => dbWriteQueue.run(() {});

  test('a refresh that throws does not leave the tracker refreshing', () async {
    final tracker = _Tracker(
      container,
      refreshError: const SocketException('offline'),
    );

    await expectLater(tracker.token(), throwsA(isA<SocketException>()));
    await written();

    expect(stored()!.refreshing, isFalse);
    // Not signed out: the next call tries again.
    expect(stored()!.username, 'reader');
  });

  test('nor does a save that throws', () async {
    final tracker = _Tracker(container, saveError: Exception('lookup'));

    await expectLater(tracker.token(), throwsException);
    await written();

    expect(stored()!.refreshing, isFalse);
  });

  test('MyAnimeList keeps a refreshed token when the account lookup '
      'fails', () async {
    // The binding answers the /users/@me lookup with a 400 and no body.
    final mal = container.read(
      myAnimeListProvider(
        syncId: 1,
        itemType: null,
        widgetRef: container,
      ).notifier,
    ) as _MyAnimeList;

    await mal.save(OAuth(accessToken: 'new', refreshToken: 'next'));
    await written();

    final oAuth = OAuth.fromJson(jsonDecode(stored()!.oAuth!));
    expect(oAuth.accessToken, 'new');
    expect(oAuth.refreshToken, 'next');
    expect(stored()!.username, 'reader');
    expect(stored()!.displayName, 'Reader');
  });
}
