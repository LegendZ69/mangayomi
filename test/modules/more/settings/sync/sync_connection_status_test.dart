import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/modules/more/settings/sync/providers/sync_connection_status_provider.dart';
import 'package:mangayomi/providers/sync_providers.dart';
import 'package:mangayomi/repositories/db.dart';

/// The status shown above the sync rows, checked against servers of the
/// test's own: one that answers at once, one that answers when told.
void main() {
  late Directory directory;
  late ProviderContainer container;
  late HttpServer fast, slow;
  late Completer<void> slowAnswer;
  late int requests;
  HttpOverrides? overrides;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = previous;
    }
  });

  setUp(() async {
    // The binding answers every request with a 400: these go to the
    // servers below.
    overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    directory = Directory.systemTemp.createTempSync('sync_status');
    isar = await Isar.open(
      [SyncPreferenceSchema, SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'sync_status_${directory.path.hashCode}',
    );
    requests = 0;
    slowAnswer = Completer<void>();
    fast = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    fast.listen((request) {
      requests++;
      request.response.close();
    });
    slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    slow.listen((request) async {
      requests++;
      await slowAnswer.future;
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
    });
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    if (!slowAnswer.isCompleted) slowAnswer.complete();
    await fast.close(force: true);
    await slow.close(force: true);
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
    HttpOverrides.global = overrides;
  });

  String url(HttpServer server) => 'http://127.0.0.1:${server.port}';
  final provider = syncConnectionStateProvider(syncId: 1);
  Synching synching() => container.read(synchingProvider(syncId: 1).notifier);

  /// Waits for the status to be [status], on the real clock the servers
  /// answer on.
  Future<void> until(SyncConnectionStatus status) async {
    for (var i = 0; i < 200 && container.read(provider) != status; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(container.read(provider), status);
  }

  test('an older check answering last does not overwrite a newer', () async {
    isar.writeTxnSync(
      () => isar.syncPreferences.putSync(
        SyncPreference(syncId: 1, server: url(slow), authToken: 'token'),
      ),
    );
    container.listen(provider, (_, _) {});
    expect(container.read(provider), SyncConnectionStatus.checking);

    await synching().login(url(fast), 'reader@example.test', 'token');
    await until(SyncConnectionStatus.connected);

    // The first server answers now, about a server no longer set.
    slowAnswer.complete();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(container.read(provider), SyncConnectionStatus.connected);
  });

  test('a finished sync does not check the server again', () async {
    isar.writeTxnSync(
      () => isar.syncPreferences.putSync(
        SyncPreference(syncId: 1, server: url(fast), authToken: 'token'),
      ),
    );
    container.listen(provider, (_, _) {});
    await until(SyncConnectionStatus.connected);
    final checked = requests;

    await synching().setSynced(since: 1, lastSync: 2);

    expect(container.read(provider), SyncConnectionStatus.connected);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(requests, checked);
  });
}
