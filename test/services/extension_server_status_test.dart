import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/extension_server_state.dart';
import 'package:mangayomi/services/m_extension_server.dart';

const _jar = '/opt/mangayomi/MExtensionServer-1.4.2.jar';
const _sameJar = (path: _jar, size: 1000, modifiedMs: 5000);

ExtensionServerLaunchRecord _record({int appPid = 900}) =>
    ExtensionServerLaunchRecord(
      port: 53211,
      pid: 4242,
      jarPath: _jar,
      jarSize: 1000,
      jarModifiedMs: 5000,
      startedAtMs: DateTime(2026, 11, 18, 12, 3).millisecondsSinceEpoch,
      appPid: appPid,
    );

ExtensionServerStatus _status({
  bool running = true,
  String address = 'http://127.0.0.1:53211',
  ExtensionServerLaunchRecord? record,
  ServerJarStamp? jarNow = _sameJar,
}) => ExtensionServerStatus.resolve(
  running: running,
  address: Uri.parse(address),
  record: record,
  ownPid: 900,
  jarNow: jarNow,
);

/// Answers every request with [body] after [delay]; never, when null.
Future<HttpServer> _serve(
  String body, {
  Duration? delay = Duration.zero,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    if (delay == null) return;
    await Future.delayed(delay);
    request.response.write(body);
    await request.response.close();
  });
  return server;
}

