import 'dart:io';

import 'package:mangayomi_sync/mangayomi_sync.dart';
import 'package:mangayomi_sync_server/src/admin.dart';
import 'package:mangayomi_sync_server/src/cli.dart';
import 'package:mangayomi_sync_server/src/data_dir.dart';
import 'package:mangayomi_sync_server/src/database.dart';
import 'package:mangayomi_sync_server/src/native/api/host.dart';
import 'package:mangayomi_sync_server/src/native_library.dart';
import 'package:mangayomi_sync_server/src/sync_server.dart';
import 'package:test/test.dart';

import 'support/peer.dart';

void main() {
  setUpAll(() => loadNativeLibrary(packageRoot: Directory.current.path));

  Directory tempDir() {
    final dir = Directory.systemTemp.createTempSync('mangayomi-server-');
    addTearDown(() => dir.deleteSync(recursive: true));
    return dir;
  }

  test('an advertised IPv6 address keeps its brackets', () {
    final address = advertisedAddress('https://[2001:db8::5]:53319');
    expect(address, 'https://[2001:db8::5]:53319');
    expect(
      advertisedAddress('https://sync.example.com:53319/'),
      'https://sync.example.com:53319',
    );

    final invite = PairingInvite(
      addresses: [address],
      fingerprint: 'A' * 64,
      code: 'ABCD-EFGH-JKMN',
    );
    expect(PairingInvite.parse(invite.toLink())!.addresses, [address]);
  });

  group('with a running server', () {
    late ServerDatabase database;
    late SyncServer server;
    late AdminServer admin;
    late DataDir dataDir;

    setUp(() async {
      database = ServerDatabase.open(':memory:');
      server = await SyncServer.start(
        database: database,
        identity: await generateIdentity(),
        address: '127.0.0.1',
        port: 0,
      );
      admin = await AdminServer.start(
        server: server,
        database: database,
        port: 0,
      );
      dataDir = DataDir(tempDir().path);
      admin.access.write(dataDir);
    });

    tearDown(() async {
      await admin.close();
      await server.stop();
      database.close();
    });

    /// Runs `pair --yes`, and pairs [phone] with the code it opens.
    Future<int> pairWithCli(TestPeer phone, {int minutes = 5}) async {
      final cli = runCli([
        '--data-dir',
        dataDir.path,
        'pair',
        '--yes',
        '--minutes',
        '$minutes',
      ]);
      while (server.invite == null) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final opened = DateTime.now();
      expect(
        server.inviteExpires!.difference(opened).inMinutes,
        closeTo(minutes, 1),
        reason: '--minutes reaches the server',
      );
      final pairing = phone.pair(server.invite!.code, 'Phone');
      final code = await cli;
      expect((await pairing).$1, 200);
      return code;
    }

    test('pair opens pairing for --minutes and lets the device in', () async {
      final phone = await TestPeer.create(
        server.port,
        server.identity.fingerprint,
      );
      addTearDown(phone.close);

      expect(await pairWithCli(phone, minutes: 7), 0);
      expect(server.devices().single.name, 'Phone');
    });

    test('pair succeeds for a device that was paired before', () async {
      final phone = await TestPeer.create(
        server.port,
        server.identity.fingerprint,
      );
      addTearDown(phone.close);

      expect(await pairWithCli(phone), 0);
      // Same identity, as after reinstalling the app or removing the server
      // in it.
      expect(await pairWithCli(phone), 0);
      expect(server.devices(), hasLength(1));
    });

    test('a refusal from the server is an error line, not a crash', () async {
      AdminAccess(port: admin.access.port, token: 'stale').write(dataDir);
      expect(await runCli(['--data-dir', dataDir.path, 'status']), 1);
    });
  });

  group('file permissions', skip: Platform.isWindows, () {
    test('the database is owner-only in a directory that existed', () {
      final dir = tempDir();
      Process.runSync('chmod', ['755', dir.path]);
      final dataDir = DataDir(dir.path)
        ..create()
        ..restrictDatabase();
      final database = ServerDatabase.open(dataDir.databasePath);
      addTearDown(database.close);
      database.addDevice(
        const PairedDevice(fingerprint: 'A', name: 'Phone', pairedAt: 1),
      );

      for (final path in [
        dataDir.databasePath,
        '${dataDir.databasePath}-wal',
        '${dataDir.databasePath}-shm',
      ]) {
        expect(File(path).statSync().modeString(), 'rw-------', reason: path);
      }
    });

    test('a backup is owner-only', () async {
      final dir = tempDir();
      final dataDir = DataDir(dir.path)..create();
      ServerDatabase.open(dataDir.databasePath).close();
      final target = '${dir.path}/backup.db';

      expect(await runCli(['--data-dir', dataDir.path, 'backup', target]), 0);
      expect(File(target).statSync().modeString(), 'rw-------');
      expect(File(target).lengthSync(), greaterThan(0));
    });
  });
}
