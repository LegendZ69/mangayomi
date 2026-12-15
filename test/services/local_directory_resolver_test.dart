import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/local_directory_resolver.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mangayomi-resolver-');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('a folder reachable only once its security scope is open is '
      'found, not reported gone', () async {
    final folder = p.join(root.path, 'Manga');
    final opened = <String>[];
    // Stands in for iOS: the folder can be seen once its bookmark is open.
    final resolved = await resolveLocalDirectoryPath(
      folder,
      logContext: 'test',
      openSecurityScope: (path) async {
        opened.add(path);
        await Directory(path).create();
      },
    );

    expect(opened, [folder]);
    expect(resolved.path, folder);
    expect(resolved.probe.exists, isTrue);
  });

  test('a folder already in reach opens no scope', () async {
    final opened = <String>[];
    final resolved = await resolveLocalDirectoryPath(
      root.path,
      logContext: 'test',
      openSecurityScope: (path) async => opened.add(path),
    );

    expect(opened, isEmpty);
    expect(resolved.probe.exists, isTrue);
  });

  test('a scope that fails to open leaves the folder unavailable', () async {
    final folder = p.join(root.path, 'Missing');
    final resolved = await resolveLocalDirectoryPath(
      folder,
      logContext: 'test',
      openSecurityScope: (_) async => throw StateError('no bookmark'),
    );

    expect(resolved.path, folder);
    expect(resolved.probe.exists, isFalse);
  });
}