void main() {
  group('the status shown in Settings', () {
    test('a server this session started says when and from which file', () {
      final status = _status(record: _record());

      expect(status.running, isTrue);
      expect(status.port, 53211);
      expect(status.owner, ExtensionServerOwner.thisSession);
      expect(status.startedAt, DateTime(2026, 11, 18, 12, 3));
      expect(status.jarPath, _jar);
      expect(status.note, ExtensionServerNote.startedAt);
      expect(status.canStop, isTrue);
    });

    test('a server another run of the app started is a leftover', () {
      final status = _status(record: _record(appPid: 111));

      expect(status.owner, ExtensionServerOwner.earlierSession);
      expect(status.note, ExtensionServerNote.leftover);
      expect(status.canStop, isTrue);
    });

    test(
      'a server nobody recorded is the user\'s own, and not ours to stop',
      () {
        final status = _status();

        expect(status.port, 53211);
        expect(status.owner, ExtensionServerOwner.external);
        expect(status.note, ExtensionServerNote.external);
        expect(status.canStop, isFalse);
      },
    );

    test('a record of another address does not make the server ours', () {
      for (final address in [
        'http://127.0.0.1:8080',
        'http://192.168.1.20:53211',
      ]) {
        final status = _status(address: address, record: _record());

        expect(status.owner, ExtensionServerOwner.external, reason: address);
        expect(status.port, Uri.parse(address).port);
        expect(status.jarChanged, isFalse);
      }
    });

    test('a changed server file is said before anything else', () {
      for (final record in [_record(), _record(appPid: 111)]) {
        final status = _status(
          record: record,
          jarNow: (path: _jar, size: 1000, modifiedMs: 9000),
        );

        expect(status.jarChanged, isTrue);
        expect(status.note, ExtensionServerNote.jarChanged);
      }
    });

    test('a missing server file is not a changed one', () {
      final status = _status(record: _record(), jarNow: null);

      expect(status.jarChanged, isFalse);
      expect(status.note, ExtensionServerNote.startedAt);
    });

    test('nothing running has no port, no note and nothing to stop', () {
      final status = _status(running: false, record: _record());

      expect(status.running, isFalse);
      expect(status.port, isNull);
      expect(status.note, ExtensionServerNote.none);
      expect(status.canStop, isFalse);
    });
  });

  group('the server file on disk', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('extension-server-jar-');
    });

    tearDown(() => dir.delete(recursive: true));

    ExtensionServerLaunchRecord startedFrom(ServerJarStamp jar) =>
        ExtensionServerLaunchRecord(
          port: 53211,
          pid: null,
          jarPath: jar.path,
          jarSize: jar.size,
          jarModifiedMs: jar.modifiedMs,
          startedAtMs: 0,
          appPid: 900,
        );

    test('is unchanged while nobody touches it', () async {
      final jar = File('${dir.path}/server.jar');
      await jar.writeAsBytes(List.filled(64, 1));
      final record = startedFrom((await readJarStamp(jar.path))!);

      expect(
        record.startedFromAnotherFileThan(await readJarStamp(jar.path)),
        isFalse,
      );
    });

    test('has changed once it is rewritten or only touched', () async {
      final jar = File('${dir.path}/server.jar');
      await jar.writeAsBytes(List.filled(64, 1));
      final record = startedFrom((await readJarStamp(jar.path))!);

      // The same size, a later date: a patched build of the same length.
      await jar.setLastModified(DateTime.now().add(const Duration(minutes: 1)));
      expect(
        record.startedFromAnotherFileThan(await readJarStamp(jar.path)),
        isTrue,
      );

      await jar.writeAsBytes(List.filled(65, 1));
      expect(
        record.startedFromAnotherFileThan(await readJarStamp(jar.path)),
        isTrue,
      );
    });

    test('has no stamp when it is missing, unset or a folder', () async {
      expect(await readJarStamp('${dir.path}/missing.jar'), isNull);
      expect(await readJarStamp(''), isNull);
      expect(await readJarStamp(null), isNull);
      expect(await readJarStamp(dir.path), isNull);
    });
  });

  group('isExtensionServerAt', () {
    test('knows the extension server by its marker', () async {
      final server = await _serve(
        '{"mangayomiMihonBridge":1,"imageProxy":true}',
      );

      expect(
        await isExtensionServerAt('http://127.0.0.1:${server.port}'),
        isTrue,
      );
    });

    test(
      'is not fooled by another service answering 200 on the port',
      () async {
        final server = await _serve('<html>router admin</html>');

        expect(
          await isExtensionServerAt('http://127.0.0.1:${server.port}'),
          isFalse,
        );
      },
    );

    test('gives up on a peer that accepts and never answers', () async {
      final server = await _serve('', delay: null);
      final watch = Stopwatch()..start();

      expect(
        await isExtensionServerAt(
          'http://127.0.0.1:${server.port}',
          timeout: const Duration(milliseconds: 200),
        ),
        isFalse,
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('is false where nothing listens', () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();

      expect(await isExtensionServerAt('http://127.0.0.1:$port'), isFalse);
    });
  });

  group('isServerRunningAt', () {
    test('only a loopback address on a desktop is the app\'s to manage', () {
      for (final address in [
        'http://127.0.0.1:8080',
        'http://localhost:8080',
        'http://[::1]:8080',
      ]) {
        expect(isAppManagedServerAddress(address, desktop: true), isTrue);
        expect(isAppManagedServerAddress(address, desktop: false), isFalse);
      }
      for (final address in [
        'http://192.168.1.20:8080',
        'http://media-box.lan:8080',
      ]) {
        expect(isAppManagedServerAddress(address, desktop: true), isFalse);
      }
    });

    test('a desktop knows its own server by the marker', () async {
      final server = await _serve('<html>router admin</html>');

      expect(
        await isServerRunningAt(
          'http://127.0.0.1:${server.port}',
          desktop: true,
        ),
        isFalse,
      );
    });

    test('a server without the marker the app does not manage runs when it '
        'answers', () async {
      // An older M-Extension-Server, or a phone's bridge.
      final server = await _serve('M-Extension-Server');

      expect(
        await isServerRunningAt(
          'http://127.0.0.1:${server.port}',
          desktop: false,
        ),
        isTrue,
      );
    });

    test('a server the app does not manage that never answers is not '
        'waited on', () async {
      final server = await _serve('', delay: null);
      final watch = Stopwatch()..start();

      expect(
        await isServerRunningAt(
          'http://127.0.0.1:${server.port}',
          desktop: false,
          timeout: const Duration(milliseconds: 200),
        ),
        isFalse,
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });
}
