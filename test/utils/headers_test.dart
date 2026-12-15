import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/utils/headers.dart';

/// A source's headers are computed once and cached for the whole process, so
/// the map every reader gets is the same one.
void main() {
  late Directory directory;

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
    directory = Directory.systemTemp.createTempSync('headers');
    isar = await Isar.open(
      [SourceSchema],
      directory: directory.path,
      name: 'headers_${directory.path.hashCode}',
    );
    isar.writeTxnSync(
      () => isar.sources.putSync(
        Source(
          id: 7070,
          name: 'Fixture',
          lang: 'en',
          baseUrl: 'https://s.test',
          // Code that will not run: the stored headers are all there is.
          sourceCode: '',
          headers: '{"Referer":"https://s.test/"}',
          isActive: true,
          isAdded: true,
        ),
      ),
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Map<String, String> read(ProviderContainer container) => container.read(
    headersProvider(source: 'Fixture', lang: 'en', sourceId: 7070),
  );

  test('a reader cannot change the headers every other reader gets', () {
    final first = ProviderContainer();
    addTearDown(first.dispose);
    final headers = read(first);
    expect(headers, {'Referer': 'https://s.test/'});
    expect(() => headers['cookie'] = 'session', throwsUnsupportedError);

    final second = ProviderContainer();
    addTearDown(second.dispose);
    expect(read(second), {'Referer': 'https://s.test/'});
  });
}
