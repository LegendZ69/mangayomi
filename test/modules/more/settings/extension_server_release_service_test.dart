import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/extension_server_release.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/extension_server_release_service.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/extension_server_utils.dart';
import 'package:path/path.dart' as p;

bool _marked(Directory dir) =>
    File(p.join(dir.path, ExtensionServerReleaseService.installMarkerName))
        .existsSync();

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('ext_server_install'));
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  group('prepareInstallDirectory', () {
    test('a folder of the user\'s keeps its files: the bundle goes into a '
        'sub-folder of its own', () async {
      // ~/Documents picked as the install location was deleted whole.
      final documents = Directory(p.join(root.path, 'Documents'))..createSync();
      final letter = File(p.join(documents.path, 'letter.txt'))
        ..writeAsStringSync('mine');

      final target =
          await ExtensionServerReleaseService.prepareInstallDirectory(
            documents,
          );

      expect(letter.readAsStringSync(), 'mine');
      expect(
        target.path,
        p.join(documents.path, ExtensionServerReleaseService.installFolderName),
      );
      expect(_marked(target), isTrue);
    });

    test('the bundle unpacked there is found in the sub-folder', () async {
      final downloads = Directory(p.join(root.path, 'Downloads'))..createSync();
      File(p.join(downloads.path, 'MExtensionServer-1.0.0.jar'))
          .writeAsStringSync('linked by hand');
      final zip = File(p.join(root.path, 'bundle.zip'))
        ..writeAsBytesSync(
          ZipEncoder().encode(
            Archive()..addFile(
              ArchiveFile.string('MExtensionServer-2.0.0.jar', 'new'),
            ),
          ),
        );

      final target =
          await ExtensionServerReleaseService.prepareInstallDirectory(
            downloads,
          );
      await ExtensionServerReleaseService.extractArchive(zip, target);

      expect(
        await findExtensionServerJar(target),
        p.join(target.path, 'MExtensionServer-2.0.0.jar'),
      );
      expect(
        File(p.join(downloads.path, 'MExtensionServer-1.0.0.jar')).existsSync(),
        isTrue,
      );
    });

    test('a folder the app installed into is emptied and used again', () async {
      final first = await ExtensionServerReleaseService.prepareInstallDirectory(
        Directory(p.join(root.path, 'server')),
      );
      final old = File(p.join(first.path, 'MExtensionServer-1.0.0.jar'))
        ..writeAsStringSync('old');

      final second =
          await ExtensionServerReleaseService.prepareInstallDirectory(first);

      expect(second.path, first.path);
      expect(old.existsSync(), isFalse);
      expect(_marked(second), isTrue);
    });

    test(
      'an empty folder and the app\'s own folder are used as they are',
      () async {
        final empty = Directory(p.join(root.path, 'empty'))..createSync();
        expect(
          (await ExtensionServerReleaseService.prepareInstallDirectory(empty))
              .path,
          empty.path,
        );

        // An install from before the marker, in the app's folder.
        final app = Directory(p.join(root.path, 'extension_server'))
          ..createSync();
        final stale = File(p.join(app.path, 'MExtensionServer-1.0.0.jar'))
          ..writeAsStringSync('old');
        final target =
            await ExtensionServerReleaseService.prepareInstallDirectory(
              app,
              appDirectory: app,
            );
        expect(target.path, app.path);
        expect(stale.existsSync(), isFalse);
      },
    );

    test(
      'a sub-folder of that name that is not the app\'s is left alone',
      () async {
        final chosen = Directory(p.join(root.path, 'chosen'))..createSync();
        File(p.join(chosen.path, 'other.txt')).writeAsStringSync('x');
        final sub = Directory(
          p.join(chosen.path, ExtensionServerReleaseService.installFolderName),
        )..createSync();
        final theirs = File(p.join(sub.path, 'notes.txt'))
          ..writeAsStringSync('theirs');

        await expectLater(
          ExtensionServerReleaseService.prepareInstallDirectory(chosen),
          throwsA(isA<FileSystemException>()),
        );
        expect(theirs.readAsStringSync(), 'theirs');
      },
    );
  });

  test('a dropped connection closes the bundle file', () async {
    final zip = File(p.join(root.path, 'bundle.zip'));
    final client = MockClient.streaming((request, _) async {
      final body = StreamController<List<int>>();
      body.add(List.filled(1024, 1));
      unawaited(
        Future<void>.delayed(Duration.zero, () {
          body.addError(http.ClientException('Connection closed'));
          body.close();
        }),
      );
      return http.StreamedResponse(body.stream, 200, contentLength: 4096);
    });

    await expectLater(
      ExtensionServerReleaseService.downloadBundle(
        release: const ExtensionServerRelease(
          version: '2.0.0',
          assetName: 'bundle.zip',
          downloadUrl: 'https://example.invalid/bundle.zip',
        ),
        destinationZip: zip,
        onProgress: (_, _) {},
        client: client,
      ),
      throwsA(isA<http.ClientException>()),
    );

    // Closed, the sink has written what arrived; left open it had not.
    expect(zip.lengthSync(), 1024);
  });

  test('a download that stalls fails instead of waiting for good', () async {
    final zip = File(p.join(root.path, 'bundle.zip'));
    final body = StreamController<List<int>>();
    addTearDown(body.close);
    final client = MockClient.streaming((request, _) async {
      // A first chunk, then nothing more.
      body.add(List.filled(1024, 1));
      return http.StreamedResponse(body.stream, 200, contentLength: 4096);
    });

    await expectLater(
      ExtensionServerReleaseService.downloadBundle(
        release: const ExtensionServerRelease(
          version: '2.0.0',
          assetName: 'bundle.zip',
          downloadUrl: 'https://example.invalid/bundle.zip',
        ),
        destinationZip: zip,
        onProgress: (_, _) {},
        client: client,
        stallTimeout: const Duration(milliseconds: 50),
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test(
    'the files are found past a folder that cannot be read',
    () async {
      final locked = Directory(p.join(root.path, 'a_locked', 'inside'))
        ..createSync(recursive: true);
      final jar = File(
        p.join(root.path, 'z_server', '${extensionServerJarPrefix}2.0.0.jar'),
      )..createSync(recursive: true);
      final java = File(p.join(root.path, 'z_server', 'bin', 'java'))
        ..createSync(recursive: true);
      Process.runSync('chmod', ['000', locked.parent.path]);
      addTearDown(() => Process.runSync('chmod', ['755', locked.parent.path]));

      expect(await findExtensionServerJar(root), jar.path);
      expect(await findExtensionServerJavaExecutable(root), java.path);
    },
    // Permissions as POSIX has them.
    skip: Platform.isWindows,
  );
}
