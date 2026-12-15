import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/lnreader/service.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/source_preference_repository.dart';

/// `@libs/storage` across calls. Every call to a plugin runs in a runtime of
/// its own, so whatever the shim keeps in the runtime is gone by the next one
/// and only what reached the database is left.
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('lnreader_storage');
    isar = await Isar.open(
      [SourcePreferenceSchema, SourcePreferenceStringValueSchema],
      directory: directory.path,
      name: 'lnreader_storage_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// Runs [body] in a plugin of its own, as one call to the source would,
  /// and answers what it returned once its writes have landed.
  Future<dynamic> inOneCall(String body) async {
    final service = LNReaderExtensionService(
      Source()
        ..id = 4242
        ..name = 'StorageNovels'
        ..sourceCodeLanguage = SourceCodeLanguage.lnreader
        ..sourceCode =
            '''
          const storage = require("@libs/storage").storage;
          exports.default = { run: () => { $body } };
        ''',
    );
    try {
      service.getHeaders(); // triggers _init
      final result = service.runtime.evaluate(
        'JSON.stringify({ answer: extension.run() })',
      );
      expect(result.isError, isFalse, reason: result.stringResult);
      // The shim's writes are queued, not awaited.
      await sourcePreferenceRepository.transaction(() {});
      return (jsonDecode(result.stringResult) as Map)['answer'];
    } finally {
      service.dispose();
    }
  }

  test('a value is still there on the next call', () async {
    await inOneCall('storage.set("domain", "https://novels.example");');
    await inOneCall('storage.set("session", { id: 7 });');

    expect(
      await inOneCall('return storage.get("domain");'),
      'https://novels.example',
    );
    expect(await inOneCall('return storage.get("session");'), {'id': 7});
  });

  // The expiry was kept only in the runtime's own map, so on the next call
  // the value came back from the database with none: a cached token was
  // handed back for good and the plugin never logged in again.
  test('a value that has expired is gone on the next call', () async {
    await inOneCall('storage.set("token", "stale", Date.now() - 1000);');

    expect(await inOneCall('return typeof storage.get("token");'), 'undefined');
    // And it is not kept around either.
    expect(
      sourcePreferenceRepository.findStringValueByKey(4242, 'token'),
      isNull,
    );
  });

  test('a value that has not expired yet is kept, whatever it is', () async {
    await inOneCall('storage.set("token", "fresh", Date.now() + 3600e3);');
    await inOneCall(
      'storage.set("session", { id: 7 }, new Date(Date.now() + 3600e3));',
    );

    expect(await inOneCall('return storage.get("token");'), 'fresh');
    expect(await inOneCall('return storage.get("session");'), {'id': 7});
  });

  // Within a call the shim takes a falsy expiry for none, as LNReader does
  // (`item.expires && Date.now() > item.expires`). The next call has to
  // agree, not read 0 as a moment in 1970.
  test('an expiry of 0 is no expiry on the next call either', () async {
    await inOneCall('storage.set("domain", "https://novels.example", 0);');

    expect(
      await inOneCall('return storage.get("domain");'),
      'https://novels.example',
    );
  });

  // delete wrote an empty string over the value, so the next call read ''
  // where a plugin tests for undefined: `storage.get("domain") ?? this.site`
  // became ''.
  test('a deleted value is undefined on the next call, not empty', () async {
    await inOneCall('storage.set("domain", "https://novels.example");');
    await inOneCall('storage.delete("domain");');

    expect(
      await inOneCall('return typeof storage.get("domain");'),
      'undefined',
    );
    expect(
      await inOneCall('return storage.get("domain") ?? "https://default";'),
      'https://default',
    );
  });
}
