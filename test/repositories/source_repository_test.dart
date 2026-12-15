import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/source_repository.dart';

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
    directory = Directory.systemTemp.createTempSync('source_repository');
    isar = await Isar.open(
      [SourceSchema, SourcePreferenceSchema],
      directory: directory.path,
      name: 'source_repository_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  // The launch migration deletes what this returns. A self-made extension
  // unticked in the sources filter is local and not added too, and its code
  // exists nowhere else.
  test('orphaned local sources are only those without code', () async {
    await isar.writeTxn(
      () => isar.sources.putAll([
        Source(id: 1, isLocal: true, isAdded: false, sourceCode: ''),
        Source(id: 2, isLocal: true, isAdded: false, sourceCode: 'code'),
        Source(id: 3, isLocal: true, isAdded: false)..sourceCode = null,
        Source(id: 4, isLocal: true, isAdded: true, sourceCode: ''),
      ]),
    );

    expect(sourceRepository.getOrphanedLocalIds()..sort(), [1, 3]);
  });

  // Each row carries the extension's code: a tap rewrites only the rows whose
  // flag changes.
  test(
    'marking the last used source writes only the rows it changes',
    () async {
      await isar.writeTxn(
        () => isar.sources.putAll([
          Source(id: 1, lastUsed: true)..updatedAt = 5,
          Source(id: 2)..updatedAt = 5,
          Source(id: 3)..updatedAt = 5,
          Source(id: 4, itemType: ItemType.anime, lastUsed: true)
            ..updatedAt = 5,
        ]),
      );

      await sourceRepository.markLastUsed(ItemType.manga, 2);

      final rows = {for (final s in sourceRepository.getAll()) s.id: s};
      expect(rows[1]!.lastUsed, isFalse);
      expect(rows[2]!.lastUsed, isTrue);
      expect(rows[1]!.updatedAt, greaterThan(5));
      expect(rows[2]!.updatedAt, greaterThan(5));
      expect(rows[3]!.updatedAt, 5);
      // Another item type keeps its own.
      expect(rows[4]!.lastUsed, isTrue);
      expect(rows[4]!.updatedAt, 5);

      await sourceRepository.markLastUsed(ItemType.manga, 2);
      expect(sourceRepository.getById(2)!.updatedAt, rows[2]!.updatedAt);
    },
  );
}
