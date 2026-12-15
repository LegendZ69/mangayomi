import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/repositories/changed_part_repository.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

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
    directory = Directory.systemTemp.createTempSync('changed_part_repository');
    isar = await Isar.open(
      [
        ChangedPartSchema,
        CategorySchema,
        MangaSchema,
        ChapterSchema,
        HistorySchema,
        TrackSchema,
        UpdateSchema,
      ],
      directory: directory.path,
      name: 'changed_part_repository_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  void record(ActionType action, int isarId) => isar.writeTxnSync(
    () => changedPartRepository.add(
      action,
      isarId,
      '{}',
      false,
      clientId: isarId + 100,
    ),
  );

  List<(ActionType, int?)> outbox() => [
    for (final part in changedPartRepository.getAll())
      (part.actionType, part.isarId),
  ];

  group('clearSent', () {
    // A deletion made while a sync ran was wiped with the ones it sent, and
    // never reached the other devices.
    test('keeps what was recorded after the sync read the outbox', () async {
      record(ActionType.removeHistory, 1);
      final sent = changedPartRepository.getByActions([
        ActionType.removeHistory,
      ]);
      record(ActionType.removeHistory, 2);

      await changedPartRepository.clearSent(sent);

      expect(outbox(), [(ActionType.removeHistory, 2)]);
    });

    test('keeps an entry recorded again since', () async {
      record(ActionType.removeCategory, 1);
      final sent = changedPartRepository.getByActions([
        ActionType.removeCategory,
      ]);
      // add() refreshes the entry in place, with the time it was recorded.
      await Future<void>.delayed(const Duration(milliseconds: 2));
      record(ActionType.removeCategory, 1);

      await changedPartRepository.clearSent(sent);

      expect(outbox(), [(ActionType.removeCategory, 1)]);
    });
  });

  // The rows were read before the write queue let the backfill in, and put
  // back as they were after the writes queued ahead of it.
  test('the client id backfill keeps a write queued before it', () async {
    final id = isar.writeTxnSync(
      () => isar.categorys.putSync(
        Category(name: 'Old', forItemType: ItemType.manga),
      ),
    );
    final release = Completer<void>();
    final blocking = dbWriteQueue.run(() => release.future);
    final renamed = dbWriteQueue.run(
      () => isar.writeTxnSync(
        () => isar.categorys.putSync(isar.categorys.getSync(id)!..name = 'New'),
      ),
    );
    var next = 0;
    final backfill = changedPartRepository.backfillMissingClientIds(
      () => ++next,
    );

    release.complete();
    await Future.wait([blocking, renamed, backfill]);

    final stored = isar.categorys.getSync(id)!;
    expect(stored.name, 'New');
    expect(stored.clientId, isNotNull);
  });
}
