import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/extension_server_state.dart';
import 'package:mangayomi/services/m_extension_server.dart';

const _jar = '/Users/me/Mangayomi/extension server/MExtensionServer-1.4.2.jar';

ExtensionServerLaunchRecord _record({
  int port = 53211,
  int? pid = 4242,
  String jarPath = _jar,
  int jarSize = 1000,
  int jarModifiedMs = 5000,
  int appPid = 900,
}) => ExtensionServerLaunchRecord(
  port: port,
  pid: pid,
  jarPath: jarPath,
  jarSize: jarSize,
  jarModifiedMs: jarModifiedMs,
  startedAtMs: 1700000000000,
  appPid: appPid,
);

/// A stand-in for the extension server: the "/capabilities" marker, and a
/// "/stop" that closes it, as the Android build of the server has.
Future<({HttpServer server, List<String> paths})> _fakeServer({
  bool stoppable = true,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final paths = <String>[];
  server.listen((request) async {
    paths.add(request.uri.path);
    if (request.uri.path == '/capabilities') {
      request.response.write('{"mangayomiMihonBridge":1,"imageProxy":true}');
    } else if (request.uri.path == '/stop' && stoppable) {
      request.response.write('Server stopping');
      await request.response.close();
      await server.close(force: true);
      return;
    } else {
      request.response.statusCode = HttpStatus.notFound;
    }
    await request.response.close();
  });
  return (server: server, paths: paths);
}

void main() {
  group('the launch record', () {
    test('survives a round trip through JSON', () {
      final back = ExtensionServerLaunchRecord.fromJson(_record().toJson())!;

      expect(back.port, 53211);
      expect(back.pid, 4242);
      expect(back.jarPath, _jar);
      expect(back.jarSize, 1000);
      expect(back.jarModifiedMs, 5000);
      expect(back.startedAtMs, 1700000000000);
      expect(back.appPid, 900);
    });

    test('keeps a server whose process could not be named', () {
      final back = ExtensionServerLaunchRecord.fromJson(
        _record(pid: null).toJson(),
      )!;

      expect(back.pid, isNull);
    });

    test('is nothing when a field is missing or of the wrong kind', () {
      final json = _record().toJson();

      expect(ExtensionServerLaunchRecord.fromJson(null), isNull);
      expect(ExtensionServerLaunchRecord.fromJson('port'), isNull);
      expect(
        ExtensionServerLaunchRecord.fromJson({...json}..remove('port')),
        isNull,
      );
      expect(
        ExtensionServerLaunchRecord.fromJson({...json, 'port': '8'}),
        isNull,
      );
      expect(
        ExtensionServerLaunchRecord.fromJson({...json, 'port': 0}),
        isNull,
      );
      expect(
        ExtensionServerLaunchRecord.fromJson({...json, 'pid': 'x'}),
        isNull,
      );
      expect(
        ExtensionServerLaunchRecord.fromJson({...json, 'jarPath': ''}),
        isNull,
      );
      expect(
        ExtensionServerLaunchRecord.fromJson({...json}..remove('appPid')),
        isNull,
      );
    });

    test('is only at a loopback address with its port', () {
      final record = _record();

      expect(record.isAt(Uri.parse('http://127.0.0.1:53211')), isTrue);
      expect(record.isAt(Uri.parse('http://localhost:53211')), isTrue);
      expect(record.isAt(Uri.parse('http://127.0.0.1:8080')), isFalse);
      // The same port on another machine is somebody else's server.
      expect(record.isAt(Uri.parse('http://10.0.0.5:53211')), isFalse);
      expect(record.isAt(null), isFalse);
    });
  });

  group('the record on disk', () {
    late Directory dir;
    late ExtensionServerStateStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('extension-server-state-');
      store = ExtensionServerStateStore(directory: () async => dir);
    });

    tearDown(() => dir.delete(recursive: true));

    test('is read back as written, and gone once cleared', () async {
      expect(await store.read(), isNull);

      await store.write(_record());
      expect((await store.read())!.port, 53211);

      await store.clear();
      expect(await store.read(), isNull);
      // Clearing nothing is not an error.
      await store.clear();
    });

    test('a damaged file reads as no record', () async {
      final file = File('${dir.path}/${ExtensionServerStateStore.fileName}');

      await file.writeAsString('{"port": 53211, "pid"');
      expect(await store.read(), isNull);

      await file.writeAsString('[1, 2, 3]');
      expect(await store.read(), isNull);
    });

    test(
      'a folder that cannot be resolved loses the record, not the start',
      () async {
        final broken = ExtensionServerStateStore(
          directory: () async => throw const FileSystemException('no folder'),
        );

        await broken.write(_record());
        expect(await broken.read(), isNull);
        await broken.clear();
      },
    );
  });

  group('decideAtStart', () {
    final address = Uri.parse('http://127.0.0.1:53211');
    const sameJar = (path: _jar, size: 1000, modifiedMs: 5000);

    ExtensionServerStartDecision decide({
      ExtensionServerLaunchRecord? record,
      bool answers = true,
      Uri? at,
      bool appAlive = false,
      ServerJarStamp? jarNow = sameJar,
      bool canStart = true,
    }) => decideAtStart(
      record: record,
      answers: answers,
      address: at ?? address,
      recordedAppAlive: appAlive,
      jarNow: jarNow,
      canStartConfigured: canStart,
    );

    test('a server nobody recorded is the user\'s own: reused', () {
      expect(decide(), ExtensionServerStartDecision.reuse);
    });

    test('a recorded server whose app is gone is replaced', () {
      expect(decide(record: _record()), ExtensionServerStartDecision.replace);
    });

    test('a recorded server whose app still runs is shared', () {
      expect(
        decide(record: _record(), appAlive: true),
        ExtensionServerStartDecision.reuse,
      );
    });

    test('a changed server file replaces even a shared server', () {
      for (final jarNow in <ServerJarStamp>[
        (path: _jar, size: 1000, modifiedMs: 6000),
        (path: _jar, size: 1001, modifiedMs: 5000),
        (path: '/elsewhere/server.jar', size: 1000, modifiedMs: 5000),
      ]) {
        expect(
          decide(record: _record(), appAlive: true, jarNow: jarNow),
          ExtensionServerStartDecision.replace,
        );
      }
    });

    test('nothing answers: start, whatever was recorded', () {
      expect(decide(answers: false), ExtensionServerStartDecision.start);
      expect(
        decide(record: _record(), answers: false, appAlive: true),
        ExtensionServerStartDecision.start,
      );
    });

    test('a server at another address than the recorded one is reused', () {
      expect(
        decide(record: _record(), at: Uri.parse('http://127.0.0.1:8080')),
        ExtensionServerStartDecision.reuse,
      );
      expect(
        decide(record: _record(), at: Uri.parse('http://10.0.0.5:53211')),
        ExtensionServerStartDecision.reuse,
      );
    });

    test('nothing is replaced when there is nothing to start instead', () {
      expect(
        decide(record: _record(), canStart: false, jarNow: null),
        ExtensionServerStartDecision.reuse,
      );
    });
  });

  group('the process list', () {
    // `ps -A -ww -o pid=,args=` on macOS, with the server as the plugin
    // launches it.
    const ps =
        '    1 /sbin/launchd\n'
        '  900 /Applications/Mangayomi.app/Contents/MacOS/Mangayomi\n'
        ' 4242 /Users/me/Mangayomi/extension server/jre/bin/java -jar $_jar 53211\n'
        '61001 /usr/bin/java -jar /opt/other/app.jar 53211\n'
        '\n';

    test('is read as ids and whole command lines', () {
      final processes = parseProcessList(ps);

      expect(processes.keys, [1, 900, 4242, 61001]);
      expect(processes[1], '/sbin/launchd');
      expect(processes[4242], endsWith('-jar $_jar 53211'));
    });

    test('names the server by its file and its port, nothing less', () {
      final processes = parseProcessList(ps);

      expect(findServerPid(processes, jarPath: _jar, port: 53211), 4242);
      // Another port, another file: not this server.
      expect(findServerPid(processes, jarPath: _jar, port: 53212), isNull);
      expect(
        findServerPid(processes, jarPath: '/opt/server.jar', port: 53211),
        isNull,
      );
      expect(findServerPid(const {}, jarPath: _jar, port: 53211), isNull);
      expect(
        isServerCommand('java -jar  53211', jarPath: '', port: 53211),
        isFalse,
      );
      // The port is the last argument; a longer number is another port.
      expect(
        isServerCommand('java -jar $_jar 153211', jarPath: _jar, port: 53211),
        isFalse,
      );
    });

    test(
      'prefers the recorded id among two copies, and ignores a reused one',
      () {
        final two = parseProcessList(
          ' 4242 java -jar $_jar 53211\n 4300 java -jar $_jar 53211\n',
        );

        expect(
          findServerPid(two, jarPath: _jar, port: 53211, recorded: 4300),
          4300,
        );
        // The recorded id now belongs to launchd: the real one is found by its
        // command line instead, and launchd is never the answer.
        expect(
          findServerPid(
            parseProcessList(ps),
            jarPath: _jar,
            port: 53211,
            recorded: 1,
          ),
          4242,
        );
      },
    );

    test('knows the app by its executable, not by a reused id', () {
      const app = '/Applications/Mangayomi.app/Contents/MacOS/Mangayomi';
      final processes = parseProcessList(ps);

      expect(isAppCommand(processes[900], app), isTrue);
      expect(isAppCommand(processes[1], app), isFalse);
      expect(isAppCommand(processes[777], app), isFalse);
    });

    test('this machine\'s own ps is understood', () async {
      final processes = await listProcesses();

      expect(processes, isNotNull);
      expect(processes![pid], isNotNull);
    }, skip: Platform.isWindows ? 'no ps on Windows' : false);
  });

  group('stopLeftoverServer', () {
    test('asks the server to stop where no process can be named', () async {
      final fake = await _fakeServer();
      final killed = <int>[];

      final stopped = await stopLeftoverServer(
        _record(port: fake.server.port),
        lister: () async => null,
        killer: (pid, signal) {
          killed.add(pid);
          return true;
        },
        pollEvery: const Duration(milliseconds: 20),
      );

      expect(stopped, isTrue);
      expect(killed, isEmpty);
      expect(fake.paths, contains('/stop'));
    });

    test('says so when the server has no way to be stopped', () async {
      final fake = await _fakeServer(stoppable: false);
      addTearDown(() => fake.server.close(force: true));

      final stopped = await stopLeftoverServer(
        _record(port: fake.server.port),
        lister: () async => null,
        killer: (_, _) => fail('nothing may be signalled'),
        pollEvery: const Duration(milliseconds: 500),
      );

      expect(stopped, isFalse);
    });

    test('leaves alone what answers on the port but is not the recorded '
        'process', () async {
      final fake = await _fakeServer();
      addTearDown(() => fake.server.close(force: true));

      final stopped = await stopLeftoverServer(
        // The recorded id is now some other program's.
        _record(port: fake.server.port, pid: 1),
        lister: () async => {
          1: '/sbin/launchd',
          77: 'java -jar server.jar ${fake.server.port}',
        },
        killer: (_, _) => fail('nothing may be signalled'),
      );

      expect(stopped, isFalse);
      // Not even asked: it is the user's own server.
      expect(fake.paths, isNot(contains('/stop')));
    });

    test('ends the recorded process with SIGTERM', () async {
      // A port nothing listens on.
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final signals = <(int, ProcessSignal)>[];

      final stopped = await stopLeftoverServer(
        _record(port: port),
        lister: () async => {
          if (signals.isEmpty) 4242: '/jre/bin/java -jar $_jar $port',
        },
        killer: (pid, signal) {
          signals.add((pid, signal));
          return true;
        },
        pollEvery: const Duration(milliseconds: 5),
      );

      expect(stopped, isTrue);
      expect(signals, [(4242, ProcessSignal.sigterm)]);
    });

    test('kills a process that ignores SIGTERM', () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final signals = <ProcessSignal>[];

      await stopLeftoverServer(
        _record(port: port),
        lister: () async => {
          if (!signals.contains(ProcessSignal.sigkill))
            4242: '/jre/bin/java -jar $_jar $port',
        },
        killer: (pid, signal) {
          signals.add(signal);
          return true;
        },
        pollEvery: const Duration(milliseconds: 5),
        termGrace: const Duration(milliseconds: 20),
      );

      expect(signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
    });
  });

  // The whole way through the real `ps` and a real signal: a shell stands in
  // for the JVM, carrying the server's arguments after its own.
  test(
    'a real leftover process is found by its command line and ended',
    () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final process = await Process.start('sh', [
        '-c',
        'sleep 10; true',
        'sh',
        '-jar',
        _jar,
        '$port',
      ]);
      addTearDown(process.kill);

      final stopped = await stopLeftoverServer(
        // No id on record: the process is found by what it runs.
        _record(port: port, pid: null),
        pollEvery: const Duration(milliseconds: 50),
      );

      expect(stopped, isTrue);
      expect(
        await process.exitCode.timeout(const Duration(seconds: 5)),
        -ProcessSignal.sigterm.signalNumber,
      );
    },
    skip: Platform.isWindows ? 'no ps on Windows' : false,
  );

  group('quitting', () {
    test('exits once the server is stopped', () async {
      var stopped = false;

      final response = await MExtensionServerPlatform.stopForAppExit(
        () async => stopped = true,
      );

      expect(stopped, isTrue);
      expect(response, AppExitResponse.exit);
    });

    test('exits when stopping throws', () async {
      final response = await MExtensionServerPlatform.stopForAppExit(
        () async => throw StateError('plugin gone'),
      );

      expect(response, AppExitResponse.exit);
    });

    test('exits when stopping never finishes', () async {
      final watch = Stopwatch()..start();

      final response = await MExtensionServerPlatform.stopForAppExit(
        () => Completer<void>().future,
        limit: const Duration(milliseconds: 50),
      );

      expect(response, AppExitResponse.exit);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });
}
